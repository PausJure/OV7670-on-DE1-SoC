// =============================================================================
// OV7670 pixel capture (RGB565, 320x240)
//
// Converts the camera's 8-bit pixel stream into 16-bit pixels with a RAM write
// address. Everything runs on the camera's PCLK.
//
// Input format (RGB565, two bytes per pixel, high byte first):
//     1st byte: R4 R3 R2 R1 R0 G5 G4 G3
//     2nd byte: G2 G1 G0 B4 B3 B2 B1 B0
//
// Frame structure:
//     VSYNC high -> new frame starts
//     HREF high  -> one line of pixels (320 pixels = 640 bytes)
//
// How it works:
//     - VSYNC resets the row and column counters (top-left corner).
//     - Each HREF rising edge starts a new line at column 0.
//     - Each HREF falling edge moves to the next row.
//     - Every 2 bytes produce one pixel, written to address row * 320 + col.
//
//
// Output: `addr`, `we` and `pixel_data` change together; the RAM stores
// pixel_data at addr on the clock edge where `we` is high.
// =============================================================================
module ov7670_capture (
    input  wire        pclk,       // Pixel clock from the camera
    input  wire        vsync,      // Frame sync, active high
    input  wire        href,       // Line valid, active high
    input  wire [7:0]  d,          // Camera data bus D[7:0]

    output reg  [16:0] addr,       // RAM write address (0..76799)
    output reg         we,         // RAM write enable, 1-clock pulse per pixel
    output reg  [15:0] pixel_data  // RGB565 pixel
);

    // Frame size produced by the camera 
    localparam FRAME_WIDTH  = 320;
    localparam FRAME_HEIGHT = 240;

    reg [7:0] d_latch;     // Holds the first (high) byte until the second arrives
    reg       byte_phase;  // 0 = next byte is the high byte (R/G), 1 = next byte is the low byte (G/B)

    // Current position in the frame; together they give the write address
    reg [9:0] col_cnt;     // Column in the current line (0..319)
    reg [8:0] row_cnt;     // Row in the frame (0..239)

    // HREF delayed by one clock, to detect its edges.
    reg href_d;

    wire line_start = ~href_d  &  href; // HREF rising edge: first byte of a new line
    wire line_end   = href_d   &  ~href; // HREF falling edge: line finished

    always @(posedge pclk) begin
        we     <= 1'b0;   // Default: no write (pulsed for one clock when a pixel is complete)
        href_d <= href;

        if (vsync) begin
            // New frame: go back to the top-left corner
            row_cnt    <= 9'd0;
            col_cnt    <= 10'd0;
            byte_phase <= 1'b0;  // next byte is high byte

        end else if (line_start) begin
            // New line: always restart at column 0.
            // The first byte of a line is a high byte, so it is latched right
            // here (byte_phase goes straight to 1)
            col_cnt    <= 10'd0;
            byte_phase <= 1'b1;
            d_latch    <= d;

        end else if (line_end) begin
            // Line finished: next row. Stops at the last row, so extra lines
            // would keep overwriting it instead of going outside the buffer.
            if (row_cnt < FRAME_HEIGHT - 1)
                row_cnt <= row_cnt + 9'd1;

        end else if (href) begin
            // Inside a line: collect 2 bytes per pixel
            if (!byte_phase) begin
                // High byte: save it and wait for the low byte
                d_latch    <= d;
                byte_phase <= 1'b1;
            end else begin
                // Low byte: the pixel is complete
                byte_phase <= 1'b0;

                // Write only while the column is inside the row. Extra bytes
                // from a too-long line are dropped, so they cannot spill into
                // the next row's addresses.
                if (col_cnt < FRAME_WIDTH) begin
                    pixel_data <= {d_latch, d};                  // {high byte, low byte}
                    addr       <= row_cnt * FRAME_WIDTH + col_cnt; // Same row*320 + col mapping the display side must use
                    we         <= 1'b1;
                    col_cnt    <= col_cnt + 10'd1;
                end
            end
        end
    end

endmodule
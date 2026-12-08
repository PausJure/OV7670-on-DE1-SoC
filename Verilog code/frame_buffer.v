// =============================================================================
// Frame buffer: dual-clock RAM, 76,800 x 16 bits (one 320x240 RGB565 frame)
//
// Sits between the camera and the VGA output:
//
//                         ov7670_capture
//                              -->
//   (write port, PCLK) --[ frame_buffer ]-- (read port, VGA clock)
//                              -->
//                            display
//
// - The write and read ports run on different, unrelated clocks, so the RAM
//   also works as the clock domain crossing between camera and display.
// - Written as a plain array so the synthesizer infers block RAM (M10K on the
//   DE1-SoC), about 120 blocks for this size (76,800 x 16 bits = 1.2 Mbit).
// - rd_data shows the pixel for rd_addr one rd_clk
//   cycle later, so the display logic must allow for that 1-clock latency.
// - Address mapping: address = row * 320 + column (0..76799).
// =============================================================================
module frame_buffer (
    input  wire        wr_clk,   // Write clock (camera PCLK)
    input  wire        wr_en,    // Write enable
    input  wire [16:0] wr_addr,  // Write address
    input  wire [15:0] wr_data,  // Pixel to write (RGB565)

    input  wire        rd_clk,   // Read clock (VGA pixel clock)
    input  wire [16:0] rd_addr,  // Read address
    output reg  [15:0] rd_data   // Pixel read (valid 1 rd_clk after rd_addr)
);

    // Memory array: 76,800 pixels (320 x 240), 16 bits each
    reg [15:0] ram [0:76799];

    // Write port: store a pixel when enabled; the address check drops any
    // write outside the 76,800 valid locations
    always @(posedge wr_clk) begin
        if (wr_en && wr_addr < 17'd76800) begin
            ram[wr_addr] <= wr_data;
        end
    end

    // Read port: registered output, required for block RAM inference
    // (no bounds check, so rd_addr must stay below 76,800)
    always @(posedge rd_clk) begin
        rd_data <= ram[rd_addr];
    end

endmodule
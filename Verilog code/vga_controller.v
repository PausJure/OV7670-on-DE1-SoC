// =============================================================================
// VGA controller: 640x480 @ 60 Hz, showing the 320x240 frame buffer at 2x scale
//
// Data flow (per pixel clock):
//   raster counters -> source pixel (x/2, y/2) -> rotation -> frame buffer address
//   frame buffer data (RGB565) -> filter selection -> 8-bit RGB to the VGA DAC
//
// Features:
//   - Standard 640x480 timing generator 
//   - 2x upscaling: each frame buffer pixel covers 2x2 screen pixels
//   - Image rotation in 90 degree steps, changed with the key2 button
//   - Filters selected by switches: edge, red isolation, grayscale,
//     posterize, negative
//
// Timing (per axis: active + front porch + sync + back porch = total):
//   horizontal: 640 + 16 + 96 + 48 = 800 clocks per line
//   vertical  : 480 + 10 +  2 + 33 = 525 lines per frame
//
// Pipeline: the frame buffer has a 1-clock read latency, so the address
// computed from h_cnt/v_cnt gets its pixel one clock later, and the RGB output
// register adds another clock. Signals that must line up with the pixel
// (`active_d`, `vga_blank_n`) are delayed to match.
// =============================================================================
module vga_controller (
    input  wire        vga_clk,     // Pixel clock (25.175 MHz)
    input  wire        rst_n,       // Async active-low reset

    input  wire        key2,        // Push button (active low): next rotation
    input  wire        negative_en, // 1 = invert colors (image negative)
    input  wire        edge_en,     // 1 = replace color with an edge-detect map
    input  wire        gray_en,     // 1 = grayscale filter
    input  wire        posteriz_en, // 1 = posterization filter
    input  wire        isolate_en,  // 1 = color isolation filter (red pass-through, rest grayscale)

    output reg  [16:0] fb_addr,     // Frame buffer read address
    input  wire [15:0] fb_data,     // RGB565 pixel from the frame buffer (1 clock after fb_addr)

    output reg         vga_hs,      // Horizontal sync (active low)
    output reg         vga_vs,      // Vertical sync (active low)
    output reg         vga_blank_n, // Low = blanking (outside the visible area)
    output wire        vga_sync_n,  // Sync-on-green input of the ADV7123 DAC, tied low (unused)
    output reg  [7:0]  vga_r,       // Red to DAC
    output reg  [7:0]  vga_g,       // Green to DAC
    output reg  [7:0]  vga_b        // Blue to DAC
);

    assign vga_sync_n = 1'b0;

    // VGA 640x480 @ 60 Hz timing, in pixel clocks (H) and lines (V)
    localparam H_ACTIVE = 640, H_FRONT = 16, H_SYNC = 96, H_BACK = 48, H_TOTAL = 800;
    localparam V_ACTIVE = 480, V_FRONT = 10, V_SYNC = 2,  V_BACK = 33, V_TOTAL = 525;

    reg [9:0] h_cnt;   // Horizontal position (0..799)
    reg [9:0] v_cnt;   // Vertical position   (0..524)

    // -------------------------------------------------------------------------
    // Rotation control
    //   key2 is active low: a falling edge (key2_d = 1, key2 = 0) counts one press.
    //   rot_mode steps 0 -> 1 -> 2 -> 3 -> 0 with each press.
    //   Note: button not debounced or synchronized to vga_clk.
    // -------------------------------------------------------------------------
    reg key2_d;
    reg [1:0] rot_mode;   // 0 = 0 deg, 1 = 90 deg, 2 = 180 deg, 3 = 270 deg
    always @(posedge vga_clk or negedge rst_n) begin
        if (!rst_n) begin
            key2_d   <= 1'b1;
            rot_mode <= 2'b00;
        end else begin
            key2_d <= key2;
            if (key2_d && !key2) rot_mode <= rot_mode + 2'b01;
        end
    end

    // -------------------------------------------------------------------------
    // pixel position counters
    //   h_cnt counts every clock; at the end of a line it restarts and v_cnt
    //   advances. Both wrap at the end of the frame.
    // -------------------------------------------------------------------------
    always @(posedge vga_clk or negedge rst_n) begin
        if (!rst_n) begin
            h_cnt <= 10'd0;
            v_cnt <= 10'd0;
        end else begin
            if (h_cnt == H_TOTAL - 1) begin
                h_cnt <= 10'd0;
                v_cnt <= (v_cnt == V_TOTAL - 1) ? 10'd0 : v_cnt + 10'd1;
            end else begin
                h_cnt <= h_cnt + 10'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Sync signals (active low, registered)
    //   hsync is low from pixel 656 to 751, vsync is low from line 490 to 491
    // -------------------------------------------------------------------------
    always @(posedge vga_clk or negedge rst_n) begin
        if (!rst_n) begin
            vga_hs <= 1'b1;
            vga_vs <= 1'b1;
        end else begin
            vga_hs <= ~(h_cnt >= (H_ACTIVE + H_FRONT) && h_cnt < (H_ACTIVE + H_FRONT + H_SYNC));
            vga_vs <= ~(v_cnt >= (V_ACTIVE + V_FRONT) && v_cnt < (V_ACTIVE + V_FRONT + V_SYNC));
        end
    end

    // Visible area: the 640x480 region at the start of each line / frame
    wire h_active = (h_cnt < H_ACTIVE);
    wire v_active = (v_cnt < V_ACTIVE);
    wire active   = h_active && v_active;

    // -------------------------------------------------------------------------
    // 2x upscaling: dividing the screen position by 2 gives the frame buffer
    // pixel (0..319 horizontally, 0..239 vertically in the visible area)
    // -------------------------------------------------------------------------
    wire [9:0] src_x = h_cnt[9:1]; // h_cnt / 2
    wire [9:0] src_y = v_cnt[9:1]; // v_cnt / 2

    // -------------------------------------------------------------------------
    // Rotation: maps the screen position (src_x, src_y) to the frame buffer
    // position (fb_x, fb_y) that should be shown there.
    //   0 deg  : unchanged
    //   90 deg : clockwise
    //   180 deg: both axes flipped
    //   270 deg: counter-clockwise
    // For 90/270 the 4:3 image is stretched to fill the 4:3 screen: the axes
    // are exchanged and scaled by 4/3 and 3/4 (constant divisions, built as logic).
    // -------------------------------------------------------------------------
    reg [9:0] fb_x, fb_y;
    always @(*) begin
        case (rot_mode)
            2'b00: begin // 0 deg
                fb_x = src_x;
                fb_y = src_y;
            end
            2'b01: begin // 90 deg
                fb_x = (src_y * 4) / 3;
                fb_y = 10'd239 - ((src_x * 3) / 4);
            end
            2'b10: begin // 180 deg
                fb_x = 10'd319 - src_x;
                fb_y = 10'd239 - src_y;
            end
            2'b11: begin // 270 deg
                fb_x = 10'd319 - ((src_y * 4) / 3);
                fb_y = (src_x * 3) / 4;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // Frame buffer address: row * 320 + column (same layout the capture module
    // writes). Held at 0 outside the visible area.
    // -------------------------------------------------------------------------
    always @(*) begin
        if (active) fb_addr = ({7'b0, fb_y} * 17'd320) + {7'b0, fb_x};
        else        fb_addr = 17'd0;
    end

    // `active` delayed by 1 clock to match the frame buffer read latency:
    // it is high when the pixel for the current fb_data is a visible one.
    reg active_d;
    always @(posedge vga_clk or negedge rst_n) begin
        if (!rst_n) active_d <= 1'b0;
        else        active_d <= active;
    end

    // -------------------------------------------------------------------------
    // Brightness (luma) and edge detection
    //   luma_cur  : R5 + G6 + B5, range 0..125 (approximate brightness)
    //   luma_prev : brightness from the previous clock
    //   luma_diff : absolute difference = horizontal brightness change on screen
    //   edge_disp : difference scaled to 8 bits for display
    //   Each frame pixel is shown for 2 clocks, so a change only appears on the
    //   first of the two.
    // -------------------------------------------------------------------------
    wire [6:0] luma_cur = {2'b0, fb_data[15:11]} + {1'b0, fb_data[10:5]} + {2'b0, fb_data[4:0]};

    reg [6:0] luma_prev;
    always @(posedge vga_clk or negedge rst_n) begin
        if (!rst_n) luma_prev <= 7'd0;
        else        luma_prev <= luma_cur;
    end

    wire [6:0] luma_diff = (luma_cur > luma_prev) ? (luma_cur - luma_prev) : (luma_prev - luma_cur);
    wire [7:0] edge_disp = {luma_diff, 1'b0};

    // -------------------------------------------------------------------------
    // Posterization: keep only the top bit of each color channel,
    // giving 8 colors in total (each channel fully on or off)
    // -------------------------------------------------------------------------
    wire [7:0] post_r = {8{fb_data[15]}};
    wire [7:0] post_g = {8{fb_data[10]}};
    wire [7:0] post_b = {8{fb_data[4]}};

    // -------------------------------------------------------------------------
    // Color isolation: detect strongly red pixels
    //   The three channels are brought to the same 5-bit scale (green drops its
    //   lowest bit), then red must be bright enough and clearly above green and blue.
    // -------------------------------------------------------------------------
    wire [4:0] r_5bit = fb_data[15:11];
    wire [4:0] g_5bit = fb_data[10:6];
    wire [4:0] b_5bit = fb_data[4:0];

    // How much red exceeds green / blue (0 if it does not)
    wire [4:0] r_g_diff = (r_5bit > g_5bit) ? (r_5bit - g_5bit) : 5'd0;
    wire [4:0] r_b_diff = (r_5bit > b_5bit) ? (r_5bit - b_5bit) : 5'd0;

    // A pixel counts as red when (all values out of 31):
    //   1. red is at least 16
    //   2. red beats green by at least 12 (rejects skin tones and yellow)
    //   3. red beats blue by at least 6
    wire is_red = (r_5bit >= 5'd16) && (r_g_diff >= 5'd12) && (r_b_diff >= 5'd6);

    // -------------------------------------------------------------------------
    // Output stage: RGB565 -> RGB888 and filter selection
    //
    // 565 -> 888 conversion repeats the top bits into the low bits, so full
    // scale white is still 255.
    //
    // Outside the visible area the output is black and vga_blank_n is low.
    // -------------------------------------------------------------------------
    always @(posedge vga_clk or negedge rst_n) begin
        if (!rst_n) begin
            vga_r       <= 8'h00;
            vga_g       <= 8'h00;
            vga_b       <= 8'h00;
            vga_blank_n <= 1'b0;
        end else begin
            vga_blank_n <= active_d;
            if (active_d) begin
                if (edge_en) begin
                    // Edge map: gray level = brightness change
                    vga_r <= edge_disp;
                    vga_g <= edge_disp;
                    vga_b <= edge_disp;
                end else if (isolate_en) begin
                    if (is_red) begin
                        // Red object: keep the original color
                        vga_r <= {fb_data[15:11], fb_data[15:13]};
                        vga_g <= {fb_data[10:5],  fb_data[10:9]};
                        vga_b <= {fb_data[4:0],   fb_data[4:2]};
                    end else begin
                        // Everything else: grayscale
                        vga_r <= {luma_cur, luma_cur[6]};
                        vga_g <= {luma_cur, luma_cur[6]};
                        vga_b <= {luma_cur, luma_cur[6]};
                    end
                end else if (gray_en) begin
                    // Grayscale: brightness on all three channels
                    vga_r <= {luma_cur, luma_cur[6]};
                    vga_g <= {luma_cur, luma_cur[6]};
                    vga_b <= {luma_cur, luma_cur[6]};
                end else if (posteriz_en) begin
                    // Posterize: 1 bit per channel - 8 colours
                    vga_r <= post_r;
                    vga_g <= post_g;
                    vga_b <= post_b;
                end else if (negative_en) begin
                    // Negative: invert the expanded 8-bit colors
                    vga_r <= ~{fb_data[15:11], fb_data[15:13]};
                    vga_g <= ~{fb_data[10:5],  fb_data[10:9]};
                    vga_b <= ~{fb_data[4:0],   fb_data[4:2]};
                end else begin
                    // No filter: original image
                    vga_r <= {fb_data[15:11], fb_data[15:13]};
                    vga_g <= {fb_data[10:5],  fb_data[10:9]};
                    vga_b <= {fb_data[4:0],   fb_data[4:2]};
                end
            end else begin
                // Blanking: black
                vga_r <= 8'h00;
                vga_g <= 8'h00;
                vga_b <= 8'h00;
            end
        end
    end
endmodule
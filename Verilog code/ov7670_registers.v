// =============================================================================
// OV7670 Initialization ROM Sequence
// =============================================================================

module ov7670_registers (
    input  wire [7:0]  addr,
    input  wire        test_pattern,
    input  wire        full_bar_test,
    output reg  [15:0] command
);
    always @(*) begin
        case (addr)
            // Reset Sequence
            8'd0:  command = 16'h1280; // COM7: Soft Reset
            8'd1:  command = 16'h1280; // possibly for Settling delay

            // Format & Resolution
            8'd2:  command = test_pattern ? 16'h1206 : 16'h1204; // COM7: RGB output (Bit1 = Test Pattern)	
				
            8'd3:  command = full_bar_test ? 16'h4208 : 16'h4200; // COM17: DSP full color-bar override

            8'd4:  command = 16'h40D0; // COM15: RGB565, full output range [00-FF]
            8'd5:  command = 16'h8C00; // disable RGB444: Disable 12-bit RGB

            8'd6:  command = 16'h1100; // CLKRC: Internal clock prescaler

            8'd7:  command = 16'h0C04; // COM3: DCW enable
            8'd8:  command = 16'h3E19; // COM14: Manual scaling enable, DCW/scaling PCLK enable

            // DCW Scaling Calibration Bundle - all five of these registers
            // belong together;
            8'd9:  command = 16'h703A; // SCALING_XSC: Horizontal scale factor
            8'd10: command = 16'h7135; // SCALING_YSC: Vertical scale factor
            8'd11: command = 16'h7211; // SCALING_DCWCTR: 2x2 downscale (640x480 -> 320x240)
            8'd12: command = 16'h73F1; // SCALING_PCLK_DIV: PCLK divider for QVGA scaling
            8'd13: command = 16'hA202; // SCALING_PCLK_DELAY: Recommended pixel clock delay

            8'd14: command = 16'h3A04; // TSLB: Normal output sequence

            // Hardware Auto-Exposure & Gain Control
            8'd15: command = 16'h138F; // COM8: Enable AEC, AGC, and AWB
            8'd16: command = 16'h0180; // BLUE Gain
            8'd17: command = 16'h0280; // RED Gain
            8'd18: command = 16'h0000; // Master Gain

            // Active Frame Window Geometry
            // These describe the sensor's raw internal scan window (the
            // SAME window used whether DCW is on or off) - the DCW block
            // downsamples this window's data 2x2 in the pixel path
            // afterward, so the window itself doesn't need to shrink.
            8'd19: command = 16'h1714; // HSTART
            8'd20: command = 16'h1802; // HSTOP
            8'd21: command = 16'h3202; // HREF alignment
            8'd22: command = 16'h1902; // VSTART
            8'd23: command = 16'h1A7A; // VSTOP
            8'd24: command = 16'h030A; // VREF

            // Color Matrix Parameters (RGB565 Matrix)
            8'd25: command = 16'h4F40; // Matrix 1
            8'd26: command = 16'h5034; // Matrix 2
            8'd27: command = 16'h510C; // Matrix 3
            8'd28: command = 16'h5217; // Matrix 4
            8'd29: command = 16'h5329; // Matrix 5
            8'd30: command = 16'h5440; // Matrix 6
            8'd31: command = 16'h581E; // MTXS: Matrix sign
            8'd32: command = 16'h3DC0; // COM13: Gamma enable
            8'd33: command = 16'h1E37; // MVFP: Mirror / Flip settings
				
				8'd34: command = 16'h4122; // COM16: Enable colour Matrix AND AWB Gain
				8'd35: command = 16'h5640; // SATUR: Set color saturation level (0x40 = standard saturation)
				
				
				// ADD the undocumented color interpolation register
            8'd36: command = 16'hB084; // RSVD: Strictly required for RGB565 color output
				8'd37: command = 16'h6F9F; // withouth this the white balance doesn't work well
				

            default: command = 16'hFFFF; // Sentinel: tells the sequencer init is complete
        endcase
    end
endmodule
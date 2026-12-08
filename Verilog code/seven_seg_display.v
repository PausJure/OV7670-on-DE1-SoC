// =============================================================================
// seven_seg_display.v
//
// Drives the DE1-SoC's six 7-segment displays (HEX0 = rightmost digit,
// HEX5 = leftmost) to spell out the current mode in plain text:
//
//   debug_mode asserted -> "DEBUG" across 
//   edit_mode  asserted -> "EDIT"  across 
//   neither             -> ov7670 
// =============================================================================

module seven_seg_display (
    input  wire       debug_mode, // show "DEBUG" 
    input  wire       edit_mode,  // show "EDIT" 

    output reg  [6:0] HEX0,
    output reg  [6:0] HEX1,
    output reg  [6:0] HEX2,
    output reg  [6:0] HEX3,
    output reg  [6:0] HEX4,
    output reg  [6:0] HEX5
);

    // Segment patterns
    localparam SEG_BLANK = 7'b1111111;
    localparam SEG_D     = 7'b0100001; // lowercase "d" shape
    localparam SEG_E     = 7'b0000110;
    localparam SEG_B     = 7'b0000011; // lowercase "b" shape
    localparam SEG_U     = 7'b1000001;
    localparam SEG_G     = 7'b1000010;
    localparam SEG_I     = 7'b1111001; // I & 1
    localparam SEG_T     = 7'b0000111;

	 // Additional glyphs for "OV7670"
	 localparam SEG_o     = 7'b0100011; // lowercase "o"
    localparam SEG_0     = 7'b1000000; // '0' 
    localparam SEG_V     = 7'b1100011; // 'V' drawn as lowercase "u" shape (c,d,e ON)
    localparam SEG_7     = 7'b1111000; // '7' (segments a,b,c ON)
    localparam SEG_6     = 7'b0000010; // '6' (segments a,c,d,e,f,g ON)
	 
	 
    always @(*) begin


        if (debug_mode) begin
            // "D  E  B  U  G" written left to right across HEX5..HEX0
            HEX5 = SEG_D;
            HEX4 = SEG_E;
            HEX3 = SEG_B;
            HEX2 = SEG_U;
            HEX1 = SEG_G;
				HEX0 = SEG_BLANK;
        end else if (edit_mode) begin
            // "E  D  I  T" written left to right across HEX5..HEX0
            HEX1 = SEG_BLANK;
				HEX0 = SEG_BLANK;
            HEX5 = SEG_E;
            HEX4 = SEG_D;
            HEX3 = SEG_I;
            HEX2 = SEG_T;
        end else begin
            HEX5 = SEG_o;
            HEX4 = SEG_V;
            HEX3 = SEG_7;
            HEX2 = SEG_6;
            HEX1 = SEG_7;
				HEX0 = SEG_0;
        end
    end

endmodule

// =============================================================================
// OV7670 configuration sequencer
//
// Writes every entry of the LUT (ov7670_registers) to the camera through
// the SCCB master, one register at a time, then raises `config_done`.
//
//   ov7670_config
//     |-- ov7670_registers : ROM, rom_addr -> {reg address, value}
//     |-- sccb_master      : sends one register write per `start` pulse
//
// Sequence:
//   1. Wait ~10 ms after reset (camera power-up delay).
//   2. Send ROM entries 0, 1, 2, ... until the 16'hFFFF end marker.
//   3. Set `config_done` and stay idle.
//
// Re-configuration: the whole sequence restarts from entry 0 when
//   - `resend` is pulsed (e.g. a push button), or
//   - `test_pattern` or `full_bar_test` changes (switch flipped).
//   so the switches take effect live, without pressing reset/resend.
//
// The two test pattern inputs control two different camera registers:
//   test_pattern  -> COM7[1]  : sensor-level color bar (on this setup the real
//                               scene can still show through the bars)
//   full_bar_test -> COM17[3] : DSP-level color bar that replaces the whole
//                               image; a clean reference for checking colors
// =============================================================================
module ov7670_config (
    input  wire clk,            // System clock (50 MHz)
    input  wire rst_n,          // Async active-low reset
    input  wire resend,         // Active-high pulse: restart the configuration
    input  wire test_pattern,   // SW[8]: COM7 sensor-level test pattern
    input  wire full_bar_test,  // SW[7]: COM17 full DSP color-bar override
    output wire sioc,           // SCCB clock to the camera
    inout  wire siod,           // SCCB data to/from the camera
    output reg  config_done     // High when all registers have been written
);

    // ROM read pointer and the 16-bit entry it currently selects
    reg [7:0]   rom_addr;
    wire [15:0] command;        // {register address[15:8], value[7:0]}

    // -------------------------------------------------------------------------
    // Switch change detection
    // *_d holds the previous clock's value; pattern_changed is high for one
    // clock whenever either switch toggles, and restarts the sequence.
    // -------------------------------------------------------------------------
    reg test_pattern_d;
    reg full_bar_test_d;
    always @(posedge clk) begin
        test_pattern_d  <= test_pattern;
        full_bar_test_d <= full_bar_test;
    end
    wire pattern_changed = (test_pattern  != test_pattern_d) ||
                           (full_bar_test != full_bar_test_d);

    // -------------------------------------------------------------------------
    // Initislizstion of register LUT: the switches are passed in because 
	 // they change the value of the COM7 and COM17 entries.
    // -------------------------------------------------------------------------
    ov7670_registers u_rom (
        .addr          (rom_addr),
        .test_pattern  (test_pattern),
        .full_bar_test (full_bar_test),
        .command       (command)
    );

    // -------------------------------------------------------------------------
    // SCCB master: writes command[7:0] into register command[15:8] of the
    // camera (write ID 0x42). `sccb_start` is a 1-clock pulse, `sccb_done`
    // pulses when the write has finished. `busy` is not used.
    // -------------------------------------------------------------------------
    reg  sccb_start;
    wire sccb_done;

    sccb_master u_sccb (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (sccb_start),
        .id       (8'h42), // {7 bits addr, R/W bit} 42 for write, 43 for read
        .reg_addr (command[15:8]),
        .value    (command[7:0]),
        .busy     (),
        .done     (sccb_done),
        .sioc     (sioc),
        .siod     (siod)
    );

    // Power-on delay: counts 500000 clocks (50 MHz -> 10 ms), then delay_done stays high
    reg [19:0] delay_cnt;
    reg        delay_done;

    // -------------------------------------------------------------------------
    // Sequencer states
    //   IDLE     : after the power-on delay, decide whether there is work to do
    //   SEND     : start the SCCB write for the current LUT entry
    //   WAIT     : wait for the write to finish, then advance to the next entry
    //   FINISHED : all entries sent, config_done = 1
    // -------------------------------------------------------------------------
    localparam ST_IDLE     = 2'd0,
               ST_SEND     = 2'd1,
               ST_WAIT     = 2'd2,
               ST_FINISHED = 2'd3;

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Reset: start over, including the power-on delay
            delay_cnt   <= 20'd0;
            delay_done  <= 1'b0;
            rom_addr    <= 8'd0;
            sccb_start  <= 1'b0;
            config_done <= 1'b0;
            state       <= ST_IDLE;
        end else if (resend || pattern_changed) begin
            // Restart from the first ROM entry (no power-on delay this time).
            // Takes priority over the normal sequence below.
            rom_addr    <= 8'd0;
            config_done <= 1'b0;
            state       <= ST_SEND;
        end else begin
            sccb_start <= 1'b0;   // Default: start is a 1-clock pulse (set in ST_SEND)

            if (!delay_done) begin
                // Wait for the camera to power up before the first write
                if (delay_cnt == 20'd500000) delay_done <= 1'b1;
                else delay_cnt <= delay_cnt + 20'd1;
            end else begin
                case (state)

                    // First state after the delay: begin sending, or finish
                    // right away if the ROM is empty
                    ST_IDLE: begin
                        if (command != 16'hFFFF) state <= ST_SEND;
                        else config_done <= 1'b1;
                    end

                    // End marker -> done; otherwise pulse start for this entry
                    ST_SEND: begin
                        if (command == 16'hFFFF) begin
                            state <= ST_FINISHED;
                        end else begin
                            sccb_start <= 1'b1;
                            state      <= ST_WAIT;
                        end
                    end

                    // When the write is done, move to the next ROM entry
                    ST_WAIT: begin
                        if (sccb_done) begin
                            rom_addr <= rom_addr + 8'd1;
                            state    <= ST_SEND;
                        end
                    end

                    // All registers written; stay here until a restart
                    ST_FINISHED: begin
                        config_done <= 1'b1;
                    end

                    // Safety: any illegal state falls back to IDLE
                    default: state <= ST_IDLE;
                endcase
            end
        end
    end
endmodule
// =============================================================================
// SCCB master (write-only, 3-phase write transmission)
//
// Sends one register write to an SCCB slave (e.g. OV7670):
//     START | device ID | ACK | register address | ACK | data | ACK | STOP
//
// Usage: set id / reg_addr / value, pulse `start` for one clock.
//        `busy` is high during the transfer, `done` pulses for one clock at the end.
//
// Timing: every SCCB bit is split into 4 phases (0..3), each lasting 250 clocks.
//         50 MHz / 250 = 200 kHz phase rate  ->  4 phases per bit = 50 kHz SIOC.
// =============================================================================
module sccb_master (
    input  wire       clk,       // System clock (50 MHz)
    input  wire       rst_n,     // Async active-low reset
    input  wire       start,     // 1-clock pulse: begin a write
    input  wire [7:0] id,        // Slave device ID (write address)
    input  wire [7:0] reg_addr,  // Target register address
    input  wire [7:0] value,     // Data to write into the register
    output reg        busy,      // High while a transfer is in progress
    output reg        done,      // 1-clock pulse when the transfer finishes
    output reg        sioc,      // SCCB clock line
    inout  wire       siod       // SCCB data line (bidirectional)
);

    // -------------------------------------------------------------------------
    // Tri-state data line
    //   siod_oe = 1 -> we drive siod with siod_out
    //   siod_oe = 0 -> line released (high-Z), used so the slave can send ACK
    // -------------------------------------------------------------------------
    reg siod_out;
    reg siod_oe;
    assign siod = siod_oe ? siod_out : 1'bz;

    // -------------------------------------------------------------------------
    // Phase generator
    //   clk_div counts 0..249; `tick` marks the last count of each phase.
    //   phase (0..3) advances on every tick. Both only run while busy and
    //   are held at 0 when idle, so each transfer starts aligned to phase 0.
    // -------------------------------------------------------------------------
    reg [8:0] clk_div;
    wire tick = (clk_div == 9'd249);

    reg [1:0] phase;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_div <= 9'd0;
            phase   <= 2'd0;
        end else if (busy) begin
            if (tick) begin
                clk_div <= 9'd0;
                phase   <= phase + 2'd1;
            end else begin
                clk_div <= clk_div + 9'd1;
            end
        end else begin
            clk_div <= 9'd0;
            phase   <= 2'd0;
        end
    end

    // High for one clock at the very end of phase 3 = end of the current bit/step.
    // The state machine uses it to move to the next bit or state.
    wire phase_end = busy && tick && (phase == 2'd3);

    // -------------------------------------------------------------------------
    // State machine definitions
    //   IDLE -> START -> BYTE1 (ID) -> ACK1 -> BYTE2 (reg addr) -> ACK2
    //        -> BYTE3 (data) -> ACK3 -> STOP -> DONE -> IDLE
    // -------------------------------------------------------------------------
    localparam ST_IDLE  = 4'd0,
               ST_START = 4'd1,
               ST_BYTE1 = 4'd2, ST_ACK1 = 4'd3,
               ST_BYTE2 = 4'd4, ST_ACK2 = 4'd5,
               ST_BYTE3 = 4'd6, ST_ACK3 = 4'd7,
               ST_STOP  = 4'd8, ST_DONE = 4'd9;

    reg [3:0] state;
    reg [2:0] bit_idx;     // Which bit of the current byte is being sent
    reg [7:0] shift_reg;   // Byte currently being transmitted

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Bus idle: both lines high = we own the data line
            state     <= ST_IDLE;
            busy      <= 1'b0;
            done      <= 1'b0;
            sioc      <= 1'b1;
            siod_out  <= 1'b1;
            siod_oe   <= 1'b1;
            bit_idx   <= 3'd7;
            shift_reg <= 8'd0;
        end else begin
            done <= 1'b0;   // Default: done is only high for one clock (set in ST_DONE)

            case (state)

                // -------------------------------------------------------------
                // IDLE: keep bus released high, wait for `start`.
                // On start: latch the device ID as the first byte to send.
                // -------------------------------------------------------------
                ST_IDLE: begin
                    sioc     <= 1'b1;
                    siod_out <= 1'b1;
                    siod_oe  <= 1'b1;
                    if (start) begin
                        busy      <= 1'b1;
                        shift_reg <= id;
                        bit_idx   <= 3'd7;
                        state     <= ST_START;
                    end
                end

                // -------------------------------------------------------------
                // START condition: SIOD falls while SIOC is high.
                //   phase 0-1: both high (bus idle)
                //   phase 2  : SIOD -> low, SIOC high  (START)
                //   phase 3  : SIOC -> low, ready for first data bit
                // -------------------------------------------------------------
                ST_START: begin
                    case (phase)
                        2'd0, 2'd1: begin siod_out <= 1'b1; sioc <= 1'b1; end
                        2'd2:       begin siod_out <= 1'b0; sioc <= 1'b1; end
                        2'd3:       begin siod_out <= 1'b0; sioc <= 1'b0; end
                    endcase
                    if (phase_end) state <= ST_BYTE1;
                end

                // -------------------------------------------------------------
                // BYTE1/2/3: shift out 8 bits, MSB first (same logic for all 3 bytes).
                //   phase 0  : put the data bit on SIOD while SIOC is low
                //   phase 1-2: SIOC high (slave samples the bit)
                //   phase 3  : SIOC low again
                // After bit 0, go to the matching ACK state; otherwise next bit.
                // -------------------------------------------------------------
                ST_BYTE1, ST_BYTE2, ST_BYTE3: begin
                    case (phase)
                        2'd0: begin siod_out <= shift_reg[bit_idx]; sioc <= 1'b0; siod_oe <= 1'b1; end
                        2'd1, 2'd2: begin sioc <= 1'b1; end
                        2'd3: begin sioc <= 1'b0; end
                    endcase
                    if (phase_end) begin
                        if (bit_idx == 3'd0) begin
                            bit_idx <= 3'd7;
                            state   <= (state == ST_BYTE1) ? ST_ACK1 :
                                       (state == ST_BYTE2) ? ST_ACK2 : ST_ACK3;
                        end else begin
                            bit_idx <= bit_idx - 3'd1;
                        end
                    end
                end

                // -------------------------------------------------------------
                // ACK1/2/3: 9th bit of each byte. We release SIOD so the slave
                // can pull it low (the ACK value is not checked here).
                //   phase 0  : release SIOD (siod_oe = 0), SIOC low
                //   phase 1-2: SIOC high (ACK window)
                //   phase 3  : SIOC low
                // At the end, take back the line and load the next byte:
                //   ACK1 -> send register address
                //   ACK2 -> send data value
                //   ACK3 -> go to STOP
                // -------------------------------------------------------------
                ST_ACK1, ST_ACK2, ST_ACK3: begin
                    case (phase)
                        2'd0: begin siod_oe <= 1'b0; sioc <= 1'b0; end
                        2'd1, 2'd2: begin sioc <= 1'b1; end
                        2'd3: begin sioc <= 1'b0; end
                    endcase
                    if (phase_end) begin
                        siod_oe <= 1'b1;
                        if (state == ST_ACK1) begin
                            shift_reg <= reg_addr;
                            state     <= ST_BYTE2;
                        end else if (state == ST_ACK2) begin
                            shift_reg <= value;
                            state     <= ST_BYTE3;
                        end else begin
                            state     <= ST_STOP;
                        end
                    end
                end

                // -------------------------------------------------------------
                // STOP condition: SIOD rises while SIOC is high.
                //   phase 0  : SIOD low, SIOC low
                //   phase 1  : SIOC -> high
                //   phase 2-3: SIOD -> high while SIOC high  (STOP), bus idle
                // -------------------------------------------------------------
                ST_STOP: begin
                    case (phase)
                        2'd0: begin siod_out <= 1'b0; sioc <= 1'b0; siod_oe <= 1'b1; end
                        2'd1: begin sioc <= 1'b1; end
                        2'd2, 2'd3: begin siod_out <= 1'b1; sioc <= 1'b1; end
                    endcase
                    if (phase_end) state <= ST_DONE;
                end

                // -------------------------------------------------------------
                // DONE: clear busy, pulse `done` for one clock, return to IDLE.
                // -------------------------------------------------------------
                ST_DONE: begin
                    busy  <= 1'b0;
                    done  <= 1'b1;
                    state <= ST_IDLE;
                end

                // Safety: any illegal state falls back to IDLE
                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
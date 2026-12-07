`timescale 1ns / 1ps
//============================================================================
// CMV300_Ctrl.v - THIS IS A FILE YOU WRITE (1 of 3). Power-up / reset
// sequencer and FRAME_REQ pulse generator for the CMV300.
//
// WHAT IT MUST DO (CMV300.pdf section 3.7 Figures 4-5, section 3.8 Figure 6):
//   * Start-up, when cam_enable = 1 and clk_locked = 1:
//       clk_en = 1 (CLK_IN starts) -> wait >= 1 us -> sys_res_n = 1 -> wait
//       >= 1 us -> READY (sensor_ready = 1; SPI traffic is allowed only now).
//   * Reset (cam_enable falls, cam_reset pulses, or the clock unlocks):
//       sys_res_n low WITH THE CLOCK STILL RUNNING for >= 1 us (the falling
//       edge restores every register default), then clk_en = 0. If cam_enable
//       is still high after cam_reset, come back up again.
//   * FRAME_REQ: ONE pulse of at least 4 CLK_IN periods (>= 160 ns at 25 MHz)
//     per frame_req_in trigger, only while READY. frame_req_in may arrive as
//     a level - you must NOT pass a level through: edge-detect it, or the
//     sensor free-runs (the testbench checks exactly this). Same for t_exp1.
//   * state must follow your state register so the host can see where a stuck
//     sequencer sits: 0 OFF, 1 CLK_ON, 2 RES_WAIT, 3 READY, 4 RES_LOW.
//
// The PORT LIST IS FROZEN - the wrapper, the testbench and the Python all
// depend on it (INTERFACE.md). Startup/reset sequencing and request pulse
// generation are implemented below.
//============================================================================
module CMV300_Ctrl #(
    parameter integer T_WAIT = 2016,    // suggested: 20 us at 100.8 MHz (20x the minimum)
    parameter integer T_REQ  = 32       // suggested: FRAME_REQ pulse width in okClk cycles (317 ns)
)(
    input  wire       clk,              // okClk, 100.8 MHz
    input  wire       cam_enable,       // level: 1 = bring the sensor up and keep it up
    input  wire       cam_reset,        // pulse: full reset sequence (then back up if cam_enable)
    input  wire       clk_locked,       // the MMCM that generates CLK_IN is locked
    input  wire       frame_req_in,     // trigger: request one frame sequence (edge-detect this!)
    input  wire       t_exp_in,         // trigger: T_EXP1 external-exposure pulse (edge-detect this!)
    output reg        clk_en,           // 1 = CLK_IN runs (gates the ODDR in the wrapper)
    output reg        sys_res_n,        // CVM300_SYS_RES_N (0 = sensor in reset)
    output reg        frame_req,        // CVM300_FRAME_REQ pin
    output reg        t_exp1,           // CVM300_T_EXP1 pin
    output wire       sensor_ready,     // 1 = start-up complete, SPI allowed
    output wire [3:0] state             // your state register (WireOut 0x24 [27:24])
);
    // Startup and reset/shutdown sequencing.
    localparam [3:0]
        OFF      = 4'd0,
        CLK_ON   = 4'd1,
        RES_WAIT = 4'd2,
        READY    = 4'd3,
        RES_LOW  = 4'd4;

    reg [3:0] current_state = OFF;
    reg [31:0] wait_count = 32'd0;

    // Independent histories/timers allow both request outputs to pulse.
    reg frame_req_prev = 1'b0;
    reg t_exp_prev = 1'b0;
    reg [31:0] frame_remaining = 32'd0;
    reg [31:0] exp_remaining = 32'd0;

    wire frame_rise = frame_req_in && !frame_req_prev;
    wire exp_rise = t_exp_in && !t_exp_prev;

    initial begin
        clk_en    = 1'b0;
        sys_res_n = 1'b0;
        frame_req = 1'b0;
        t_exp1    = 1'b0;
    end

    always @(posedge clk) begin
        // Interrupt startup or READY, but do not restart the shutdown timer
        // every cycle while a disable/reset/unlock condition remains asserted.
        if ((current_state == CLK_ON || current_state == RES_WAIT ||
             current_state == READY) &&
            (!cam_enable || cam_reset || !clk_locked)) begin
            sys_res_n     <= 1'b0;
            clk_en        <= 1'b1;
            wait_count    <= 32'd0;
            current_state <= RES_LOW;
        end else begin
            case (current_state)
                OFF: begin
                    clk_en     <= 1'b0;
                    sys_res_n  <= 1'b0;
                    wait_count <= 32'd0;

                    if (cam_enable && clk_locked && !cam_reset) begin
                        clk_en        <= 1'b1;
                        current_state <= CLK_ON;
                    end
                end

                CLK_ON: begin
                    // Clock running, reset asserted: wait before release.
                    if (wait_count == T_WAIT - 1) begin
                        wait_count    <= 32'd0;
                        sys_res_n     <= 1'b1;
                        current_state <= RES_WAIT;
                    end else begin
                        wait_count <= wait_count + 1'b1;
                    end
                end

                RES_WAIT: begin
                    // Reset released: wait again before declaring SPI ready.
                    if (wait_count == T_WAIT - 1) begin
                        wait_count    <= 32'd0;
                        current_state <= READY;
                    end else begin
                        wait_count <= wait_count + 1'b1;
                    end
                end

                READY: begin
                    // Hold the clock enabled and reset released.
                end

                RES_LOW: begin
                    // Keep forwarding the clock while the sensor is in reset.
                    sys_res_n <= 1'b0;
                    clk_en    <= 1'b1;
                    if (wait_count == T_WAIT - 1) begin
                        wait_count    <= 32'd0;
                        clk_en        <= 1'b0;
                        current_state <= OFF;
                    end else begin
                        wait_count <= wait_count + 1'b1;
                    end
                end

                default: begin
                    clk_en        <= 1'b0;
                    sys_res_n     <= 1'b0;
                    wait_count    <= 32'd0;
                    current_state <= OFF;
                end
            endcase
        end
    end

    always @(posedge clk) begin
        // Track inputs even outside READY so a held input is not mistaken
        // for a new request after startup or reset.
        frame_req_prev <= frame_req_in;
        t_exp_prev     <= t_exp_in;

        // Reset/shutdown cancels pulses and takes priority over new requests.
        if (current_state != READY || !cam_enable || cam_reset || !clk_locked) begin
            frame_req       <= 1'b0;
            t_exp1          <= 1'b0;
            frame_remaining <= 32'd0;
            exp_remaining   <= 32'd0;
        end else begin
            // The acceptance edge starts the first of T_REQ high cycles.
            // New edges during an active pulse are ignored, not queued.
            if (frame_req) begin
                if (frame_remaining == 0)
                    frame_req <= 1'b0;
                else
                    frame_remaining <= frame_remaining - 1'b1;
            end else if (frame_rise) begin
                frame_req       <= 1'b1;
                frame_remaining <= T_REQ - 1;
            end

            if (t_exp1) begin
                if (exp_remaining == 0)
                    t_exp1 <= 1'b0;
                else
                    exp_remaining <= exp_remaining - 1'b1;
            end else if (exp_rise) begin
                t_exp1        <= 1'b1;
                exp_remaining <= T_REQ - 1;
            end
        end
    end

    assign sensor_ready = (current_state == READY);
    assign state        = current_state;
endmodule

`timescale 1ns / 1ps
// ECE 437 Midterm Part 2 -- existing Part 1 master with ACK scope marker.
// BUS_INDEX=1: LSM303DLHC bus; BUS_INDEX=0: ADT7420 bus.
// Rebuild with the desired BUS_INDEX. Only one bus is driven in each image.
// Top-level module name is retained for the existing Vivado project.
// PMOD_A1=Y13 in repository Lab 1/xem7310_v1.xdc. If A1 is free, add:
//   set_property PACKAGE_PIN Y13 [get_ports ack_marker_pmod]
//   set_property IOSTANDARD LVCMOS33 [get_ports ack_marker_pmod]
// Probe the physical PMOD_A1 pin and use the adjacent PMOD ground reference.
// Marker rises in State 110, before READ-address ACK (111..114).
// Both bus images use exactly this event. Original Lab 7 WRITE-ACK marker
// is a different event and must not be substituted in the comparison.
// Part 2 Python checks DESIGN_ID=0x50320000+BUS_INDEX. The old Part 1
// Python expects its original ID; keep the original Part 1 source/bitstream.
// Bus 0 uses manual register transactions; accelerometer stream mode is
// intended only for bus 1. Read ADT7420 ID 0x0B (0xCB) / LSM303 CTRL4
// 0x23 (write/read 0x88) for a high data MSB after the read-address ACK.
// Based on your Lab 5 explicit four-state-per-bit FSM. One receive block is
// reused with a byte counter for 1..6 byte reads. All logic uses okClk with
// a clock enable, avoiding generated fabric clocks and USB/data CDC issues.
//
// Default okClk=100.8 MHz, PHASE_DIV=252 -> 400 kHz phase tick, 100 kHz SCL.
// Stream: poll STATUS_REG_A.ZYXDA, then read XL,XH,YL,YH,ZL,ZH at subaddr A8.
// Records are queued in a 512-record FIFO and read over USB PipeOut A0.
// Define MIDTERM_MODERN_FRONTPANEL for the included build script/IP flow;
// otherwise the classic okHost/okWireIn/okWireOut/okPipeOut HDL is used.
module midterm_p1_i2c #(
    parameter integer PHASE_DIV = 252,
    parameter integer BUS_INDEX = 1,
    parameter integer FIFO_ADDR_BITS = 11,
    parameter integer STRETCH_LIMIT = 16383
)(
    output wire [7:0] led,
    output reg ack_marker_pmod = 0,
    input wire sys_clkn, sys_clkp, // retained board ports; okClk clocks this design
    output wire ADT7420_A0, ADT7420_A1,
    output wire HTS221_SPIenable, LPS35_CS, LPS35_SDO,
    output wire CVM300_SPI_EN, CVM300_SPI_CLK, CVM300_SPI_IN,
    output wire CVM300_CLK_IN, CVM300_SYS_RES_N, CVM300_Enable_LVDS,
    output wire CVM300_FRAME_REQ, CVM300_T_EXP1, CVM300_T_EXP2,
    inout wire I2C_SCL_0, I2C_SDA_0, // driven only when BUS_INDEX=0
    inout wire I2C_SCL_1, I2C_SDA_1, // driven only when BUS_INDEX=1 (D2/E2)
    input wire [4:0] okUH,
    output wire [2:0] okHU,
    inout wire [31:0] okUHU,
    inout wire okAA
);
    localparam integer OK_HZ = 100800000;
    localparam integer TICK_HZ = OK_HZ / PHASE_DIV;
    localparam integer SCL_HZ = TICK_HZ / 4;
    localparam integer FIFO_DEPTH = 1 << FIFO_ADDR_BITS;
    localparam integer DIV_BITS = $clog2(PHASE_DIV);
    localparam [7:0] STATE_INIT = 8'd0;
    localparam [31:0] DESIGN_ID = (32'h50320000 + BUS_INDEX);
    wire okClk;
    wire [31:0] PC_control, PC_command;
    wire pipe_read;
    reg [31:0] pipe_data = 0;

    reg [DIV_BITS-1:0] phase_divider = 0;
    wire phase_tick = (phase_divider == PHASE_DIV-1);
    reg [31:0] ticks = 0;
    always @(posedge okClk) begin
        if (phase_tick) begin phase_divider <= 0; ticks <= ticks + 1'b1; end
        else phase_divider <= phase_divider + 1'b1;
    end

    reg SCL = 1, SDA = 1, ACK_bit = 1;
    reg [7:0] State = 0;
    // State immediately preceding READ-address slave ACK.
    // Registered state decode avoids narrow combinational decode glitches.
    // One okClk delay still leaves almost a full phase before ACK assertion.
    always @(posedge okClk) ack_marker_pmod <= (State == 8'd110);
    reg [7:0] SingleByteData = 8'h32, register_addr = 8'h20, write_data = 0;
    reg [47:0] received_data = 0;
    reg [2:0] read_length = 1, byte_index = 0;
    reg command_is_write = 0, busy = 0, done = 0, nack_error = 0;
    reg [2:0] nack_stage = 0;
    reg error_bit = 1;
    reg [15:0] stretch_count = 0;
    reg stream_active = 0, stream_axes = 0, broken_increment = 0;
    reg [7:0] sensor_status = 0;
    reg [31:0] burst_ticks = 0, sample_count = 0;
    reg [31:0] poll_count = 0, not_ready_count = 0, overrun_count = 0;
    reg fifo_overflow = 0;
    reg pipe_underflow = 0;
    reg [31:0] dropped_count = 0;

    assign ADT7420_A0 = 0;
    assign ADT7420_A1 = 0;
    // Preserve the actual SensorBoard_Top safe levels for unused devices.
    assign HTS221_SPIenable = 1'b1;
    assign LPS35_CS = 1'b1;
    assign LPS35_SDO = 1'b0;
    assign {CVM300_SPI_EN, CVM300_SPI_CLK, CVM300_SPI_IN,
            CVM300_CLK_IN, CVM300_SYS_RES_N, CVM300_Enable_LVDS,
            CVM300_FRAME_REQ, CVM300_T_EXP1, CVM300_T_EXP2} = 9'b0;
    assign I2C_SCL_0 = (BUS_INDEX == 0 && !SCL) ? 1'b0 : 1'bz;
    assign I2C_SDA_0 = (BUS_INDEX == 0 && !SDA) ? 1'b0 : 1'bz;
    assign I2C_SCL_1 = (BUS_INDEX == 1 && !SCL) ? 1'b0 : 1'bz;
    assign I2C_SDA_1 = (BUS_INDEX == 1 && !SDA) ? 1'b0 : 1'bz;
    (* ASYNC_REG = "TRUE" *) reg [1:0] scl_sync = 2'b11, sda_sync = 2'b11;
    always @(posedge okClk) begin
        scl_sync <= {scl_sync[0], (BUS_INDEX == 0 ? I2C_SCL_0 : I2C_SCL_1)};
        sda_sync <= {sda_sync[0], (BUS_INDEX == 0 ? I2C_SDA_0 : I2C_SDA_1)};
    end
    wire sda_in = sda_sync[1];
    assign led = {ACK_bit, error_bit,
                  ~{stream_active, busy, done, fifo_overflow, nack_error, pipe_underflow}};

    // One clock domain: dual-port 32-bit FIFO, four words per sample record.
    // PipeOut requires a REGISTERED response on the cycle after ep_read.
    // Words: sequence, phase-tick timestamp, XL/XH/YL/YH, ZL/ZH/status/flags.
    (* ram_style = "block" *) reg [31:0] fifo_mem [0:FIFO_DEPTH-1];
    reg [FIFO_ADDR_BITS-1:0] fifo_wr_ptr = 0, fifo_rd_ptr = 0;
    reg [FIFO_ADDR_BITS:0] fifo_words = 0;
    reg [2:0] pending_words = 0;
    reg [127:0] pending_record = 0;
    reg enqueue = 0;
    reg [127:0] enqueue_data = 0;
    wire fifo_reset_ack = PC_control[1] && !busy && !stream_active;
    wire fifo_room = (fifo_words <= FIFO_DEPTH-4) && (pending_words == 0);
    wire fifo_push = (pending_words != 0);
    wire fifo_pop = pipe_read && (fifo_words != 0);
    always @(posedge okClk) begin
        if (fifo_reset_ack) begin
            fifo_wr_ptr <= 0; fifo_rd_ptr <= 0; fifo_words <= 0;
            pending_words <= 0; pending_record <= 0;
            pipe_data <= 0; pipe_underflow <= 0;
        end else begin
            if (enqueue) begin
                pending_record <= enqueue_data;
                pending_words <= 4;
            end else if (fifo_push) begin
                fifo_mem[fifo_wr_ptr] <= pending_record[31:0];
                pending_record <= pending_record >> 32;
                pending_words <= pending_words - 1'b1;
                fifo_wr_ptr <= fifo_wr_ptr + 1'b1;
            end
            if (fifo_pop) begin
                pipe_data <= fifo_mem[fifo_rd_ptr];
                fifo_rd_ptr <= fifo_rd_ptr + 1'b1;
            end else if (pipe_read) begin
                pipe_data <= 0;
                pipe_underflow <= 1;
            end
            case ({fifo_push, fifo_pop})
                2'b10: fifo_words <= fifo_words + 1'b1;
                2'b01: fifo_words <= fifo_words - 1'b1;
                default: ;
            endcase
        end
    end

    always @(posedge okClk) begin
        enqueue <= 0;
        if (fifo_reset_ack) begin fifo_overflow <= 0; dropped_count <= 0; end
        if (phase_tick) begin
            // Allow line rise / sensor clock stretching before the next phase.
            if (busy && SCL && !scl_sync[1]) begin
                if (stretch_count >= STRETCH_LIMIT) begin
                    error_bit <= 0; busy <= 0; done <= 1; stream_active <= 0;
                    SDA <= 1; SCL <= 1; State <= 8'd190;
                end else stretch_count <= stretch_count + 1'b1;
            end else begin
                stretch_count <= 0;
                case (State)
                    STATE_INIT: begin
                        SCL <= 1; SDA <= 1; done <= 0;
                        if (PC_control[0] && !PC_control[1]) begin
                            SingleByteData <= {PC_command[30:24], 1'b0};
                            register_addr <= PC_command[15:8];
                            write_data <= PC_command[23:16];
                            command_is_write <= PC_command[0];
                            read_length <= {1'b0, PC_command[3:1]} + 1'b1;
                            byte_index <= 0; received_data <= 0;
                            ACK_bit <= 1; nack_error <= 0; nack_stage <= 0;
                            error_bit <= 1; busy <= 1;
                            State <= 8'd1;
                            if (PC_command[3:1] > 5) begin
                                error_bit <= 0; busy <= 0; done <= 1; State <= 8'd190;
                            end else if (PC_command[4]) begin
                                // Streaming is accelerometer-only and starts with STATUS.
                                if (PC_command[30:24] != 7'h19 || PC_command[0] ||
                                    fifo_words != 0 || pending_words != 0) begin
                                    error_bit <= 0; busy <= 0; done <= 1; State <= 8'd190;
                                end else begin
                                    stream_active <= 1; stream_axes <= 0;
                                    broken_increment <= PC_command[5];
                                    register_addr <= 8'h27; read_length <= 1;
                                    command_is_write <= 0; sample_count <= 0;
                                    poll_count <= 0; not_ready_count <= 0; overrun_count <= 0;
                                    fifo_overflow <= 0; dropped_count <= 0;
                                end
                            end
                        end
                    end
// ***************************************************
// Start sequence: SDA falls while SCL is high
// ***************************************************
            8'd1  :  begin  SCL <= 1'b1; State <= 8'd194; SDA <= 1'b0; end
            8'd2  :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b0; end

// ***************************************************
// Transmit the 1st BYTE to a sensor
// ***************************************************
            8'd3  :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[7]; end   // transmit bit 7
            8'd4  :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd5  :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd6  :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd7  :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[6]; end   // transmit bit 6
            8'd8  :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd9  :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd10 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd11 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[5]; end   // transmit bit 5
            8'd12 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd13 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd14 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd15 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[4]; end   // transmit bit 4
            8'd16 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd17 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd18 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd19 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[3]; end   // transmit bit 3
            8'd20 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd21 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd22 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd23 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[2]; end   // transmit bit 2
            8'd24 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd25 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd26 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd27 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[1]; end   // transmit bit 1
            8'd28 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd29 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd30 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd31 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[0]; end   // transmit bit 0
            8'd32 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd33 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd34 :  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// Release SDA and read the ACK the sensor drives
// ***************************************************
            8'd35 : begin SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b1; end // let go
            8'd36 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd37 :  begin  SCL <= 1'b1; State <= State + 1'b1; ACK_bit <= sda_in; end   // read the real wire
            8'd38: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
                    nack_error <= 1'b1;
                    nack_stage <= 3'd1;
                    State <= 8'd187;
                end else State <= 8'd39;
            end

// ***************************************************
// Transmit the 2nd BYTE to a sensor
// ***************************************************
            8'd39 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[7]; end   // transmit bit 7
            8'd40 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd41 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd42 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd43 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[6]; end   // transmit bit 6
            8'd44 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd45 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd46 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd47 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[5]; end   // transmit bit 5
            8'd48 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd49 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd50 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd51 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[4]; end   // transmit bit 4
            8'd52 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd53 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd54 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd55 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[3]; end   // transmit bit 3
            8'd56 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd57 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd58 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd59 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[2]; end   // transmit bit 2
            8'd60 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd61 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd62 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd63 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[1]; end   // transmit bit 1
            8'd64 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd65 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd66 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd67 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= register_addr[0]; end   // transmit bit 0
            8'd68 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd69 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd70 :  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// Release SDA and read the ACK the sensor drives
// ***************************************************
            8'd71 : begin SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b1; end   // let go of the line
            8'd72 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd73 :  begin  SCL <= 1'b1; State <= State + 1'b1; ACK_bit <= sda_in; end   // read the real wire
            8'd74: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
                    nack_error <= 1'b1;
                    nack_stage <= 3'd2;
                    State <= 8'd187;
                end else State <= command_is_write ? 8'd151 : 8'd75;
            end

// ***************************************************
// Repeated Start sequence: SDA rises, SCL rises, SDA falls
// ***************************************************
            8'd75 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b1; end 
            8'd76 :  begin  SCL <= 1'b1; State <= 8'd195; end
            8'd77 :  begin  SCL <= 1'b1; State <= 8'd196; SDA <= 1'b0; end   // Repeated Start!
            8'd78 :  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// Transmit the 3rd BYTE (Slave Address + READ Bit)
// ***************************************************
            8'd79 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[7]; end   // bit 7
            8'd80 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd81 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd82 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd83 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[6]; end   // bit 6
            8'd84 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd85 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd86 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd87 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[5]; end   // bit 5
            8'd88 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd89 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd90 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd91 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[4]; end   // bit 4
            8'd92 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd93 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd94 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd95 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[3]; end   // bit 3
            8'd96 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd97 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd98 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd99 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[2]; end   // bit 2
            8'd100:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd101:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd102:  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd103:  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= SingleByteData[1]; end   // bit 1
            8'd104:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd105:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd106:  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd107:  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b1; end                // bit 0 (READ = 1)
            8'd108:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd109:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd110:  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// Release SDA and read the ACK the sensor drives
// ***************************************************
            8'd111: begin SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b1; end   
            8'd112:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd113:  begin  SCL <= 1'b1; State <= State + 1'b1; ACK_bit <= sda_in; end 
            8'd114: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
                    nack_error <= 1'b1;
                    nack_stage <= 3'd3;
                    State <= 8'd187;
                end else State <= 8'd115;
            end

// ***************************************************
// Receive one byte; states 115-150 repeat for each burst byte
// ***************************************************
            8'd115:  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b1; end   // receive bit 7
            8'd116:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd117:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 7] <= sda_in; end
            8'd118:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd119:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 6
            8'd120:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd121:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 6] <= sda_in; end
            8'd122:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd123:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 5
            8'd124:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd125:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 5] <= sda_in; end
            8'd126:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd127:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 4
            8'd128:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd129:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 4] <= sda_in; end
            8'd130:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd131:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 3
            8'd132:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd133:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 3] <= sda_in; end
            8'd134:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd135:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 2
            8'd136:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd137:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 2] <= sda_in; end
            8'd138:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd139:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 1
            8'd140:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd141:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 1] <= sda_in; end
            8'd142:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd143:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 0
            8'd144:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd145:  begin  SCL <= 1'b1; State <= State + 1'b1; received_data[byte_index*8 + 0] <= sda_in; end
            8'd146:  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// ACK intermediate bytes, NACK the last byte of a read.
// ***************************************************
            8'd147: begin SCL <= 1'b0; SDA <= (byte_index + 1 >= read_length); State <= 8'd148; end
            8'd148: begin SCL <= 1'b1; State <= 8'd149; end
            8'd149: begin SCL <= 1'b1; State <= 8'd150; end
            8'd150: begin
                SCL <= 1'b0;
                if (byte_index + 1 >= read_length) State <= 8'd187;
                else begin byte_index <= byte_index + 1'b1; State <= 8'd115; end
            end

// ***************************************************
// Write path: send the value after the register pointer (no repeated START).
// ***************************************************
            8'd151 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[7]; end   // transmit bit 7
            8'd152 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd153 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd154 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd155 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[6]; end   // transmit bit 6
            8'd156 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd157 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd158 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd159 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[5]; end   // transmit bit 5
            8'd160 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd161 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd162 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd163 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[4]; end   // transmit bit 4
            8'd164 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd165 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd166 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd167 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[3]; end   // transmit bit 3
            8'd168 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd169 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd170 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd171 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[2]; end   // transmit bit 2
            8'd172 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd173 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd174 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd175 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[1]; end   // transmit bit 1
            8'd176 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd177 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd178 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd179 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_data[0]; end   // transmit bit 0
            8'd180 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd181 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd182 :  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// Receive ACK after the written data byte.
// ***************************************************
            8'd183: begin SCL <= 1'b0; SDA <= 1'b1; State <= 8'd184; end
            8'd184: begin SCL <= 1'b1; State <= 8'd185; end
            8'd185: begin SCL <= 1'b1; ACK_bit <= sda_in; State <= 8'd186; end
            8'd186: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
                    nack_error <= 1'b1;
                    nack_stage <= 3'd4;
                end
                State <= 8'd187;
            end

// ***************************************************
// Stop sequence: SDA rises while SCL is high
// ***************************************************
            8'd187:  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b0; end
            8'd188:  begin  SCL <= 1'b1; State <= 8'd197; end
            8'd189: begin
                SCL <= 1'b1;
                SDA <= 1'b1;
                if (stream_active) State <= 8'd191;
                else begin busy <= 1'b0; done <= 1'b1; State <= 8'd190; end
            end
            8'd190: begin if (!PC_control[0]) State <= STATE_INIT; end

            // Dispatch a completed internal transaction after STOP.
            8'd191: begin
                if (nack_error || !error_bit || PC_control[2]) begin
                    stream_active <= 0; busy <= 0; done <= 1; State <= 8'd190;
                end else if (stream_axes) begin
                    if (!fifo_room) begin
                        fifo_overflow <= 1; dropped_count <= dropped_count + 1'b1;
                        stream_active <= 0; busy <= 0; done <= 1; State <= 8'd190;
                    end else begin
                        enqueue_data <= {7'd0, broken_increment, sensor_status,
                                         received_data, burst_ticks, sample_count + 32'd1};
                        enqueue <= 1;
                        sample_count <= sample_count + 1'b1;
                        stream_axes <= 0; register_addr <= 8'h27; read_length <= 1;
                        byte_index <= 0; received_data <= 0; State <= 8'd192;
                    end
                end else begin
                    poll_count <= poll_count + 1'b1;
                    if (received_data[3]) begin // STATUS_REG_A.ZYXDA
                        sensor_status <= received_data[7:0];
                        if (received_data[7]) overrun_count <= overrun_count + 1'b1;
                        register_addr <= broken_increment ? 8'h28 : 8'hA8;
                        read_length <= 6; byte_index <= 0; received_data <= 0;
                        stream_axes <= 1; burst_ticks <= ticks; State <= 8'd192;
                    end else begin
                        not_ready_count <= not_ready_count + 1'b1;
                        byte_index <= 0; received_data <= 0; State <= 8'd192;
                    end
                end
            end
            // Explicit bus-free time before the next START (>= 5 us default).
            8'd192: begin State <= 8'd193; end
            8'd193: begin
                if (PC_control[2]) begin
                    stream_active <= 0; busy <= 0; done <= 1; State <= 8'd190;
                end else State <= 8'd1;
            end

            // At a 2.5 us phase tick, START hold, repeated-START setup/hold,
            // and STOP setup need TWO phases (5 us) for standard-mode I2C.
            8'd194: begin State <= 8'd2; end
            8'd195: begin State <= 8'd77; end
            8'd196: begin State <= 8'd78; end
            8'd197: begin State <= 8'd189; end

            //If the FSM ends up here, there was an error in the FSM code.
            //LED[6] will turn on (active low) in that case.
            default: begin error_bit <= 1'b0; State <= 8'd187; end

                endcase
            end
        end
    end

    // Status flags [7:0]: underflow, FIFO-reset acknowledged, FIFO overflow,
    // stream active, FSM/clock error, sensor NACK, DONE, BUSY.
    // NACK stage [10:8], FSM state [23:16]. All endpoints use okClk.
    wire [31:0] wo20 = received_data[31:0];
    wire [31:0] wo21 = {8'd0, State, 5'd0, nack_stage, pipe_underflow,
                        fifo_reset_ack, fifo_overflow, stream_active,
                        ~error_bit, nack_error, done, busy};
    wire [31:0] wo22 = {16'd0, received_data[47:32]};
    wire [31:0] wo23 = fifo_words >> 2; // complete 16-byte records available
    wire [31:0] wo24 = sample_count;
    wire [31:0] wo25 = not_ready_count;
    wire [31:0] wo26 = overrun_count;
    wire [31:0] wo27 = ticks;
    wire [31:0] wo28 = poll_count;
    wire [31:0] wo29 = TICK_HZ;
    wire [31:0] wo2a = SCL_HZ;
    wire [31:0] wo2b = DESIGN_ID;
    wire [31:0] wo2c = dropped_count;
    wire [31:0] wo2d = FIFO_DEPTH / 4;
`ifdef MIDTERM_MODERN_FRONTPANEL
    frontpanel_0 frontpanel_inst (
        .okUH(okUH), .okHU(okHU), .okUHU(okUHU), .okAA(okAA), .okClk(okClk),
        .wi00_ep_dataout(PC_control), .wi01_ep_dataout(PC_command),
        .wo20_ep_datain(wo20), .wo21_ep_datain(wo21), .wo22_ep_datain(wo22),
        .wo23_ep_datain(wo23), .wo24_ep_datain(wo24), .wo25_ep_datain(wo25),
        .wo26_ep_datain(wo26), .wo27_ep_datain(wo27), .wo28_ep_datain(wo28),
        .wo29_ep_datain(wo29), .wo2a_ep_datain(wo2a), .wo2b_ep_datain(wo2b),
        .wo2c_ep_datain(wo2c), .wo2d_ep_datain(wo2d),
        .poa0_ep_read(pipe_read), .poa0_ep_datain(pipe_data));
`else
    wire [112:0] okHE;
    wire [64:0] okEH;
    wire [15*65-1:0] okEHx;
    okHost hostIF (.okUH(okUH), .okHU(okHU), .okUHU(okUHU), .okAA(okAA),
                   .okClk(okClk), .okHE(okHE), .okEH(okEH));
    okWireIn wire10 (.okHE(okHE), .ep_addr(8'h00), .ep_dataout(PC_control));
    okWireIn wire01 (.okHE(okHE), .ep_addr(8'h01), .ep_dataout(PC_command));
    okWireOR #(.N(15)) wireOR (.okEH(okEH), .okEHx(okEHx));
    okWireOut wire20 (.okHE(okHE), .okEH(okEHx[0*65 +: 65]), .ep_addr(8'h20), .ep_datain(wo20));
    okWireOut wire21 (.okHE(okHE), .okEH(okEHx[1*65 +: 65]), .ep_addr(8'h21), .ep_datain(wo21));
    okWireOut wire22 (.okHE(okHE), .okEH(okEHx[2*65 +: 65]), .ep_addr(8'h22), .ep_datain(wo22));
    okWireOut wire23 (.okHE(okHE), .okEH(okEHx[3*65 +: 65]), .ep_addr(8'h23), .ep_datain(wo23));
    okWireOut wire24 (.okHE(okHE), .okEH(okEHx[4*65 +: 65]), .ep_addr(8'h24), .ep_datain(wo24));
    okWireOut wire25 (.okHE(okHE), .okEH(okEHx[5*65 +: 65]), .ep_addr(8'h25), .ep_datain(wo25));
    okWireOut wire26 (.okHE(okHE), .okEH(okEHx[6*65 +: 65]), .ep_addr(8'h26), .ep_datain(wo26));
    okWireOut wire27 (.okHE(okHE), .okEH(okEHx[7*65 +: 65]), .ep_addr(8'h27), .ep_datain(wo27));
    okWireOut wire28 (.okHE(okHE), .okEH(okEHx[8*65 +: 65]), .ep_addr(8'h28), .ep_datain(wo28));
    okWireOut wire29 (.okHE(okHE), .okEH(okEHx[9*65 +: 65]), .ep_addr(8'h29), .ep_datain(wo29));
    okWireOut wire2a (.okHE(okHE), .okEH(okEHx[10*65 +: 65]), .ep_addr(8'h2a), .ep_datain(wo2a));
    okWireOut wire2b (.okHE(okHE), .okEH(okEHx[11*65 +: 65]), .ep_addr(8'h2b), .ep_datain(wo2b));
    okWireOut wire2c (.okHE(okHE), .okEH(okEHx[12*65 +: 65]), .ep_addr(8'h2c), .ep_datain(wo2c));
    okWireOut wire2d (.okHE(okHE), .okEH(okEHx[13*65 +: 65]), .ep_addr(8'h2d), .ep_datain(wo2d));
    okPipeOut pipea0 (.okHE(okHE), .okEH(okEHx[14*65 +: 65]),
                       .ep_addr(8'hA0), .ep_read(pipe_read), .ep_datain(pipe_data));
`endif
endmodule


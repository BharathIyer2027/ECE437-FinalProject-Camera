`timescale 1ns / 1ps
// Adapted from reference/midterm_i2c_20261027.v: original numbered transmit,
// repeated-START, receive and STOP states are retained. The old USB/FIFO/stream
// wrapper is replaced by a captured request and a 64-bit, first-byte-high result.
// One controller per bus. scl_low/sda_low mean pull low, otherwise release.
// NACKs are reported in ACK_frames. error_bit denotes timeout, contention or
// illegal state. done remains asserted until the next accepted request/reset.
module I2C_Master #(
    parameter integer TICK_DIVIDE=252,
    parameter integer TIMEOUT_CYCLES=1008000
)(
    input wire clk,rst,start,
    input wire [6:0] address,
    input wire [7:0] register_address,write_data,
    input wire write_enable,
    input wire [7:0] read_length, // 0 -> 1, >8 -> 8
    input wire scl_in,sda_in,
    output wire scl_low,sda_low,
    output reg [3:0] ACK_frames,
    output reg [63:0] rx_data,
    output reg busy,done,error_bit,
    output reg [7:0] State
);
    initial begin ACK_frames=0;rx_data=0;busy=0;done=0;error_bit=0;State=0;end
    localparam integer TW=(TICK_DIVIDE<2)?1:$clog2(TICK_DIVIDE);
    localparam integer WW=(TIMEOUT_CYCLES<2)?1:$clog2(TIMEOUT_CYCLES);
    reg [TW-1:0] phase_count=0;
    reg [WW-1:0] wait_count=0;
    reg SCL=1,SDA=1,ACK_bit=1;
    assign scl_low=~SCL;
    assign sda_low=~SDA;
    (* ASYNC_REG="TRUE" *) reg [1:0] scl_sync=3,sda_sync=3;
    reg [7:0] SingleByteData=0,register_addr=0,write_value=0;
    reg command_is_write=0;
    reg [3:0] receive_count=1;
    reg [2:0] byte_index=0;
    wire free_state=(State>=198 && State<=201);
    wire blocked=(SCL && !scl_sync[1]) || (free_state && !sda_sync[1]);
    wire tx_sample=(State[1:0]==1) && ((State>=5 && State<=33) ||
        (State>=41 && State<=69) || (State>=81 && State<=109) ||
        (State>=153 && State<=181));
    always @(posedge clk) begin
        scl_sync<={scl_sync[0],scl_in};
        sda_sync<={sda_sync[0],sda_in};
        if (rst) begin
            SCL<=1;SDA<=1;State<=0;busy<=0;done<=0;error_bit<=0;
            ACK_bit<=1;ACK_frames<=0;rx_data<=0;byte_index<=0;
            phase_count<=0;wait_count<=0;
        end else if (!busy) begin
            SCL<=1;SDA<=1;State<=0;wait_count<=0;
            if (start) begin
                SingleByteData<={address,1'b0};register_addr<=register_address;
                write_value<=write_data;command_is_write<=write_enable;
                receive_count<=(read_length==0)?1:((read_length>8)?8:read_length[3:0]);
                byte_index<=0;rx_data<=0;ACK_bit<=1;ACK_frames<=0;
                busy<=1;done<=0;error_bit<=0;State<=198;phase_count<=TICK_DIVIDE-1;
            end
        end else if (blocked) begin
            // Restart the high interval at the actual pin level, including
            // synchronizer latency and slave stretching. Bound a stuck bus.
            phase_count<=TICK_DIVIDE-1;
            if (State==199) State<=198;
            if (State==201) State<=200;
            if (wait_count==TIMEOUT_CYCLES-1) begin
                SCL<=1;SDA<=1;busy<=0;done<=1;error_bit<=1;
                rx_data<=0;State<=0;wait_count<=0;
            end else wait_count<=wait_count+1'b1;
        end else begin
            wait_count<=0;
            if (phase_count!=0) phase_count<=phase_count-1'b1;
            else begin
                phase_count<=TICK_DIVIDE-1;
                if (tx_sample && SDA && !sda_sync[1]) begin
                    SCL<=1;SDA<=1;busy<=0;done<=1;error_bit<=1;rx_data<=0;State<=0;
                end else case (State)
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
            8'd37 :  begin  SCL <= 1'b1; State <= State + 1'b1; ACK_bit <= sda_sync[1]; ACK_frames[0] <= sda_sync[1]; end   // read the real wire
            8'd38: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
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
            8'd73 :  begin  SCL <= 1'b1; State <= State + 1'b1; ACK_bit <= sda_sync[1]; ACK_frames[1] <= sda_sync[1]; end   // read the real wire
            8'd74: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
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
            8'd113:  begin  SCL <= 1'b1; State <= State + 1'b1; ACK_bit <= sda_sync[1]; ACK_frames[2] <= sda_sync[1]; end 
            8'd114: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
                    State <= 8'd187;
                end else State <= 8'd115;
            end

// ***************************************************
// Receive one byte; states 115-150 repeat for each burst byte
// ***************************************************
            8'd115:  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b1; end   // receive bit 7
            8'd116:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd117:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 7] <= sda_sync[1]; end
            8'd118:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd119:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 6
            8'd120:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd121:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 6] <= sda_sync[1]; end
            8'd122:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd123:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 5
            8'd124:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd125:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 5] <= sda_sync[1]; end
            8'd126:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd127:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 4
            8'd128:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd129:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 4] <= sda_sync[1]; end
            8'd130:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd131:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 3
            8'd132:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd133:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 3] <= sda_sync[1]; end
            8'd134:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd135:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 2
            8'd136:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd137:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 2] <= sda_sync[1]; end
            8'd138:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd139:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 1
            8'd140:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd141:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 1] <= sda_sync[1]; end
            8'd142:  begin  SCL <= 1'b0; State <= State + 1'b1; end

            8'd143:  begin  SCL <= 1'b0; State <= State + 1'b1; end   // receive bit 0
            8'd144:  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd145:  begin  SCL <= 1'b1; State <= State + 1'b1; rx_data[56-byte_index*8 + 0] <= sda_sync[1]; end
            8'd146:  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// ACK intermediate bytes, NACK the last byte of a read.
// ***************************************************
            8'd147: begin SCL <= 1'b0; SDA <= ({1'b0,byte_index} + 1'b1 >= receive_count); State <= 8'd148; end
            8'd148: begin SCL <= 1'b1; State <= 8'd149; end
            8'd149: begin SCL <= 1'b1; State <= 8'd150; end
            8'd150: begin
                SCL <= 1'b0;
                if ({1'b0,byte_index} + 1'b1 >= receive_count) State <= 8'd187;
                else begin byte_index <= byte_index + 1'b1; State <= 8'd115; end
            end

// ***************************************************
// Write path: send the value after the register pointer (no repeated START).
// ***************************************************
            8'd151 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[7]; end   // transmit bit 7
            8'd152 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd153 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd154 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd155 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[6]; end   // transmit bit 6
            8'd156 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd157 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd158 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd159 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[5]; end   // transmit bit 5
            8'd160 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd161 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd162 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd163 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[4]; end   // transmit bit 4
            8'd164 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd165 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd166 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd167 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[3]; end   // transmit bit 3
            8'd168 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd169 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd170 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd171 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[2]; end   // transmit bit 2
            8'd172 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd173 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd174 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd175 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[1]; end   // transmit bit 1
            8'd176 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd177 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd178 :  begin  SCL <= 1'b0; State <= State + 1'b1; end
            8'd179 :  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= write_value[0]; end   // transmit bit 0
            8'd180 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd181 :  begin  SCL <= 1'b1; State <= State + 1'b1; end
            8'd182 :  begin  SCL <= 1'b0; State <= State + 1'b1; end

// ***************************************************
// Receive ACK after the written data byte.
// ***************************************************
            8'd183: begin SCL <= 1'b0; SDA <= 1'b1; State <= 8'd184; end
            8'd184: begin SCL <= 1'b1; State <= 8'd185; end
            8'd185: begin SCL <= 1'b1; ACK_bit <= sda_sync[1]; ACK_frames[2] <= sda_sync[1]; State <= 8'd186; end
            8'd186: begin
                SCL <= 1'b0;
                if (ACK_bit) begin
                end
                State <= 8'd187;
            end

// ***************************************************
// Stop sequence: SDA rises while SCL is high
// ***************************************************
            8'd187:  begin  SCL <= 1'b0; State <= State + 1'b1; SDA <= 1'b0; end
            8'd188:  begin  SCL <= 1'b1; State <= 8'd197; end
            8'd189: begin SCL<=1;SDA<=1;State<=200;end
            // Retain the midterm's two-phase setup/hold extensions.
            8'd194: begin State<=8'd2;end
            8'd195: begin State<=8'd77;end
            8'd196: begin State<=8'd78;end
            8'd197: begin State<=8'd189;end
            // Two complete observed-high bus-free phases before/after a request.
            8'd198: begin State<=199;end
            8'd199: begin State<=1;end
            8'd200: begin State<=201;end
            8'd201: begin busy<=0;done<=1;State<=0;end
            default: begin
                SCL<=1;SDA<=1;busy<=0;done<=1;error_bit<=1;rx_data<=0;State<=0;
            end
                endcase
            end
        end
    end
endmodule

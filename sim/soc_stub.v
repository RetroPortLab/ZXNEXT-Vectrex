module host_soc #(parameter RAM_WORDS=0, MS_DIV=0, UART_DIV=0, STACK=0)(
	input clk, input reset, output reg io_osd=0, output reg io_strobe=0, output reg [15:0] io_din=0,
	output sd_cs_n, output sd_card, output sd_flash, output sd_sclk, output sd_mosi, input sd_miso,
	input [1:0] i2c_in, output [1:0] i2c_low, input [1:0] ps2_clk_in, input [1:0] ps2_dat_in, output [1:0] ps2_clk_low, output [1:0] ps2_dat_low,
	input [55:0] keyb_matrix, input [5:0] joy_l, input [5:0] joy_r, input [2:0] buttons, input [23:0] joy_raw,
	output uart_tx, output [7:0] post_code, output trap,
	output [7:0] misc, output [15:0] video_cfg, output [31:0] core_cfg,
	input [31:0] core_status, input [31:0] core_status2, input [31:0] core_status3,
	output dl_req_t, input dl_ack_t, output dl_rd, output [20:0] dl_addr, output [15:0] dl_data, input [15:0] dl_q, output [17:0] dl_last,
	output [31:0] core_cfg2, core_cfg3, core_cfg4, core_cfg5, core_cfg6, core_cfg7, core_cfg8, output [10:0] key,
	input [3:0] blk_rd, input [3:0] blk_wr, input [127:0] blk_lba, output [3:0] blk_ack, output [31:0] blk_res,
	output [8:0] buff_addr, output [7:0] buff_dout, output buff_wr, input [31:0] buff_din, output [3:0] img_mounted, output [31:0] img_size, output img_readonly);
	reg [31:0] c1 /*verilator public_flat_rw*/ = 0;
	reg [31:0] c2 /*verilator public_flat_rw*/ = 0;
	reg [31:0] c3 /*verilator public_flat_rw*/ = 0;
	reg [31:0] c4 /*verilator public_flat_rw*/ = 0;
	reg [31:0] c6 /*verilator public_flat_rw*/ = 0;
	reg [31:0] c7 /*verilator public_flat_rw*/ = 0;
	reg [31:0] c8 /*verilator public_flat_rw*/ = 0;
	reg [15:0] vc /*verilator public_flat_rw*/ = 16'h4000;
	reg  [7:0] ms /*verilator public_flat_rw*/ = 0;
	wire [31:0] st1 /*verilator public_flat_rd*/ = core_status;
	wire [31:0] st2 /*verilator public_flat_rd*/ = core_status2;
	wire [31:0] st3 /*verilator public_flat_rd*/ = core_status3;
	assign core_cfg=c1, core_cfg2=c2, core_cfg3=c3, core_cfg4=c4, core_cfg6=c6, core_cfg8=c8, core_cfg5=0, core_cfg7=c7;
	assign video_cfg=vc, misc=ms, dl_req_t=0, dl_rd=0, dl_addr=0, dl_data=0, key=0, blk_ack=0;
	assign sd_cs_n=1, sd_card=0, sd_flash=0, sd_sclk=0, sd_mosi=1, ps2_clk_low=0, ps2_dat_low=0, uart_tx=1;
endmodule

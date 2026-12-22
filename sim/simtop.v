module simtop(input clk_sys, input clk_mem, input clk_vid, input reset, input [5:0] joy_pins, output joy_sel, output sd_cs_n, sd_sclk, sd_mosi, input sd_miso, input [2:0] buttons_n);
	wire [20:0] a; wire [15:0] d, en; wire ce, oe, we, ub, lb;
	reg [15:0] mem [0:2097151] /*verilator public_flat_rw*/;
	// asynchronous SRAM: read data follows; a write is latched while WE is low
	wire [15:0] q = mem[a];
	wire [15:0] bus = (!oe && we) ? q : (d & en);
	reg [31:0] clash /*verilator public_flat_rd*/ = 0;
	always @(negedge clk_mem) if (!oe && en != 0) clash <= clash + 1;
	always @(posedge we) begin
		if (!lb) mem[a][7:0] <= d[7:0];
		if (!ub) mem[a][15:8] <= d[15:8];
	end
	wire [7:0] r, g, b; wire hs, vs;
	vectrexnext_core core(.clk_sys(clk_sys), .clk_mem(clk_mem), .clk_vid(clk_vid), .clk_vid5(clk_vid), .reset(reset), .vid_rst(reset),
		.sram_a(a), .sram_dout(d), .sram_dout_en(en), .sram_din(bus), .sram_ce_n(ce), .sram_oe_n(oe), .sram_we_n(we), .sram_ub_n(ub), .sram_lb_n(lb),
		.sd_cs_n(sd_cs_n), .sd_cs1_n(), .sd_sclk(sd_sclk), .sd_mosi(sd_mosi), .sd_miso(sd_miso), .ps2_clk_in(2'b11), .ps2_dat_in(2'b11), .ps2_clk_low(), .ps2_dat_low(),
		.keyb_row_n(), .keyb_col_n(7'h7F), .joy_pins(joy_pins), .joy_sel(joy_sel), .buttons_n(buttons_n), .uart_tx(),
		.audio_l(), .audio_r(), .vga_r(r), .vga_g(g), .vga_b(b), .vga_hs(hs), .vga_vs(vs), .tmds_p(), .tmds_n(), .misc(), .video_cfg());
	// the picture as HDMI takes it (or the 15 kHz one)
	wire [23:0] prgb /*verilator public_flat_rd*/ = core.video.rgb2;
	wire pde /*verilator public_flat_rd*/ = core.video.de2;
	wire pvs /*verilator public_flat_rd*/ = core.video.vs2;
	reg [8:0] qmax /*verilator public_flat_rd*/ = 0;
	wire [8:0] qfill = core.mem.q_w - core.mem.q_r;
	always @(posedge clk_sys) if (qfill > qmax) qmax <= qfill;
	reg [7:0] merged /*verilator public_flat_rd*/ = 0;
	reg [7:0] shown /*verilator public_flat_rd*/ = 0;
	always @(posedge clk_mem) begin if (core.mem.d_eof && (core.mem.lv || core.mem.free == 0)) merged <= merged + 1; if (core.mem.vs_e && core.mem.lv) shown <= shown + 1; end
	wire [7:0] dpost /*verilator public_flat_rd*/ = core.post_code;
	wire [31:0] dst /*verilator public_flat_rd*/ = core.core_status;
	// the VGA connector's 15 kHz signal, and (pos 0) that it is as the picture's own timing
	wire [23:0] vrgb /*verilator public_flat_rd*/ = {r, g, b};
	reg vh /*verilator public_flat_rd*/ = 0, vv /*verilator public_flat_rd*/ = 0;
	reg [31:0] vbad /*verilator public_flat_rd*/ = 0;
	always @(posedge clk_vid) begin
		vh <= core.video.hsx_d[5]; vv <= core.video.vsx_d[5];
		if (core.video.m15 && (core.video.hsx_d[5] != hsv || core.video.vsx_d[5] != pvs || (core.video.blx_d[5] && pde))) vbad <= vbad + 1;
	end
	wire hsv = core.video.hs2;
	wire pe /*verilator public_flat_rd*/ = core.video.m15 ? core.video.pe15 : 1'b1;
endmodule

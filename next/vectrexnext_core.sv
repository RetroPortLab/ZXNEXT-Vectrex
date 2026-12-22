// NEXTVectrex core: the Vectrex (rtl/vectrex.vhd: MiSTer's, by Dar, Sorgelig
// and Videodr0me) with the Next's I/O.  The shell is NEXTGX4000's (the
// control CPU and its firmware, the pads, Start + Z for the menu, the sound's
// low-pass and jack DAC) on NEXTOric's clocks and SRAM timing (vx_mem.sv).
//
// clk_sys is MiSTer's 24 MHz; clk_mem, four times it and in phase, runs the
// SRAM and the vector frame buffer.
//
// core_cfg (control CPU register 0x1C):
//   [0]     run (0 holds the console in reset)   [1] cold: that reset clears the RAM
//   [2]     BIOS revision 1 (else 3)             [3] paused
//   [5:4]   speech level                         [6] VecVoice on port 2
//   [7]     the stick eases out and back (else full at once)
//   [8]     the mouse is player 1's stick
//   [11]    Mega Drive pads                      [12] player 1 on the right-hand port
//   [14:13] low-pass: 0 off, 1 light, 2 strong
//   [16]    the pads held off (the menu is open)
//   [18:17] beam threshold (MiSTer's: Z 20, 24, 28, off)
//   [20:19] brightness: reduced, standard, bright, boost
//   [22:21] trails: off, short, medium, long
//   [24:23] glow: off, light, medium, strong
//   [27:25] the tube's colour (video_vx.sv)
//   [29:28] 0 upright, 1 turned left, 2 turned right
// core_cfg2 (0x2D): a job for each pad button, 4 bits each: B, C, Z, Y, X, A,
//   Start, Mode: 0 none, 1-4 buttons 1-4, 5 half push, 6 pause, 7 reset
// core_cfg3 (0x2E): the high score's bytes: [7:0] data, [8] write, [23:12]
//   address, [24] turned over: do it (core_status3 has the byte read)
// core_cfg4 (0x2F): the cartridge: [15:0] address mask, [16] there, [17]
//   flash (four banks), [20:18] its EEPROM, [23:21] its high score's layout
// core_cfg5 (0x30): the speech ROM's bytes: [7:0] data, [19:8] address, [20] write
// core_cfg6 (0x31): the mouse's packets as MiSTer's ps2_mouse
// core_cfg7 (0x32): the picture's position (video_vx.sv's pos)
// core_cfg8 (0x33): [11:0] player 1's bits from the keyboard, [23:12] 2's
// video_cfg (0x1B): [0] overlay, [2:1] its tint, [4:3] its printing, [14] 720p
//
// core_status (0x1D): [7:0] counts the saves' changes, [8] the flash or the
//   EEPROM is busy, [15] paused
// core_status2 (0x1E): [7:0] counts the game's redraws
//
// SRAM (bytes): 0 the cartridge, its EEPROM and the BIOS (rtl/vx_cart.sv);
// 0x100000 the overlay; 0x200000 the frames (vx_mem.sv)
//
// GPL-3.0 (Tyke / Retro Port Lab; the Vectrex: Dar, Sorgelig, Alan
// Steremberg and Videodr0me)
`default_nettype none

module vectrexnext_core
(
	input  wire        clk_sys,       // 24 MHz
	input  wire        clk_mem,       // 96 MHz, in phase
	input  wire        clk_vid,
	input  wire        clk_vid5,
	input  wire        reset,
	input  wire        vid_rst,

	// SRAM
	output wire [20:0] sram_a,
	output wire [15:0] sram_dout,
	output wire [15:0] sram_dout_en,
	input  wire [15:0] sram_din,
	output wire        sram_ce_n,
	output wire        sram_oe_n,
	output wire        sram_we_n,
	output wire        sram_ub_n,
	output wire        sram_lb_n,

	// SD card
	output wire sd_cs_n,
	output wire sd_cs1_n,
	output wire sd_sclk,
	output wire sd_mosi,
	input  wire sd_miso,

	// PS/2
	input  wire [1:0] ps2_clk_in,
	input  wire [1:0] ps2_dat_in,
	output wire [1:0] ps2_clk_low,
	output wire [1:0] ps2_dat_low,

	// Next keyboard, joysticks, buttons
	output wire [7:0] keyb_row_n,
	input  wire [6:0] keyb_col_n,
	input  wire [5:0] joy_pins,
	output wire joy_sel,
	input  wire [2:0] buttons_n,
	output wire uart_tx,

	// audio, video
	output wire        audio_l,
	output wire        audio_r,
	output wire  [7:0] vga_r, vga_g, vga_b,
	output wire        vga_hs, vga_vs,
	output wire  [3:0] tmds_p, tmds_n,

	output wire  [7:0] misc,
	output wire [15:0] video_cfg
);

assign sram_ce_n = 1'b0;
wire        io_osd, io_strobe;
wire [15:0] io_din;

// ------------------------------------------------------------------ control CPU
wire [55:0] keyb_matrix;
wire  [5:0] joy_l, joy_r, ext_l, ext_r;
wire [31:0] core_cfg, core_cfg2, core_cfg3, core_cfg4, core_cfg5, core_cfg6, core_cfg7, core_cfg8;
wire        soc_uart_tx;
wire  [7:0] post_code;
wire        dl_req_t;
wire        dl_ack_t;
wire        dl_rd;
wire [20:0] dl_addr;
wire [15:0] dl_data;
wire [15:0] dl_q;
wire [10:0] ps2_key;
wire [31:0] core_status, core_status2, core_status3;

reg [2:0] btn_s1 = 0, btn_s2 = 0;
always @(posedge clk_sys) begin btn_s1 <= ~buttons_n; btn_s2 <= btn_s1; end

wire soc_sd_cs_n, soc_sd_card, soc_flash;
assign sd_cs_n  = soc_sd_cs_n |  soc_sd_card | soc_flash;
assign sd_cs1_n = soc_sd_cs_n | ~soc_sd_card | soc_flash;

localparam FW_WORDS = 14336;    // 56 KB, 14 block RAMs (fw_a.hex ... fw_n.hex)
host_soc #(
	.RAM_WORDS(FW_WORDS),
	.MS_DIV   (23999),          // 24 MHz: 24000 clocks a ms
	.UART_DIV (207),            // 208 clocks a bit: 115200 baud
	.STACK    (FW_WORDS * 4)
) soc (
	.clk          (clk_sys),
	.reset        (reset),
	.io_osd       (io_osd),
	.io_strobe    (io_strobe),
	.io_din       (io_din),
	.sd_cs_n      (soc_sd_cs_n),
	.sd_card      (soc_sd_card),
	.sd_flash     (soc_flash),
	.sd_sclk      (sd_sclk),
	.sd_mosi      (sd_mosi),
	.sd_miso      (sd_miso),
	.ps2_clk_in   (ps2_clk_in),
	.ps2_dat_in   (ps2_dat_in),
	.ps2_clk_low  (ps2_clk_low),
	.ps2_dat_low  (ps2_dat_low),
	.keyb_matrix  (keyb_matrix),
	.joy_l        (joy_l),
	.joy_r        (joy_r),
	.buttons      (btn_s2),
	.joy_raw      ({ext_r[5], ext_l[5], ext_r[4:0], joy_r, ext_l[4:0], joy_l}),
	.uart_tx      (soc_uart_tx),
	.i2c_in       (2'b11),
	.i2c_low      (),
	.post_code    (post_code),
	.trap         (),
	.misc         (misc),
	.video_cfg    (video_cfg),
	.core_cfg     (core_cfg),
	.core_status  (core_status),
	.core_status2 (core_status2),
	.core_status3 (core_status3),
	.dl_req_t     (dl_req_t),
	.dl_ack_t     (dl_ack_t),
	.dl_rd        (dl_rd),
	.dl_addr      (dl_addr),
	.dl_data      (dl_data),
	.dl_q         (dl_q),
	.dl_last      (),
	.core_cfg2    (core_cfg2),
	.core_cfg3    (core_cfg3),
	.core_cfg4    (core_cfg4),
	.core_cfg5    (core_cfg5),
	.core_cfg6    (core_cfg6),
	.core_cfg7    (core_cfg7),
	.core_cfg8    (core_cfg8),
	.key          (ps2_key),
	.blk_rd       (4'd0),
	.blk_wr       (4'd0),
	.blk_lba      (128'd0),
	.blk_ack      (),
	.blk_res      (),
	.buff_addr    (),
	.buff_dout    (),
	.buff_wr      (),
	.buff_din     (32'd0),
	.img_mounted  (),
	.img_size     (),
	.img_readonly ()
);

next_keyb keyb (.clk(clk_sys), .row_n(keyb_row_n), .col_n(keyb_col_n), .matrix(keyb_matrix));


reg  [31:0] cfg = 0, cfg2 = 0, cfg3 = 0, cfg4 = 0, cfg6 = 0;
reg  [20:0] cfg5 = 0;
reg  [23:0] cfg8 = 0;
always @(posedge clk_sys) begin
	cfg <= core_cfg; cfg2 <= core_cfg2; cfg3 <= core_cfg3; cfg4 <= core_cfg4; cfg5 <= core_cfg5[20:0]; cfg6 <= core_cfg6; cfg8 <= core_cfg8[23:0];
end

wire md_en = cfg[11];
wire joy_p7;
next_joystick #(.SLOT(47999), .STEP(287), .MID(254)) joy   // 2 ms, 12 us at 24 MHz
(
	.clk  (clk_sys),
	.p1(joy_pins[0]), .p2(joy_pins[1]), .p3(joy_pins[2]), .p4(joy_pins[3]), .p6(joy_pins[4]), .p9(joy_pins[5]),
	.md_en(md_en),
	.sel  (joy_sel),
	.p7   (joy_p7),
	.joy_l(joy_l),
	.joy_r(joy_r),
	.ext_l(ext_l),
	.ext_r(ext_r)
);
// (pin 7 is the pads' select line with Mega Drive pads, else the debug UART)
assign uart_tx = md_en ? joy_p7 : soc_uart_tx;

// ------------------------------------------------------------------ pads
// A port's buttons, a bit each: {Mode, Start, A, X, Y, Z, C, B}
function automatic [7:0] pad_btn(input [5:0] j, input [5:0] e);
	pad_btn = {e[5], e[4], e[3], e[2], e[1], e[0], j[5], j[4]};
endfunction
// a player: [0] right [1] left [2] down [3] up [4]-[7] buttons 1-4
// [8] half push [9] pause [10] reset
function automatic [11:0] pad_joy(input [5:0] j, input [5:0] e, input [31:0] map);
	integer b;
	reg [7:0] p;
	begin
		p = pad_btn(j, e);
		pad_joy = {8'd0, j[3:0]};
		for (b = 0; b < 8; b = b + 1)
			if (p[b] && map[b * 4 +: 4] != 0 && map[b * 4 +: 4] < 4'd8)
				pad_joy[4'd3 + map[b * 4 +: 4]] = 1'b1;
	end
endfunction

// Start + Z opens the menu (NEXT7800 0.21's start_gate: neither goes
// through to the game on the way to the chord)
wire [7:0] pb_l0 = pad_btn(joy_l, md_en ? ext_l : 6'd0);
wire [7:0] pb_r0 = pad_btn(joy_r, md_en ? ext_r : 6'd0);
wire       st_l, st_r, zt_l, zt_r;
start_gate sg_l (.clk(clk_sys), .start(pb_l0[6]), .z(pb_l0[2]), .out(st_l));
start_gate sg_r (.clk(clk_sys), .start(pb_r0[6]), .z(pb_r0[2]), .out(st_r));
start_gate zg_l (.clk(clk_sys), .start(pb_l0[2]), .z(pb_l0[6]), .out(zt_l));
start_gate zg_r (.clk(clk_sys), .start(pb_r0[2]), .z(pb_r0[6]), .out(zt_r));
reg  chord_l = 0, chord_r = 0;
always @(posedge clk_sys) begin
	if (pb_l0[6] & pb_l0[2]) chord_l <= 1; else if (~|pb_l0 && ~|joy_l[3:0]) chord_l <= 0;
	if (pb_r0[6] & pb_r0[2]) chord_r <= 1; else if (~|pb_r0 && ~|joy_r[3:0]) chord_r <= 0;
end
wire  [5:0] ext_lg = md_en ? {ext_l[5], st_l, ext_l[3:1], zt_l} : 6'd0;
wire  [5:0] ext_rg = md_en ? {ext_r[5], st_r, ext_r[3:1], zt_r} : 6'd0;
wire [11:0] pj_l = (chord_l | (pb_l0[6] & pb_l0[2])) ? 12'd0 : pad_joy(joy_l, ext_lg, cfg2);
wire [11:0] pj_r = (chord_r | (pb_r0[6] & pb_r0[2])) ? 12'd0 : pad_joy(joy_r, ext_rg, cfg2);
wire        pads_off = cfg[16];
reg  [11:0] joy0 = 0, joy1 = 0;
always @(posedge clk_sys) begin
	joy0 <= pads_off ? 12'd0 : (cfg[12] ? pj_r : pj_l) | cfg8[11:0];    // player 1
	joy1 <= pads_off ? 12'd0 : (cfg[12] ? pj_l : pj_r) | cfg8[23:12];   // player 2
end

// a pad's reset job: the console's reset button (the RAM stays)
reg  [21:0] pad_rst = 0;
reg   [3:0] run_s = 0;
always @(posedge clk_sys) begin
	run_s <= {run_s[2:0], cfg[0] & ~reset};
	if (joy0[10] | joy1[10]) pad_rst <= 22'h1FFFFF;
	else if (pad_rst != 0) pad_rst <= pad_rst - 1'd1;
end
wire core_reset = ~run_s[3] | (pad_rst != 0);
// paused: a pad's pause job turns it over; or the menu holds it
reg  pz_d = 0, halt = 0;
always @(posedge clk_sys) begin
	pz_d <= joy0[9] | joy1[9];
	if (core_reset) halt <= 0;
	else if ((joy0[9] | joy1[9]) & ~pz_d) halt <= ~halt;
end
wire paused = (halt | cfg[3]) & ~core_reset;

// ------------------------------------------------------------------ the sticks
// The Vectrex's are analogue: -128..127 each way, up and right positive.
// From a d-pad: all the way at once, or easing out (a fifth of a second)
// and back; the half push job stops it half way.  The mouse moves player
// 1's directly, and it springs back when the mouse rests.
reg  [15:0] tick_c = 0;
wire        tick = tick_c == 16'd38399;                   // 1.6 ms
always @(posedge clk_sys) tick_c <= tick ? 16'd0 : tick_c + 1'd1;
function automatic signed [7:0] goal(input plus, input minus, input half);
	goal = (plus == minus) ? 8'sd0 : plus ? (half ? 8'sd56 : 8'sd127) : (half ? -8'sd56 : -8'sd128);
endfunction
function automatic signed [7:0] ease(input signed [7:0] a, input signed [7:0] g);
	reg signed [8:0] d, st;
	begin
		d  = $signed({g[7], g}) - $signed({a[7], a});
		// (back to the middle, or across it, four times as fast)
		st = (g == 0 || (a[7] != g[7] && a != 0)) ? 9'sd4 : 9'sd1;
		ease = d > st ? 8'(a + st) : d < -st ? 8'(a - st) : g;
	end
endfunction
function automatic signed [7:0] sat(input signed [10:0] v);
	sat = v > 11'sd127 ? 8'sd127 : v < -11'sd128 ? -8'sd128 : v[7:0];
endfunction
wire signed [7:0] gx0 = goal(joy0[0], joy0[1], joy0[8]), gy0 = goal(joy0[3], joy0[2], joy0[8]);
wire signed [7:0] gx1 = goal(joy1[0], joy1[1], joy1[8]), gy1 = goal(joy1[3], joy1[2], joy1[8]);
reg  signed [7:0] sx0 = 0, sy0 = 0, sx1 = 0, sy1 = 0;
reg         ms_t = 0;
reg   [6:0] ms_rest = 0;                                  // ticks since the mouse moved
reg  signed [7:0] mx = 0, my = 0;
wire [24:0] ps2_mouse = cfg6[24:0];
reg   [1:0] ms_btn = 0;
always @(posedge clk_sys) begin
	if (!cfg[7]) begin sx0 <= gx0; sy0 <= gy0; sx1 <= gx1; sy1 <= gy1; end
	else if (tick) begin sx0 <= ease(sx0, gx0); sy0 <= ease(sy0, gy0); sx1 <= ease(sx1, gx1); sy1 <= ease(sy1, gy1); end
	ms_t <= ps2_mouse[24];
	if (!cfg[8] || pads_off) begin mx <= 0; my <= 0; ms_btn <= 0; end
	else if (ms_t != ps2_mouse[24]) begin
		mx <= sat($signed({{3{mx[7]}}, mx}) + $signed({{2{ps2_mouse[4]}}, ps2_mouse[4], ps2_mouse[15:8]}));
		my <= sat($signed({{3{my[7]}}, my}) + $signed({{2{ps2_mouse[5]}}, ps2_mouse[5], ps2_mouse[23:16]}));
		ms_btn <= ps2_mouse[1:0];
		ms_rest <= 0;
	end
	else if (tick) begin
		if (!ms_rest[6]) ms_rest <= ms_rest + 1'd1;       // (0.1 s)
		else begin mx <= ease(mx, 8'sd0); my <= ease(my, 8'sd0); end
	end
end
reg  signed [7:0] px0 = 0, py0 = 0;
always @(posedge clk_sys) begin px0 <= (mx != 0) ? mx : sx0; py0 <= (my != 0) ? my : sy0; end

// ------------------------------------------------------------------ the console
wire signed [19:0] beam_x, beam_y;
wire  [7:0] beam_z;
wire        beam_on, beam_ce, beam_zero_n, t2_reload;
wire [15:0] t2_period;
wire signed [9:0] audio;
wire [18:0] mem_addr;
wire        mem_inval;
wire  [7:0] mem_q;
reg   [7:0] mem_qs = 0;
always @(posedge clk_sys) mem_qs <= mem_q;
wire        aux_req, aux_ack, aux_we;
wire [18:0] aux_addr;
wire  [7:0] aux_d, aux_q;
wire        cart_busy, cart_changed;
// the high score's bytes: a request held for a few clocks, the write in it
reg         sc_t = 0;
reg   [2:0] sc_n = 0;
wire  [7:0] score_q;
reg   [7:0] score_r = 0;
always @(posedge clk_sys) begin
	sc_t <= cfg3[24];
	if (sc_t != cfg3[24]) sc_n <= 3'd5; else if (sc_n != 0) sc_n <= sc_n - 1'd1;
	if (sc_n == 3'd1) score_r <= score_q;
end
assign core_status3 = {24'd0, score_r};

vectrex vectrex
(
	.clock        (clk_sys),
	.reset        (core_reset),
	.pause        (paused),
	.bios_factory (cfg[2]),
	.cold         (cfg[1] & ~run_s[3]),
	.cart_present (cfg4[16]),
	.cart_flash   (cfg4[17]),
	.cart_mask    (cfg4[15:0]),
	.eeprom_kind  (cfg4[20:18]),
	.score_kind   (cfg4[23:21]),
	.mem_addr     (mem_addr),
	.mem_inval    (mem_inval),
	.mem_q        (mem_qs),
	.aux_req      (aux_req),
	.aux_ack      (aux_ack),
	.aux_we       (aux_we),
	.aux_addr     (aux_addr),
	.aux_d        (aux_d),
	.aux_q        (aux_q),
	.backup_addr  (cfg3[23:12]),
	.backup_data  (cfg3[7:0]),
	.backup_wr    (cfg3[8] && sc_n == 3'd2),
	.backup_req   (sc_n != 0),
	.backup_q     (score_q),
	.cart_busy    (cart_busy),
	.cart_changed (cart_changed),
	.speaking     (),
	.speech_mode  (cfg[6]),
	.speech_level (cfg[5:4]),
	.speech_rom_we   (cfg5[20]),
	.speech_rom_addr (cfg5[19:8]),
	.speech_rom_data (cfg5[7:0]),
	.audio_out    (audio),
	.up_1         (joy0[4]), .dn_1 (joy0[5] | ms_btn[1]), .lf_1 (joy0[6]), .rt_1 (joy0[7] | ms_btn[0]),
	.pot_x_1      (px0), .pot_y_1 (py0),
	.up_2         (joy1[4]), .dn_2 (joy1[5]), .lf_2 (joy1[6]), .rt_2 (joy1[7]),
	.pot_x_2      (sx1), .pot_y_2 (sy1),
	.beam_x       (beam_x),
	.beam_y       (beam_y),
	.beam_on      (beam_on),
	.beam_z       (beam_z),
	.beam_ce      (beam_ce),
	.beam_zero_n  (beam_zero_n),
	.t2_reload    (t2_reload),
	.t2_period    (t2_period)
);

reg   [7:0] chg = 0;
always @(posedge clk_sys) if (cart_changed) chg <= chg + 1'd1;
wire  [7:0] frames;
assign core_status  = {16'd0, paused, 6'd0, cart_busy, chg};
assign core_status2 = {24'd0, frames};

// ------------------------------------------------------------------ the beam to pixels
wire        m720 = video_cfg[14] & ~misc[1];
wire  [1:0] res  = m720 ? 2'd2 : misc[1] ? 2'd0 : 2'd1;
reg   [4:0] min_z = 5'd19;
always @(posedge clk_sys) case (cfg[18:17])
	2'd0: min_z <= 5'd19; 2'd1: min_z <= 5'd23; 2'd2: min_z <= 5'd27; default: min_z <= 5'd0;
endcase
wire [10:0] bx, by;
wire [11:0] bz;
wire [13:0] bdose;
wire        bvalid, bmax, beof;
vectrex_beam_adapter beam
(
	.clk_source(clk_sys), .reset(core_reset),
	.beam_ce(beam_ce), .beam_x(beam_x), .beam_y(beam_y), .beam_z(beam_z), .beam_on(beam_on), .beam_zero_n(beam_zero_n),
	.t2_reload(t2_reload), .t2_period(t2_period),
	.geometry_mode(res), .orient(cfg[29:28]), .open_matte(1'b0), .zoom_normal(1'b0), .vertical_offset(1'b1),
	.beam_min_z(min_z), .dwell_reference(2'd3), .velocity_mode(2'd0),
	.matte_open(), .matte_left(), .matte_right(), .matte_top(), .matte_bottom(),
	.pixel_x(bx), .pixel_y(by), .pixel_z(bz), .pixel_dwell_dose(bdose),
	.pixel_valid(bvalid), .pixel_replace(bmax), .frame_done(beof)
);
// brightness, then to the screen's scale (about a square root: the beam's
// energy is light, a pixel's 0-31 is what a screen is given)
reg  [4:0] curve [0:63];
function automatic [4:0] root(input integer n);           // 31 x sqrt((n + 0.5) / 64)
	integer t;
	begin
		root = 0;
		for (t = 1; t < 32; t = t + 1)
			if ((2 * t - 1) * (2 * t - 1) * 32 <= 961 * (2 * n + 1)) root = t[4:0];
	end
endfunction
initial for (int ci = 0; ci < 64; ci = ci + 1) curve[ci] = root(ci);
reg [14:0] z1 = 0;
reg  [4:0] z2 = 0;
reg  [9:0] x1 = 0, y1 = 0, x2 = 0, y2 = 0;
reg  [1:0] s1 = 0, s2 = 0;
reg        v1 = 0, v2 = 0, e1 = 0, e2 = 0, r1 = 0, r2 = 0;
always @(posedge clk_sys) begin
	case (cfg[20:19])                                     // x 8
		2'd0: z1 <= {1'b0, bz, 2'b00} + {3'b000, bz};      // 5/8
		2'd1: z1 <= {bz, 3'b000};
		2'd2: z1 <= {bz, 3'b000} + {1'b0, bz, 2'b00} + {3'b000, bz};   // 13/8
		2'd3: z1 <= bz[11] ? 15'h7FFF : {bz[10:0], 4'b0000} + {2'b00, bz[10:0], 2'b00};     // 5/2
	endcase
	{x1, y1, v1, e1, r1} <= {bx[9:0], by[9:0], bvalid, beof, bmax};
	s1 <= bdose >= 14'd3600 ? 2'd3 : bdose >= 14'd1000 ? 2'd2 : bdose >= 14'd200 ? 2'd1 : 2'd0;
	z2 <= |z1[14:13] ? 5'd31 : curve[z1[12:7]];
	{x2, y2, v2, e2, r2} <= {x1, y1, v1, e1, r1};
	s2 <= (res == 2'd2 || s1 == 0) ? s1 : s1 - 1'd1;      // (smaller pictures, smaller dots)
end

// ------------------------------------------------------------------ the SRAM, the frames, the picture
wire        lb_we, ov_we, vs_t, cur_t;
wire [10:0] lb_wa;
wire [14:0] lb_wd;
wire [11:0] ov_wa;
wire [15:0] ov_wd;
wire  [9:0] cur_row;
vx_mem mem
(
	.clk(clk_mem), .clk_sys(clk_sys), .reset(reset),
	.sram_a(sram_a), .sram_dout(sram_dout), .sram_dout_en(sram_dout_en), .sram_din(sram_din),
	.sram_oe_n(sram_oe_n), .sram_we_n(sram_we_n), .sram_ub_n(sram_ub_n), .sram_lb_n(sram_lb_n),
	.cpu_addr(mem_addr), .cpu_inval(mem_inval), .cpu_q(mem_q),
	.aux_req(aux_req), .aux_ack(aux_ack), .aux_we(aux_we), .aux_addr(aux_addr), .aux_d(aux_d), .aux_q(aux_q),
	.dl_req_t(dl_req_t), .dl_ack_t(dl_ack_t), .dl_rd(dl_rd), .dl_addr(dl_addr), .dl_data(dl_data), .dl_q(dl_q),
	.px_valid(v2), .px_eof(e2), .px_x(x2), .px_y(y2), .px_z(z2), .px_size(s2), .px_max(r2),
	.res(res), .orient(cfg[29:28]), .trails(cfg[22:21]), .ovl_on(video_cfg[0]),
	.vs_t(vs_t), .cur_t(cur_t), .cur_row(cur_row),
	.lb_we(lb_we), .lb_wa(lb_wa), .lb_wd(lb_wd), .ov_we(ov_we), .ov_wa(ov_wa), .ov_wd(ov_wd),
	.dbg_frames(frames)
);

wire [15:0] pcm;
reg         pcm_ce = 0;
video_vx video
(
	.clk_sys(clk_sys), .clk_mem(clk_mem),
	.pcm_l(pcm), .pcm_r(pcm), .pcm_ce(pcm_ce),
	.orient(cfg[29:28]), .glow(cfg[24:23]), .colour(cfg[27:25]),
	.ovl_on(video_cfg[0]), .ovl_tint(video_cfg[2:1]), .ovl_light(video_cfg[4:3]),
	.dvi_mode(misc[2]), .mode720(m720), .rgb15k(misc[1]), .pos(core_cfg7[27:0]),
	.lb_we(lb_we), .lb_wa(lb_wa), .lb_wd(lb_wd), .ov_we(ov_we), .ov_wa(ov_wa), .ov_wd(ov_wd),
	.vs_t(vs_t), .cur_t(cur_t), .cur_row(cur_row),
	.io_osd(io_osd), .io_strobe(io_strobe), .io_din(io_din),
	.clk_vid(clk_vid), .clk_x5(clk_vid5), .rst(vid_rst),
	.vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs), .vga_vs(vga_vs),
	.tmds_p(tmds_p), .tmds_n(tmds_n)
);

// ------------------------------------------------------------------ sound
// (the Vectrex has one speaker: both sides are the same)
reg signed [15:0] snd = 0;
always @(posedge clk_sys) snd <= paused ? 16'sd0 : {audio, 6'd0};
reg lp_div = 0;
always @(posedge clk_sys) lp_div <= ~lp_div;
lowpass_vx lp (.clk(clk_sys), .ce(lp_div), .mode(cfg[14:13]), .x(snd), .y(pcm));
sigma_delta2 dac_l (.clk(clk_sys), .din(pcm), .dout(audio_l));
sigma_delta2 dac_r (.clk(clk_sys), .din(pcm), .dout(audio_r));
reg [8:0] snd_div = 0;                 // a sample for HDMI: 48 kHz
always @(posedge clk_sys) begin
	pcm_ce  <= snd_div == 9'd499;
	snd_div <= (snd_div == 9'd499) ? 9'd0 : snd_div + 1'd1;
end

endmodule
`default_nettype wire

// One-pole low-pass (NEXT7800's lowpass_a78, run on a clock enable): at
// 12 MHz b = 2 puts the pole at 15 kHz, b = 1 at 7.5 kHz.
(* use_dsp = "yes" *)
module lowpass_vx
(
	input                    clk,
	input                    ce,
	input             [1:0]  mode,     // 0 off, 1 light, 2 strong
	input      signed [15:0] x,
	output reg signed [15:0] y = 0
);
reg  signed [24:0] acc = 0;
wire signed [16:0] d = $signed({x[15], x}) - $signed(acc[24:8]);
always @(posedge clk) begin
	if (ce) acc <= acc + d * $signed({1'b0, mode[0], ~mode[0]});
	y   <= mode != 0 ? acc[23:8] : x;
end
endmodule

// Start, held back a little (NEXT7800's): through when held T without Z;
// a shorter press (no Z) goes through for T when let go
module start_gate #(parameter [22:0] T = 23'd2400000)   // 0.1 s at 24 MHz
(
	input      clk,
	input      start,
	input      z,
	output reg out = 0
);
reg [22:0] held = 0, pulse = 0;
reg        zs = 0, was = 0;
always @(posedge clk) begin
	was <= start;
	if (start) begin
		if (z) zs <= 1;
		if (held != T) held <= held + 1'd1;
	end
	else begin
		if (was && !zs && held != T) pulse <= T;
		held <= 0;
		zs   <= 0;
	end
	if (pulse != 0) pulse <= pulse - 1'd1;
	out <= (start && held == T && !zs && !z) || pulse != 0;
end
endmodule

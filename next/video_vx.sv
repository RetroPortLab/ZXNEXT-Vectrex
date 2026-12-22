// NEXTVectrex video: the vector frame (vx_mem.sv) to 1280x720p or 720x480p
// 60 Hz for HDMI and VGA, or 15 kHz RGB (240p, 60 Hz) for VGA, with the glow,
// the tube's colour, the overlay and the menu.
// (NEXTOric's video_oric.v: its timings, HDMI and VGA outputs.)
//
// The picture, upright (a 3:4 tube) or turned a quarter for a turned screen:
//   720p   540 x 720 in the middle; turned, 720 x 540 shown as 960 x 720
//          (4/3, joined smoothly between lines and pixels)
//   480p   405 x 480 (of 720 wide pixels); turned, all of the 720 x 480
//   240p   405 x 240; turned, 720 x 240.  HDMI is then a black 480p picture
//          with the sound (one picture at a time comes out of the SRAM).
//
// Glow: every pixel spreads over the two on each side of it (a soft line),
// and the light of each 16 x 16 square of the last frame, smoothed between
// squares, is a wide halo.  Light over full scale turns to white.
//
// Rows come from vx_mem's line buffers, eight rows of them: the row shown
// needs two above it and three below.
//
// GPL-3.0 (Tyke / Retro Port Lab)
`default_nettype none

module video_vx
(
	input  wire        clk_sys,
	input  wire        clk_mem,
	input  wire [15:0] pcm_l, pcm_r,
	input  wire        pcm_ce,

	// settings (any clock, quasi-static)
	input  wire  [1:0] orient,       // 0 upright, 1 turned left, 2 turned right
	input  wire  [1:0] glow,         // 0 off, 1 light, 2 medium, 3 strong
	input  wire  [2:0] colour,       // 0 P4, 1 deluxe blue, 2 white, 3 red, 4 purple, 5 cyan, 6 blue
	input  wire        ovl_on,
	input  wire  [1:0] ovl_tint,     // 0 light ... 3 full
	input  wire  [1:0] ovl_light,    // the printing's own brightness: 0 off ... 3
	input  wire        dvi_mode,
	input  wire        mode720,
	input  wire        rgb15k,
	// (0.3) the picture's position, -50..+50 each (two's complement, NEXT7800's):
	// [6:0] HDMI / 31 kHz VGA left-right, [13:7] up-down, [20:14] 15 kHz RGB
	// left-right, [27:21] up-down (+ right, + down)
	input  wire [27:0] pos,

	// the frame's rows, from vx_mem (clk_mem)
	input  wire        lb_we,
	input  wire [10:0] lb_wa,
	input  wire [14:0] lb_wd,
	input  wire        ov_we,
	input  wire [11:0] ov_wa,
	input  wire [15:0] ov_wd,
	output reg         vs_t = 0,     // (clk_vid) the next frame's rows are wanted
	output reg         cur_t = 0,
	output reg   [9:0] cur_row = 0,

	input  wire        io_osd,
	input  wire        io_strobe,
	input  wire [15:0] io_din,

	input  wire        clk_vid,
	input  wire        clk_x5,
	input  wire        rst,

	output reg   [7:0] vga_r, vga_g, vga_b,
	output reg         vga_hs, vga_vs,
	output wire  [3:0] tmds_p,
	output wire  [3:0] tmds_n
);

// ------------------------------------------------------------------ the rows' buffers
wire [7:0] rd_w;                       // the word read, in all eight rows
wire [14:0] lq [0:7];
wire        pe;                        // the pipeline moves (below)
genvar bi;
generate for (bi = 0; bi < 8; bi = bi + 1) begin : rows
	(* ram_style = "block" *) reg [14:0] m [0:255];
	reg [14:0] mq = 0;
	always @(posedge clk_mem) if (lb_we && lb_wa[10:8] == bi) m[lb_wa[7:0]] <= lb_wd;
	always @(posedge clk_vid) if (pe) mq <= m[rd_w];
	assign lq[bi] = mq;
end endgenerate
(* ram_style = "block" *) reg [15:0] om [0:4095];
reg [11:0] om_a = 0;
always @(posedge clk_mem) if (ov_we) om[ov_wa] <= ov_wd;

// ------------------------------------------------------------------ settings, timing (clk_vid)
reg        m720 = 0, m15 = 0;
reg  [1:0] m720_s = 0, m15_s = 0, ori_s = 0, ori = 0;
always @(posedge clk_vid) begin
	m720_s <= {m720_s[0], mode720}; m720 <= m720_s[1];
	m15_s  <= {m15_s[0], rgb15k & ~mode720}; m15 <= m15_s[1];
	ori_s  <= orient; ori <= ori_s;
end
wire rot = ori != 0;

// the HDMI (and 31 kHz VGA) timing
wire [10:0] H_ACT = m720 ? 11'd1280 : 11'd720;
wire [10:0] H_SS  = m720 ? 11'd1390 : 11'd736;
wire [10:0] H_SE  = m720 ? 11'd1430 : 11'd798;
wire [10:0] H_TOT = m720 ? 11'd1650 : 11'd858;
wire  [9:0] V_ACT = m720 ? 10'd720  : 10'd480;
wire  [9:0] V_SS  = m720 ? 10'd725  : 10'd489;
wire  [9:0] V_SE  = m720 ? 10'd730  : 10'd495;
wire  [9:0] V_TOT = m720 ? 10'd750  : 10'd525;
reg [10:0] h = 0;
reg  [9:0] v = 0;
always @(posedge clk_vid)
	if (h >= H_TOT - 1'd1) begin h <= 0; v <= (v >= V_TOT - 1'd1) ? 10'd0 : v + 1'd1; end
	else h <= h + 1'd1;
// the 15 kHz one: 858 pixels of two clocks, 262 lines (240p)
reg        pe15 = 0;
reg  [9:0] h15 = 0, v15 = 0;
always @(posedge clk_vid) begin
	pe15 <= ~pe15;
	if (pe15) begin
		if (h15 == 10'd857) begin h15 <= 0; v15 <= (v15 == 10'd261) ? 10'd0 : v15 + 1'd1; end
		else h15 <= h15 + 1'd1;
	end
end

// (0.3) HDMI's position: the picture runs on counters of its own, as long as
// the output's and so many pixels and lines behind (or ahead of) them: three
// a step at 720p, two at 480p.  Everything below follows these, the line
// buffers' fetching too; the menu stays where it is.  What comes round the
// frame's end is left out (pv_ok).
reg  [27:0] pos_s = 0, pos_r = 0;
reg signed [8:0]  dx = 0, dy = 0;
reg  [10:0] hx0 = 0;                    // the output's place just before the picture's first
reg   [9:0] vy0 = 0, vlo = 0, vhi = 0;
wire signed [8:0]  px = {{2{pos_r[6]}}, pos_r[6:0]}, py = {{2{pos_r[13]}}, pos_r[13:7]};
wire signed [11:0] ty_w = dx > 0 ? 12'(dy) : 12'(dy) - 12'sd1;
always @(posedge clk_vid) begin
	pos_s <= pos; pos_r <= pos_s;
	dx <= m720 ? px + (px <<< 1) : px <<< 1;
	dy <= m720 ? py + (py <<< 1) : py <<< 1;
	hx0 <= dx > 0 ? 11'(12'(dx) - 12'sd1) : 11'(12'(dx) + $signed({1'b0, H_TOT}) - 12'sd1);
	vy0 <= ty_w < 0 ? 10'(ty_w + $signed({2'b00, V_TOT})) : 10'(ty_w);
	vlo <= dy > 0 ? 10'(dy) : 10'd0;
	vhi <= dy < 0 ? 10'($signed({2'b00, V_ACT}) + 12'(dy)) : V_ACT;
end
reg [10:0] hp_h = 0;
reg  [9:0] hp_v = 0;
always @(posedge clk_vid)
	if (h == hx0 && v == vy0) begin hp_h <= 0; hp_v <= 0; end
	else if (hp_h >= H_TOT - 1'd1) begin hp_h <= 0; hp_v <= (hp_v >= V_TOT - 1'd1) ? 10'd0 : hp_v + 1'd1; end
	else hp_h <= hp_h + 1'd1;

// the picture's own timing: one or the other
assign      pe  = m15 ? pe15 : 1'b1;
wire [10:0] ph  = m15 ? {1'b0, h15} : hp_h;
wire  [9:0] pv  = m15 ? v15 : hp_v;
wire [10:0] PHT = m15 ? 11'd858 : H_TOT;
wire  [9:0] PVT = m15 ? 10'd262 : V_TOT;
wire  [9:0] PVA = m15 ? 10'd240 : V_ACT;
wire        scl = m720 & rot;          // 4/3
reg  [10:0] X0 = 370, XW = 540;        // the picture's place on the line
reg   [9:0] W = 540, HR = 720;         // the frame's size
reg  [10:0] KX = 512, KY = 512;        // overlay places a pixel / row, x 1024 (vx_mem's)
always @(posedge clk_vid) begin
	X0 <= m720 ? (rot ? 11'd160 : 11'd370) : rot ? 11'd0 : 11'd157;
	XW <= m720 ? (rot ? 11'd960 : 11'd540) : rot ? 11'd720 : 11'd405;
	W  <= rot ? 10'd720 : m720 ? 10'd540 : 10'd405;
	HR <= m720 ? (rot ? 10'd540 : 10'd720) : m15 ? 10'd240 : 10'd480;
	KX <= (rot | m720) ? 11'd512 : 11'd683;
	KY <= m720 ? 11'd512 : m15 ? (rot ? 11'd1152 : 11'd1536) : (rot ? 11'd576 : 11'd768);
end

// ------------------------------------------------------------------ the row shown
// row and vp: the picture's line is row + vp / 4
reg  [9:0] row = 0;
reg  [1:0] vp = 0;
reg        row_new = 0;                // the first line that shows this row (for the halo)
wire       eol = pe && ph == PHT - 1'd1;
always @(posedge clk_vid) if (eol) begin
	if (pv == PVT - 1'd1) begin row <= 0; vp <= 0; row_new <= 1; end
	else if (scl) begin                 // three quarters of a row a line
		vp <= vp - 1'd1;
		if (vp != 0) row <= row + 1'd1;
		row_new <= vp != 0;
	end
	else begin row <= row + 1'd1; row_new <= 1; end
	// to the fetcher: the row, and at the picture's end a new frame
	if (pv < PVA) begin
		cur_row <= scl ? (vp != 0 ? row + 1'd1 : row) : row + 1'd1;
		cur_t <= ~cur_t;
	end
	if (pv == PVA - 1'd1) vs_t <= ~vs_t;
end
wire vis_v = pv < PVA;

// ------------------------------------------------------------------ the pixels' pipeline
// An output pixel is a step along the row: whole, or 3/4 (then hp / 4 of the
// way to the next pixel).  The taps w0..w5 hold the pixel's columns -2..+3.
// Four columns are read before the first pixel.
localparam [10:0] LAT = 11'd14;        // from a step to its colour at the output's register
reg  [10:0] sx = 0;                    // steps since the line's start, from the first read
reg         run = 0;
wire [10:0] START = (X0 >= LAT + 11'd4) ? X0 - LAT - 11'd4 : X0 + PHT - LAT - 11'd4;
reg  [9:0]  col = 0;                   // the column being read
reg  [7:0]  wrd = 0;
reg  [1:0]  sub = 0;
reg  [1:0]  hp = 0;
reg         r_vis = 0, r_new = 0;      // the line these pixels are on
reg  [9:0]  r_row = 0;
reg  [1:0]  r_vp = 0;
// (a picture at the line's very start is read at the end of the line before)
wire        early = X0 < LAT + 11'd4;
wire  [9:0] nxt_v = (pv == PVT - 1'd1) ? 10'd0 : pv + 1'd1;
wire        nxt_vis = nxt_v < PVA;
wire        pre  = sx < 11'd4;
assign rd_w = wrd;
// 3/4 steps: places 0, 0.75, 1.5, 2.25, 3: the pixel moves on except from
// a place with hp = 0 (0 -> 0.75)
wire        step = run && (pre || !scl || hp != 0);
always @(posedge clk_vid) if (pe) begin
	if (ph == START) begin
		run <= early ? nxt_vis : vis_v;
		sx <= 0; col <= 0; wrd <= 0; sub <= 0; hp <= 0;
		r_vis <= early ? nxt_vis : vis_v;
		// (early: the coming line's row, worked out as above)
		if (!early) begin r_row <= row; r_vp <= vp; r_new <= row_new; end
		else if (nxt_v == 0) begin r_row <= 0; r_vp <= 0; r_new <= 1; end
		else begin r_row <= row + 1'd1; r_vp <= 0; r_new <= 1; end
	end
	else if (run) begin
		sx <= sx + 1'd1;
		if (sx == XW + 11'd3) run <= 0;
		if (!pre && scl) hp <= hp - 1'd1;
		if (step) begin
			col <= col + 1'd1;
			if (sub == 2'd2) begin sub <= 0; wrd <= wrd + 1'd1; end else sub <= sub + 1'd1;
		end
	end
end

// what goes along with a step, one register a stage (all of the pipeline
// moves on pe: every clock, or every second one at 15 kHz)
localparam NT = 13;
reg  [NT:1] t_step = 0, t_out = 0;
reg  [1:0]  t_hp [1:NT];
reg  [9:0]  t_xc [1:NT];               // the pixel's column (the taps' middle)
reg  [1:0]  t1_sub = 0;
reg         t1_ok = 0, t2_ok = 0;
reg  [9:0]  t1_col = 0, t2_col = 0;
initial for (int i_ = 1; i_ <= NT; i_ = i_ + 1) begin t_hp[i_] = 0; t_xc[i_] = 0; end
always @(posedge clk_vid) if (pe) begin
	t_step <= {t_step[NT-1:1], step};
	t_out  <= {t_out[NT-1:1], run & ~pre & r_vis};
	t_hp[1] <= hp; t_xc[1] <= col - 10'd4;
	for (int i_ = 2; i_ <= NT; i_ = i_ + 1) begin t_hp[i_] <= t_hp[i_-1]; t_xc[i_] <= t_xc[i_-1]; end
	t1_sub <= sub; t1_ok <= run && col < W; t1_col <= col;
	t2_ok  <= t1_ok; t2_col <= t1_col;
end

// ---- stage 2: the column's six rows, -2..+3
reg   [5:0] rk = 0;                    // these rows are in the frame
reg   [4:0] r2 [0:5];
initial for (int j = 0; j < 6; j = j + 1) r2[j] = 0;
always @(posedge clk_vid) begin
	rk[0] <= r_row >= 10'd2; rk[1] <= r_row >= 10'd1; rk[2] <= 1'b1;
	rk[3] <= r_row + 10'd1 < HR; rk[4] <= r_row + 10'd2 < HR; rk[5] <= r_row + 10'd3 < HR;
end
function automatic [4:0] third(input [14:0] w, input [1:0] s);
	third = s == 0 ? w[4:0] : s == 1 ? w[9:5] : w[14:10];
endfunction
wire [2:0] rs = r_row[2:0];
always @(posedge clk_vid) if (pe)
	for (int j = 0; j < 6; j = j + 1)
		r2[j] <= (t1_ok && rk[j]) ? third(lq[3'(rs + 3'(j) - 3'd2)], t1_sub) : 5'd0;

// ---- stages 3, 4: down the column: the glow's five rows (for a place
// between two rows, six), and the line itself
function automatic [4:0] g(input [1:0] p, input [2:0] k);   // of 60
	case ({p, k})
		{2'd0,3'd0}: g = 4;  {2'd0,3'd1}: g = 14; {2'd0,3'd2}: g = 24; {2'd0,3'd3}: g = 14; {2'd0,3'd4}: g = 4;  {2'd0,3'd5}: g = 0;
		{2'd1,3'd0}: g = 3;  {2'd1,3'd1}: g = 12; {2'd1,3'd2}: g = 21; {2'd1,3'd3}: g = 17; {2'd1,3'd4}: g = 6;  {2'd1,3'd5}: g = 1;
		{2'd2,3'd0}: g = 2;  {2'd2,3'd1}: g = 9;  {2'd2,3'd2}: g = 19; {2'd2,3'd3}: g = 19; {2'd2,3'd4}: g = 9;  {2'd2,3'd5}: g = 2;
		{2'd3,3'd0}: g = 1;  {2'd3,3'd1}: g = 6;  {2'd3,3'd2}: g = 17; {2'd3,3'd3}: g = 21; {2'd3,3'd4}: g = 12; {2'd3,3'd5}: g = 3;
		default: g = 0;
	endcase
endfunction
reg  [9:0] p3 [0:5];
reg  [6:0] ca3 = 0, cb3 = 0;
reg [10:0] bl4 = 0;
reg  [6:0] co4 = 0;
always @(posedge clk_vid) if (pe) begin
	for (int j = 0; j < 6; j = j + 1) p3[j] <= r2[j] * g(r_vp, 3'(j));
	ca3 <= r2[2] * (3'd4 - {1'b0, r_vp});
	cb3 <= r2[3] * r_vp;
	bl4 <= {1'b0, p3[0]} + p3[1] + p3[2] + p3[3] + p3[4] + p3[5];
	co4 <= ca3 + cb3;
end

// ---- stage 5-7: along the row
reg [10:0] wb [0:5];
reg  [6:0] wc [0:5];
initial for (int j = 0; j < 6; j = j + 1) begin wb[j] = 0; wc[j] = 0; p3[j] = 0; end
reg [15:0] q5 [0:5];
reg  [8:0] ca5 = 0, cb5 = 0, co6 = 0, co7 = 0;
reg [16:0] s6a = 0, s6b = 0, bl7 = 0;
always @(posedge clk_vid) if (pe) begin
	if (t_step[4]) begin
		for (int j = 0; j < 5; j = j + 1) begin wb[j] <= wb[j+1]; wc[j] <= wc[j+1]; end
		wb[5] <= bl4; wc[5] <= co4;
	end
	// (between lines: empty)
	if (!run && !t_step[1] && !t_step[2] && !t_step[3] && !t_step[4] && !t_out[4])
		for (int j = 0; j < 6; j = j + 1) begin wb[j] <= 0; wc[j] <= 0; end
	for (int j = 0; j < 6; j = j + 1) q5[j] <= wb[j] * g(t_hp[4], 3'(j));
	ca5 <= wc[2] * (3'd4 - {1'b0, t_hp[4]});
	cb5 <= wc[3] * t_hp[4];
	s6a <= {1'b0, q5[0]} + q5[1] + q5[2];
	s6b <= {1'b0, q5[3]} + q5[4] + q5[5];
	co6 <= ca5 + cb5;
	bl7 <= s6a + s6b;
	co7 <= co6;
end

// ------------------------------------------------------------------ the halo
// Each 16 x 16 square's light is added up while a frame is shown, and used,
// smoothed between the squares' middles, while the next one is.
reg         hb = 0;                    // the bank shown
always @(posedge clk_vid) if (eol && pv == PVT - 1'd1) hb <= ~hb;
// ---- adding up (stage 2's middle row, each row once)
(* ram_style = "distributed" *) reg [12:0] acc [0:63];
initial for (int j = 0; j < 64; j = j + 1) acc[j] = 0;
reg   [8:0] sq = 0;                    // this row's part of the square
reg         sq_end = 0, sq_wr = 0;
reg   [5:0] sq_x = 0;
reg   [8:0] sq_v = 0;
wire [12:0] ac_n = (r_row[3:0] == 0 ? 13'd0 : acc[sq_x]) + {4'd0, sq_v};
reg         hw = 0;
reg  [12:0] hwa = 0;
reg   [7:0] hwd = 0;
always @(posedge clk_vid) begin
	sq_wr <= 0;
	hw    <= 0;
	if (pe && t_step[2] && t2_ok && r_new && r_vis) begin
		sq <= (t2_col[3:0] == 4'd15) ? 9'd0 : (t2_col[3:0] == 0 ? 9'd0 : sq) + r2[2];
		if (&t2_col[3:0] || t2_col == W - 1'd1) begin
			sq_wr <= 1; sq_x <= t2_col[9:4];
			sq_v  <= (t2_col[3:0] == 0 ? 9'd0 : sq) + r2[2];
		end
	end
	if (sq_wr) begin
		acc[sq_x] <= ac_n;
		if (&r_row[3:0] || r_row == HR - 1'd1) begin
			hw <= 1; hwa <= {~hb, r_row[9:4], sq_x}; hwd <= |ac_n[12:11] ? 8'hFF : ac_n[10:3];
		end
	end
end
// ---- showing
(* ram_style = "block" *) reg [7:0] hm0 [0:8191];
(* ram_style = "block" *) reg [7:0] hm1 [0:8191];
initial for (int j = 0; j < 8192; j = j + 1) begin hm0[j] = 0; hm1[j] = 0; end
always @(posedge clk_vid) if (hw) begin hm0[hwa] <= hwd; hm1[hwa] <= hwd; end
wire  [9:0] hy  = r_row - 10'd8;
wire  [5:0] cy0 = hy[9:4], cy1 = hy[9:4] + 1'd1;
wire  [9:0] hx1 = t_xc[1] - 10'd8;
reg   [9:0] hx5 = 0;                   // (t_xc[5] - 8)
always @(posedge clk_vid) if (pe) hx5 <= t_xc[4] - 10'd8;
wire  [5:0] cx1 = hx1[9:4] + 1'd1;
reg  [12:0] ha0 = 0, ha1 = 0;
reg         hz0 = 0, hz1 = 0, hz0q = 0, hz1q = 0, hx_ok = 0;
reg   [7:0] hq0 = 0, hq1 = 0;
reg  [11:0] hp0 = 0, hp1 = 0, hv5 = 0, hv6 = 0, hvl = 0;
reg   [5:0] cx6 = 0;
wire        hnew  = hx5[9:4] != cx6;
wire [11:0] hvl_e = &hx5[9:4] ? 12'd0 : hnew ? hv6 : hvl;
reg  [15:0] hl6 = 0, hr6 = 0, h7 = 0;
always @(posedge clk_vid) if (pe) begin
	ha0 <= {hb, cy0, cx1}; ha1 <= {hb, cy1, cx1};                              // 2
	hz0 <= &cy0 || cx1 > (W - 10'd1) >> 4;
	hz1 <= cy1 > (HR - 10'd1) >> 4 || cx1 > (W - 10'd1) >> 4;
	hq0 <= hm0[ha0]; hq1 <= hm1[ha1]; hz0q <= hz0; hz1q <= hz1;                // 3
	hp0 <= hz0q ? 12'd0 : hq0 * (5'd16 - {1'b0, hy[3:0]});                     // 4
	hp1 <= hz1q ? 12'd0 : hq1 * hy[3:0];
	hv5 <= hp0 + hp1;                                                          // 5
	hv6 <= hv5; cx6 <= hx5[9:4]; hvl <= hvl_e;                                 // 6
	hl6 <= hvl_e * (5'd16 - {1'b0, hx5[3:0]});
	hr6 <= hv5 * hx5[3:0];
	h7  <= hl6 + hr6;                                                          // 7
end

// ------------------------------------------------------------------ light to colour
reg  [1:0] glow_s = 0, glow_r = 0, tint_s = 0, tint_r = 0, lit_s = 0, lit_r = 0;
reg  [2:0] col_s = 0, col_r = 0;
reg        ovl_s = 0, ovl_r = 0;
reg [23:0] tube_c = 24'hC8E4FF;
always @(posedge clk_vid) begin
	glow_s <= glow; glow_r <= glow_s; tint_s <= ovl_tint; tint_r <= tint_s; lit_s <= ovl_light; lit_r <= lit_s;
	col_s <= colour; col_r <= col_s; ovl_s <= ovl_on; ovl_r <= ovl_s;
	case (col_r)
		3'd0: tube_c <= 24'hC4E2FF;
		3'd1: tube_c <= 24'h90C0FF;
		3'd2: tube_c <= 24'hFFFFFF;
		3'd3: tube_c <= 24'hFF3020;
		3'd4: tube_c <= 24'hC050FF;
		3'd5: tube_c <= 24'h40FFF0;
		default: tube_c <= 24'h4068FF;
	endcase
end
reg  [7:0] a8 = 0, b10 = 0, o10 = 0;
reg  [8:0] b8 = 0, h8 = 0;
reg [10:0] l9 = 0;
reg [15:0] m11r = 0, m11g = 0, m11b = 0;
reg  [7:0] o11 = 0;
reg  [7:0] v12r = 0, v12g = 0, v12b = 0;
function automatic [7:0] cap(input [8:0] x); cap = x[8] ? 8'hFF : x[7:0]; endfunction
wire [14:0] c33 = co7 * 6'd33;
always @(posedge clk_vid) if (pe) begin
	a8 <= c33[14] ? 8'hFF : c33[13:6];                                         // the line
	case (glow_r)                                                             // round it, and the halo
		2'd0: begin b8 <= 0; h8 <= 0; end
		2'd1: begin b8 <= {2'b00, bl7[16:10]}; h8 <= {3'b000, h7[15:10]}; end
		2'd2: begin b8 <= {1'b0, bl7[16:9]};   h8 <= {2'b00, h7[15:9]}; end
		2'd3: begin b8 <= {1'b0, bl7[16:9]} + {2'b00, bl7[16:10]}; h8 <= {1'b0, h7[15:8]}; end
	endcase
	l9  <= {3'b000, a8} + b8 + h8;
	b10 <= |l9[10:8] ? 8'hFF : l9[7:0];
	o10 <= l9[10:8] == 0 ? 8'd0 : (l9 - 11'd255 > 11'd255) ? 8'hFF : 8'(l9 - 11'd255);
	m11r <= b10 * tube_c[23:16]; m11g <= b10 * tube_c[15:8]; m11b <= b10 * tube_c[7:0];
	o11 <= o10;
	v12r <= cap({1'b0, m11r[15:8]} + o11 + m11r[7]);
	v12g <= cap({1'b0, m11g[15:8]} + o11 + m11g[7]);
	v12b <= cap({1'b0, m11b[15:8]} + o11 + m11b[7]);
end

// ------------------------------------------------------------------ the overlay
// Each place has a colour and how much it covers (alpha).  The tube's light
// comes through it tinted; the printing itself shows a little.
reg [20:0] ox7 = 0, oy_m = 0;
always @(posedge clk_vid) oy_m <= r_row * KY;
reg [15:0] omqp = 0, omq1 = 0;
reg  [3:0] oa;                     // the cover, by the tint's strength
reg  [7:0] cr11 = 0, cg11 = 0, cb11 = 0, lr11 = 0, lg11 = 0, lb11 = 0;
reg        op11 = 0;
reg  [7:0] tr12 = 8'hFF, tg12 = 8'hFF, tb12 = 8'hFF, ar12 = 0, ag12 = 0, ab12 = 0;
wire [5:0] oa3 = {1'b0, omqp[15:12], 1'b0} + omqp[15:12];
always @* case (tint_r)
	2'd0: oa = omqp[15:12];
	2'd1: oa = omqp[15] ? 4'd15 : {omqp[14:12], 1'b0};
	2'd2: oa = oa3 > 6'd15 ? 4'd15 : oa3[3:0];
	default: oa = omqp[15:12] == 0 ? 4'd0 : 4'd15;
endcase
function automatic [7:0] through(input [7:0] c);    // 255 - cover x (1 - colour), c = cover x (15 - colour)
	through = 8'hFF - c - {3'b000, c[7:3]} - {7'd0, c == 8'd225};
endfunction
function automatic [7:0] printed(input [7:0] c, input [1:0] m);
	printed = m == 0 ? 8'd0 : m == 1 ? {3'b000, c[7:3]} : m == 2 ? {2'b00, c[7:2]} : {1'b0, c[7:1]};
endfunction
always @(posedge clk_vid) if (pe) begin
	ox7  <= t_xc[6] * KX;                                                      // 7
	om_a <= {oy_m[12:10], ox7[18:10]};                                         // 8
	omq1 <= om[om_a]; omqp <= ovl_r ? omq1 : 16'h0000;                         // 9, 10
	cr11 <= oa * (4'd15 - omqp[11:8]); cg11 <= oa * (4'd15 - omqp[7:4]); cb11 <= oa * (4'd15 - omqp[3:0]);   // 11
	lr11 <= omqp[15:12] * omqp[11:8]; lg11 <= omqp[15:12] * omqp[7:4]; lb11 <= omqp[15:12] * omqp[3:0];
	op11 <= omqp[15:12] >= 4'd14;                                              // solid printing: no light through
	tr12 <= op11 ? 8'd0 : through(cr11); tg12 <= op11 ? 8'd0 : through(cg11); tb12 <= op11 ? 8'd0 : through(cb11);   // 12
	ar12 <= printed(lr11, lit_r); ag12 <= printed(lg11, lit_r); ab12 <= printed(lb11, lit_r);
end
reg [15:0] m13r = 0, m13g = 0, m13b = 0;
reg  [7:0] a13r = 0, a13g = 0, a13b = 0;
reg [23:0] pix = 0;                    // 14: the picture
always @(posedge clk_vid) if (pe) begin
	m13r <= v12r * tr12; m13g <= v12g * tg12; m13b <= v12b * tb12;             // 13
	a13r <= ar12; a13g <= ag12; a13b <= ab12;
	pix  <= !t_out[13] ? 24'd0 : {cap({1'b0, m13r[15:8]} + m13r[14] + a13r), cap({1'b0, m13g[15:8]} + m13g[14] + a13g),
	                              cap({1'b0, m13b[15:8]} + m13b[14] + a13b)};
end

// ------------------------------------------------------------------ syncs
reg         de1 = 0, hs1 = 0, vs1 = 0;       // the HDMI timing
reg         pv_ok = 0;
reg         deq15 = 0, hsq15 = 0, vsq15 = 0;
always @(posedge clk_vid) begin
	pv_ok <= v >= vlo && v < vhi;
	de1 <= (h < H_ACT) && (v < V_ACT);
	hs1 <= (h >= H_SS) && (h < H_SE);
	// (CEA-861: the vsync edges coincide with an hsync's leading edge)
	if (h == H_SS) vs1 <= (v >= V_SS) && (v < V_SE);
	if (pe15) begin
		deq15 <= (h15 < 10'd720) && (v15 < 10'd240);
		hsq15 <= (h15 >= 10'd739) && (h15 < 10'd801);
		if (h15 == 10'd739) vsq15 <= (v15 >= 10'd244) && (v15 < 10'd247);
	end
end
// the menu's input: the picture, on the HDMI timing or the 15 kHz one
reg  [23:0] rgb_o = 0;
reg         de_o = 0, hs_o = 0, vs_o = 0, de2_ = 0, hs2_ = 0, vs2_ = 0;
always @(posedge clk_vid) begin
	rgb_o <= (m15 ? deq15 : de1 & pv_ok) ? pix : 24'd0;
	de_o  <= m15 ? deq15 : de1;
	hs_o  <= m15 ? hsq15 : hs1;
	vs_o  <= m15 ? vsq15 : vs1;
	de2_  <= de1; hs2_ <= hs1; vs2_ <= vs1;
end
wire        sel15 = m15;
wire [23:0] rgb1 = 24'd0;              // (15 kHz: HDMI's picture is black)

// ------------------------------------------------------------------ OSD
wire [23:0] rgb2;
wire        de2, hs2, vs2;
osd osd
(
	.clk_sys   (clk_sys),
	.io_osd    (io_osd),
	.io_strobe (io_strobe),
	.io_din    (io_din),
	.clk_video (clk_vid),
	.din       (rgb_o),
	.de_in     (de_o),
	.vs_in     (vs_o),
	.hs_in     (hs_o),
	.dout      (rgb2),
	.de_out    (de2),
	.vs_out    (vs2),
	.hs_out    (hs2),
	.osd_status()
);

// (0.3) 15 kHz RGB's position: the connector's syncs come earlier (picture
// right, down) or later (left, up), two pixels (four clocks, NEXT7800's) or
// one line a step; the picture and the menu, which counts by the syncs above,
// stay as they are.  The line is black in the sync and its back porch (a TV
// takes its black level there), and so is what comes round the frame's end.
reg   [9:0] hs0 = 10'd739, vs0 = 10'd244;
reg         vs0_w = 0, dn15 = 0;       // the sync is in the next frame's lines; moved down
wire signed [10:0] rx = {{4{pos_r[20]}}, pos_r[20:14]}, ry = {{4{pos_r[27]}}, pos_r[27:21]};
reg   [5:0] hsc = 0;
reg   [6:0] hbc = 0;
reg   [1:0] vsc = 0;
reg   [4:0] vbc = 0;
reg         hsx = 0, vsx = 0, hbx = 0, vbx = 0, vrx = 0;
reg   [5:1] hsx_d = 0, vsx_d = 0, blx_d = 0;       // as long as the picture takes from deq15 to rgb2
always @(posedge clk_vid) begin
	hs0   <= 10'(11'sd739 - (rx <<< 1));
	vs0   <= ry < -11'sd17 ? 10'(-11'sd18 - ry) : 10'(11'sd244 - ry);
	vs0_w <= ry < -11'sd17;
	dn15  <= ry > 0;
	if (pe15) begin
		if (h15 == hs0) begin
			hsx <= 1; hsc <= 6'd61; hbx <= 1; hbc <= 7'd118;
			if (v15 == vs0) begin vsx <= 1; vsc <= 2'd2; vbx <= 1; vbc <= 5'd16; end
			else begin
				if (vsc != 0) vsc <= vsc - 1'd1; else vsx <= 0;
				if (vbc != 0) vbc <= vbc - 1'd1; else vbx <= 0;
			end
		end
		else begin
			if (hsc != 0) hsc <= hsc - 1'd1; else hsx <= 0;
			if (hbc != 0) hbc <= hbc - 1'd1; else hbx <= 0;
		end
		vrx <= vs0_w ? v15 <= vs0 : dn15 & (v15 > vs0);
	end
	hsx_d <= {hsx_d[4:1], hsx}; vsx_d <= {vsx_d[4:1], vsx}; blx_d <= {blx_d[4:1], hbx | vbx | vrx};
end

// VGA: the 480p signal, syncs negative; or 15 kHz RGB with composite sync
// on HSYNC (inverted in the vsync, so its serrations keep the line timing)
// and VSYNC high, as the Next does in RGB mode.  In 720p mode the VGA
// connector is off (the Next's VGA DAC path is made for clocks around 27 MHz).
always @(posedge clk_vid) begin
	{vga_r, vga_g, vga_b} <= (de2 && !m720 && !(sel15 && blx_d[5])) ? rgb2 : 24'd0;
	vga_hs <= m720 ? 1'b1 : sel15 ? ~(hsx_d[5] ^ vsx_d[5]) : ~hs2;
	vga_vs <= (m720 | sel15) ? 1'b1 : ~vs2;
end

// ------------------------------------------------------------------ audio into clk_vid
reg        smp_t = 0;
reg [31:0] smp = 0;
always @(posedge clk_sys) if (pcm_ce) begin smp <= {pcm_l, pcm_r}; smp_t <= ~smp_t; end

reg  [2:0] smp_s = 0;
reg [31:0] smp_pix = 0;
always @(posedge clk_vid) begin
	smp_s <= {smp_s[1:0], smp_t};
	if (smp_s[2] ^ smp_s[1]) smp_pix <= smp;
end

// 48 kHz from 27.000 MHz: add 16, wrap at 9000; from 74.250 MHz (720p):
// wrap at 24750 (both exactly 48000 Hz)
reg [14:0] a48 = 0;
reg        audio_ce = 0;
wire [14:0] a48_wrap = m720 ? 15'd24750 : 15'd9000;
always @(posedge clk_vid) begin
	audio_ce <= 0;
	if (a48 >= a48_wrap - 15'd16) begin a48 <= a48 + 15'd16 - a48_wrap; audio_ce <= 1; end
	else a48 <= a48 + 15'd16;
end

// ------------------------------------------------------------------ TMDS
reg [3:0] rst_pix = 4'hF;
reg       m720_q = 0;
always @(posedge clk_vid or posedge rst)
	if (rst) begin rst_pix <= 4'hF; m720_q <= 0; end
	else begin
		m720_q <= m720;
		// a change of mode resets the transmitter and the serialisers too
		rst_pix <= (m720_q != m720) ? 4'hF : {rst_pix[2:0], 1'b0};
	end

reg [23:0] h_rgb = 0;
reg        h_de = 0, h_hs = 0, h_vs = 0;
always @(posedge clk_vid) begin
	// (15 kHz mode: HDMI keeps the 480p picture, without the menu)
	h_rgb <= sel15 ? (de2_ ? rgb1 : 24'd0) : de2 ? rgb2 : 24'd0;
	h_de  <= sel15 ? de2_ : de2;
	// (wire level: 480p syncs negative, 720p positive)
	h_hs  <= m720 ? hs2 : sel15 ? ~hs2_ : ~hs2;
	h_vs  <= m720 ? vs2 : sel15 ? ~vs2_ : ~vs2;
end

wire [9:0] tmds0, tmds1, tmds2;
// (VIDEO_RATE sizes the audio clock counter: the faster of the two)
hdmi_tx #(.VIDEO_RATE(74.25E6), .VIDEO_RATE_HZ(74250000), .AUDIO_RATE(48000), .VIC(2)) tx
(
	.clk     (clk_vid),
	.vic     (m720 ? 7'd4 : 7'd2),
	.reset   (rst_pix[3]),
	.rgb_in  (h_rgb),
	.de_in   (h_de),
	.hs_in   (h_hs),
	.vs_in   (h_vs),
	.audio_ce(audio_ce),
	.audio_l (smp_pix[31:16]),
	.audio_r (smp_pix[15:0]),
	.dvi_mode(dvi_mode),
	.tmds0   (tmds0),
	.tmds1   (tmds1),
	.tmds2   (tmds2)
);

// serialiser: NEXTMacPlus's (NEXTMegaCD's, SNESNext 0.29's), the Next
// core's own scheme: the 5x clock shifts two bits a clock into ODDRs.  A
// change between 480p and 720p takes the signal away (and the HDMI sound
// with it) for 2.3 s, so a monitor settled on one mode looks again (a KOORUI
// otherwise stays black); the word is taken into the shift register at a
// fixed place, three fast clocks after the pixel clock's edge.
reg  [1:0] mq_s = 0;
reg        mq_q = 0, mute = 0;
reg [26:0] mute_c = 0;
always @(posedge clk_sys) begin
	mq_s <= {mq_s[0], mode720};
	mq_q <= mq_s[1];
	if (mq_q != mq_s[1]) begin mute <= 1; mute_c <= 0; end
	else if (mute) begin mute_c <= mute_c + 1'd1; if (mute_c == 27'd55200000) mute <= 0; end   // 2.3 s at 24 MHz
end
reg ph_t = 0;
always @(posedge clk_vid) ph_t <= ~ph_t;
`ifndef SIM
(* ASYNC_REG = "TRUE" *) reg [1:0] mute_x = 0;
always @(posedge clk_x5) mute_x <= {mute_x[0], mute};
reg       ph_a = 0, ph_b = 0;
reg [2:0] mod5 = 0;
reg [9:0] sh_r = 0, sh_g = 0, sh_b = 0, sh_c = 0;
always @(posedge clk_x5) begin
	ph_a <= ph_t;
	ph_b <= ph_a;
	if (mod5[2]) begin
		mod5 <= 0;
		sh_r <= mute_x[1] ? 10'd0 : tmds2;
		sh_g <= mute_x[1] ? 10'd0 : tmds1;
		sh_b <= mute_x[1] ? 10'd0 : tmds0;
		sh_c <= mute_x[1] ? 10'd0 : 10'b0000011111;
	end
	else begin
		mod5 <= mod5 + 1'd1;
		sh_r <= {2'b00, sh_r[9:2]};
		sh_g <= {2'b00, sh_g[9:2]};
		sh_b <= {2'b00, sh_b[9:2]};
		sh_c <= {2'b00, sh_c[9:2]};
	end
	if (ph_a != ph_b) mod5 <= 3'd4;      // two clocks after the pixel clock's edge: the word is taken on the next
end

wire [1:0] bits [0:3];
assign bits[0] = sh_b[1:0];
assign bits[1] = sh_g[1:0];
assign bits[2] = sh_r[1:0];
assign bits[3] = sh_c[1:0];

genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : ser
	wire qq;
	ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("ASYNC")) oddr
		(.Q(qq), .C(clk_x5), .CE(1'b1), .D1(bits[i][0]), .D2(bits[i][1]), .R(1'b0), .S(1'b0));
	OBUFDS #(.IOSTANDARD("TMDS_33")) obuf (.I(qq), .O(tmds_p[i]), .OB(tmds_n[i]));
end endgenerate
`else
assign tmds_p = 4'd0;
assign tmds_n = 4'hF;
`endif

endmodule
`default_nettype wire

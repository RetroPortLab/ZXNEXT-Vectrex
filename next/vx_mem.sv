// NEXTVectrex: the SRAM and the vector frame buffer (all on clk_mem, 96 MHz,
// in phase with the 24 MHz clk_sys).
//
// A Vectrex has no pixels: the beam draws lines on a tube whose phosphor
// glows a while.  Here the beam's samples (MiSTer's beam adapter gives them
// as pixels, with the end of each of the game's redraws) are drawn into a
// frame in the SRAM, and the output reads finished frames, whatever the
// game's rate.
//
//   Three frames take turns: one being drawn, the latest finished one, one
//   being shown.  A fourth holds what is on the "tube".  When the output
//   starts on a new frame, each line is read, joined with the tube's fading
//   picture (the brighter of the two: the trails), put in the output's line
//   buffer, written back to the tube, and cleared for the next drawing.  With
//   no new frame the tube is shown again as it is, so a game's 50 or 25 Hz
//   does not flicker.
//
//   A pixel is 5 bits, three to a word; a line has 256 words' room, a frame
//   1024 lines.  Words 0x100000 + {frame[1:0], y[9:0], x / 3 [7:0]}.
//
//   The overlay is 270 x 360 at words 0x080000 + {row[8:0], column[8:0]},
//   ARGB 4-4-4-4, always upright; it is read turned when the picture is.
//
// The SRAM's timing is NEXTOric's: an access has its address for two steps
// (20.8 ns); a write's WE is low from the middle of the first to the middle
// of the second; OE goes low half a step after the address; the data is
// taken by the pins' registers at the end of the second step.
// Who goes first: the CPU's read, the flash / EEPROM, the control CPU, the
// output's lines, the drawing.
//
// GPL-3.0 (Tyke / Retro Port Lab)
`default_nettype none

module vx_mem
(
	input  wire        clk,            // clk_mem
	input  wire        clk_sys,
	input  wire        reset,

	output reg  [20:0] sram_a = 0,
	output reg  [15:0] sram_dout = 0,
	(* dont_touch = "true" *)
	output reg  [15:0] sram_dout_en = 0,
	input  wire [15:0] sram_din,
	output reg         sram_oe_n = 1,
	output reg         sram_we_n = 1,
	output reg         sram_ub_n = 0,
	output reg         sram_lb_n = 0,

	// the CPU's reads (byte addresses, the bottom 512 KB)
	input  wire [18:0] cpu_addr,
	input  wire        cpu_inval,
	output reg   [7:0] cpu_q = 0,
	// the flash and the EEPROM
	input  wire        aux_req,
	output reg         aux_ack = 0,
	input  wire        aux_we,
	input  wire [18:0] aux_addr,
	input  wire  [7:0] aux_d,
	output reg   [7:0] aux_q = 0,
	// the control CPU (words)
	input  wire        dl_req_t,
	output reg         dl_ack_t = 0,
	input  wire        dl_rd,
	input  wire [20:0] dl_addr,
	input  wire [15:0] dl_data,
	output reg  [15:0] dl_q = 0,

	// the beam's pixels (clk_sys)
	input  wire        px_valid,
	input  wire        px_eof,
	input  wire  [9:0] px_x, px_y,
	input  wire  [4:0] px_z,
	input  wire  [1:0] px_size,        // a dot's: 0 a pixel ... 3 the biggest
	input  wire        px_max,         // the brighter, not the sum

	// settings (quasi-static)
	input  wire  [1:0] res,            // 0 240 lines, 1 480, 2 720
	input  wire  [1:0] orient,         // 0 upright, 1 turned left, 2 turned right
	input  wire  [1:0] trails,
	input  wire        ovl_on,

	// the output's place (clk_vid): its frame starts, the row it is on
	input  wire        vs_t,
	input  wire        cur_t,
	input  wire  [9:0] cur_row,

	// its line buffers
	output reg         lb_we = 0,
	output reg  [10:0] lb_wa = 0,      // {row[2:0], word[7:0]}
	output reg  [14:0] lb_wd = 0,
	output reg         ov_we = 0,
	output reg  [11:0] ov_wa = 0,      // {overlay row[2:0], place[8:0]}
	output reg  [15:0] ov_wd = 0,

	output reg   [7:0] dbg_frames = 0  // the game's redraws, counted
);

// ------------------------------------------------------------------ geometry
reg  [1:0] res_s = 2, ori_s = 0, res_m = 2, ori_m = 0, trl_m = 0, trl = 0;
reg        ovl_m = 0, ovl = 0;
wire       rot = ori_s != 0;
reg  [9:0] W = 540, H = 720;
reg  [7:0] NW = 180;                   // words a line
reg [10:0] KY = 512;                   // overlay rows a row, x 1024
reg  [8:0] NO = 270;                   // overlay places a line
always @(posedge clk) begin
	res_m <= res; ori_m <= orient; trl_m <= trails; ovl_m <= ovl_on;
	res_s <= res_m; ori_s <= ori_m; trl <= trl_m; ovl <= ovl_m;
	W  <= rot ? 10'd720 : res_s == 2 ? 10'd540 : 10'd405;
	H  <= res_s == 2 ? (rot ? 10'd540 : 10'd720) : res_s == 1 ? 10'd480 : 10'd240;
	NW <= rot ? 8'd240 : res_s == 2 ? 8'd180 : 8'd135;
	KY <= res_s == 2 ? 11'd512 : res_s == 1 ? (rot ? 11'd576 : 11'd768) : (rot ? 11'd1152 : 11'd1536);
	NO <= rot ? 9'd360 : 9'd270;
end
// (a new raster, or the start: every frame is cleared first)
reg  [3:0] geo_d = 4'hF;
reg        clearing = 1;
reg [19:0] clr_a = 0;

// ------------------------------------------------------------------ the pins
reg        phase = 0;
always @(posedge clk) phase <= ~phase;

localparam [2:0] T_NONE = 0, T_CPU = 1, T_AUX = 2, T_HOST = 3, T_TUBE = 4, T_NEW = 5, T_OVL = 6, T_DRAW = 7;
reg [20:0] n_a = 0;
reg [15:0] n_d = 0;
reg        n_we = 0;
reg  [1:0] n_be = 3;
reg  [2:0] n_t = 0, t1 = 0, t2 = 0;
reg        run_we = 0;
(* IOB = "TRUE" *) reg [15:0] din_r = 0;
reg [15:0] rdata = 0;
reg  [2:0] rtag = 0;                   // rdata is this one's, for a clock
always @(posedge clk) begin
	din_r <= sram_din;
	rtag  <= T_NONE;
	if (phase) begin
		sram_a       <= n_a;
		sram_dout    <= n_d;
		sram_dout_en <= {16{n_we}};
		sram_ub_n    <= ~n_be[1];
		sram_lb_n    <= ~n_be[0];
		run_we       <= n_we;
		t1           <= n_we ? T_NONE : n_t;
		t2           <= t1;
	end
	else begin
		rdata <= din_r;
		rtag  <= t2;
	end
end
always @(negedge clk)
	if (!phase) begin sram_we_n <= ~run_we; sram_oe_n <= run_we; end
	else sram_we_n <= 1'b1;

// ------------------------------------------------------------------ requests
// the CPU's: read again whenever the address (or what is there) changes
reg [18:0] c_a = 0, c_last = 19'h7FFFF;
reg        c_need = 0, c_inv = 0, c_hi = 0;
wire       g_cpu, g_aux, g_host, g_scan, g_draw, g_clr;
reg        a_pend = 0, a_hi = 0, h_pend = 0;
reg        a_seen = 0, h_seen = 0;
always @(posedge clk) begin
	c_a <= cpu_addr;
	c_need <= !g_cpu && (c_a != c_last || c_inv != cpu_inval);
	if (g_cpu) begin c_last <= c_a; c_hi <= c_a[0]; c_inv <= cpu_inval; end
	if (rtag == T_CPU) cpu_q <= c_hi ? rdata[15:8] : rdata[7:0];

	if (aux_req != a_seen) begin a_seen <= aux_req; a_pend <= 1; end
	if (g_aux) begin
		a_pend <= 0; a_hi <= aux_addr[0];
		if (aux_we) aux_ack <= a_seen;
	end
	if (rtag == T_AUX) begin aux_q <= a_hi ? rdata[15:8] : rdata[7:0]; aux_ack <= a_seen; end

	if (dl_req_t != h_seen) begin h_seen <= dl_req_t; h_pend <= 1; end
	if (g_host) begin h_pend <= 0; if (!dl_rd) dl_ack_t <= h_seen; end
	if (rtag == T_HOST) begin dl_q <= rdata; dl_ack_t <= h_seen; end
end

reg        s_req = 0, d_req = 0;       // (registered: below)
wire       s_we, d_we;
wire [20:0] s_a;
wire [15:0] s_d;
wire  [2:0] s_t;
reg [20:0] d_a = 0;
reg [15:0] d_d = 0;
wire pick = !phase;
assign g_cpu  = pick & c_need;
assign g_aux  = pick & ~c_need & a_pend;
assign g_host = pick & ~c_need & ~a_pend & h_pend;
wire   front  = c_need | a_pend | h_pend;
assign g_scan = pick & ~front & s_req;
assign g_draw = pick & ~front & ~s_req & d_req;
assign g_clr  = pick & ~front & ~s_req & ~d_req & clearing;
always @(posedge clk) if (pick) begin
	n_be <= 2'b11;
	if (c_need)      begin n_a <= {3'b000, c_a[18:1]}; n_we <= 0; n_t <= T_CPU; end
	else if (a_pend) begin n_a <= {3'b000, aux_addr[18:1]}; n_we <= aux_we; n_t <= T_AUX; n_d <= {2{aux_d}}; n_be <= aux_we ? {aux_addr[0], ~aux_addr[0]} : 2'b11; end
	else if (h_pend) begin n_a <= dl_addr; n_we <= ~dl_rd; n_t <= T_HOST; n_d <= dl_data; end
	else if (s_req)  begin n_a <= s_a; n_we <= s_we; n_t <= s_t; n_d <= s_d; end
	else if (d_req)  begin n_a <= d_a; n_we <= d_we; n_t <= T_DRAW; n_d <= d_d; end
	else if (clearing) begin n_a <= {1'b1, clr_a}; n_we <= 1; n_t <= T_NONE; n_d <= 0; end
	else begin n_we <= 0; n_t <= T_NONE; end
end

// ------------------------------------------------------------------ whose turn: the frames
reg  [1:0] wb = 0, lb = 1, db = 2;     // drawn, latest, shown
reg        lv = 0;                     // the latest is waiting to be shown
reg  [2:0] free = 3'b110;              // clean and nobody's
reg        fresh = 0;                  // this output frame shows a new one
reg  [2:0] vs_s = 0, ct_s = 0;
wire       vs_e = vs_s[2] ^ vs_s[1];
reg  [9:0] cur = 0;
reg  [9:0] fy = 0;                     // the next row to fetch
reg        fdone = 1;                  // all of this frame's are
wire       row_end;                    // (a row is finished)
wire       d_eof;                      // the drawing has come to a redraw's end
wire [1:0] fr = free[0] ? 2'd0 : free[1] ? 2'd1 : 2'd2;
always @(posedge clk) begin
	vs_s <= {vs_s[1:0], vs_t};
	ct_s <= {ct_s[1:0], cur_t};
	if (ct_s[2] ^ ct_s[1]) cur <= cur_row;
	geo_d <= {res_s, ori_s};
	if (row_end) begin
		fy <= fy + 1'd1;
		if (fy == H - 1'd1) begin fdone <= 1; if (fresh) free[db] <= 1; end
	end
	// (no clean frame yet, or the last one not shown: go on in this one)
	if (d_eof) begin
		dbg_frames <= dbg_frames + 1'd1;
		if (!lv && free != 0) begin lb <= wb; lv <= 1; wb <= fr; free[fr] <= 0; end
	end
	if (vs_e) begin
		cur <= 0; fy <= 0; fdone <= 0;
		fresh <= lv;
		if (lv) begin db <= lb; lv <= 0; end
		// (a new frame not read to its end, so not all cleared: start again)
		if (fresh && !fdone) begin clearing <= 1; clr_a <= 0; end
	end
	if (g_clr) begin
		clr_a <= clr_a + 1'd1;
		if (&clr_a) clearing <= 0;
	end
	if (reset || geo_d != {res_s, ori_s}) begin clearing <= 1; clr_a <= 0; end
	if (clearing) begin
		wb <= 0; lb <= 1; db <= 2; lv <= 0; free <= 3'b110; fresh <= 0; fdone <= 1; fy <= 0;
	end
end

// ------------------------------------------------------------------ the output's lines
localparam [2:0] S_IDLE = 0, S_OVL = 1, S_TUBE = 2, S_NEW = 3, S_BACK = 4, S_CLR = 5, S_SET = 6, S_NEXT = 7;
reg  [2:0] st = S_IDLE, st_n = S_IDLE;
reg  [8:0] ax = 0, gx = 0, n = 0;      // asked for, got, how many
reg  [1:0] set = 0;
reg  [8:0] oy_last = 9'h1FF;
reg        oy_first = 1;
reg [20:0] oy_m = 0;
wire [8:0] oy = oy_m[18:10];
always @(posedge clk) oy_m <= fy * KY;
// the tube's line, between its reading and its writing back
(* ram_style = "block" *) reg [14:0] tube [0:255];
reg [14:0] tq = 0, tf = 0;
reg  [7:0] t_wa = 0;
reg        t_we = 0;
reg [14:0] t_wd = 0;
function automatic [4:0] fade(input [4:0] v, input [1:0] m);
	case (m)
		2'd0: fade = 5'd0;
		2'd1: fade = {1'b0, v[4:1]};                                          // 1/2 a redraw
		2'd2: fade = v - {2'b00, v[4:2]} - {4'd0, v != 0};                    // about 3/4
		default: fade = v - {3'b000, v[4:3]} - {4'd0, v != 0};                // about 7/8
	endcase
endfunction
function automatic [4:0] brighter(input [4:0] a, input [4:0] b);
	brighter = a > b ? a : b;
endfunction
wire [7:0] t_ra = st == S_NEW ? gx[7:0] : ax[7:0];
reg        rv2 = 0;
reg [14:0] rd2 = 0;
always @(posedge clk) begin
	if (t_we) tube[t_wa] <= t_wd;
	tq <= tube[t_ra];
	tf <= {fade(tq[14:10], trl), fade(tq[9:5], trl), fade(tq[4:0], trl)};
end

// (an overlay place's address: the row across the screen is a row, or a
// column, of the upright picture)
reg  [8:0] o_r = 0, o_c = 0;
always @(posedge clk) begin
	o_r <= ori_s == 0 ? oy : ori_s == 1 ? ax : 9'd359 - ax;
	o_c <= ori_s == 0 ? ax : ori_s == 1 ? 9'd269 - oy : oy;
end
assign s_we = st == S_BACK || st == S_CLR;
assign s_t  = st == S_OVL ? T_OVL : st == S_TUBE ? T_TUBE : T_NEW;
assign s_a  = st == S_OVL ? {3'b010, o_r, o_c} :
              {1'b1, (st == S_TUBE || st == S_BACK) ? 2'd3 : db, fy, ax[7:0]};
assign s_d  = st == S_BACK ? {1'b0, tq} : 16'd0;
wire   last = ax == n - 1'd1;
assign row_end = st == S_NEXT;
reg    s_act = 0;                      // asking in this state
always @(posedge clk) begin
	lb_we <= 0; ov_we <= 0; t_we <= 0;
	// (asked at the clocks between picks, so what a grant steps has settled:
	// the overlay's address takes a clock more than the rest)
	s_req <= s_act && !g_scan;
	if (g_scan) begin
		ax <= ax + 1'd1;
		if (last) begin
			s_act <= 0; s_req <= 0;
			if (s_we) begin                 // written: no answers to wait for
				if (st == S_BACK) begin st <= S_SET; st_n <= S_CLR; set <= 2'd2; end
				else st <= S_NEXT;
			end
		end
	end
	case (st)
		S_IDLE: if (set != 0) set <= set - 1'd1;   // (oy follows fy)
			else if (!clearing && !fdone && !vs_e && (fy <= cur + 10'd4)) begin
			if (ovl && (oy_first || oy != oy_last)) begin
				st <= S_SET; st_n <= S_OVL; set <= 2'd3; oy_last <= oy; oy_first <= 0;
			end
			else begin st <= S_SET; st_n <= (fresh && trl == 0) ? S_NEW : S_TUBE; set <= 2'd2; end
		end
		S_SET: begin                        // the counters to 0, and the memories' outputs settled
			ax <= 0; gx <= 0;
			n  <= st_n == S_OVL ? NO : {1'b0, NW};
			set <= set - 1'd1;
			if (set == 0) begin st <= st_n; s_act <= 1; end
		end
		S_OVL: if (rtag == T_OVL) begin
			ov_we <= 1; ov_wa <= {oy_last[2:0], gx}; ov_wd <= rdata;
			gx <= gx + 1'd1;
			if (gx == n - 1'd1) begin st <= S_SET; st_n <= (fresh && trl == 0) ? S_NEW : S_TUBE; set <= 2'd2; end
		end
		S_TUBE: if (rtag == T_TUBE) begin
			t_we <= 1; t_wa <= gx[7:0]; t_wd <= rdata[14:0];
			if (!fresh) begin lb_we <= 1; lb_wa <= {fy[2:0], gx[7:0]}; lb_wd <= rdata[14:0]; end
			gx <= gx + 1'd1;
			if (gx == n - 1'd1) begin
				if (fresh) begin st <= S_SET; st_n <= S_NEW; set <= 2'd3; end
				else st <= S_NEXT;
			end
		end
		S_NEW: ;                            // (below)
		S_NEXT: begin st <= S_IDLE; set <= 2'd3; end
		default: ;
	endcase
	// a new line's word: a clock later, when the tube's word for it is there
	rv2 <= rtag == T_NEW && st == S_NEW;
	rd2 <= rdata[14:0];
	if (rtag == T_NEW && st == S_NEW) gx <= gx + 1'd1;
	if (rv2) begin : joined
		reg [14:0] j;
		j = trl == 0 ? rd2 : {brighter(rd2[14:10], tf[14:10]), brighter(rd2[9:5], tf[9:5]), brighter(rd2[4:0], tf[4:0])};
		t_we <= 1;  t_wa <= gx[7:0] - 1'd1; t_wd <= j;
		lb_we <= 1; lb_wa <= {fy[2:0], gx[7:0] - 8'd1}; lb_wd <= j;
		if (gx == n) begin st <= S_SET; st_n <= S_BACK; set <= 2'd3; end
	end
	if (vs_e || clearing) begin
		st <= S_IDLE; set <= 2'd3; s_act <= 0; s_req <= 0; oy_first <= 1; rv2 <= 0;
	end
end

// ------------------------------------------------------------------ the drawing
// a little queue from clk_sys (the two clocks are in phase)
(* ram_style = "block" *) reg [28:0] q [0:511];
reg  [8:0] q_w = 0, q_r = 0;
always @(posedge clk_sys)
	if (px_valid | px_eof) begin
		q[q_w] <= {px_eof, px_max, px_size, px_z, px_y, px_x};
		q_w <= q_w + 1'd1;
	end
reg [28:0] qd = 0;
always @(posedge clk) qd <= q[q_r];

localparam [2:0] D_IDLE = 0, D_POP = 1, D_PIX = 2, D_ADDR = 3, D_READ = 4, D_WAIT = 5, D_JOIN = 6, D_WRITE = 7;
reg  [2:0] ds = D_IDLE;
reg  [4:0] k = 0;                      // the place in a dot
reg  [9:0] x0 = 0, y0 = 0, x = 0, y = 0;
reg  [4:0] z0 = 0, z = 0;
reg  [1:0] sz = 0;
reg        mx = 0, dw = 0;
reg [20:0] x3 = 0;
reg  [1:0] sub = 0;
assign d_we  = dw;
assign d_eof = ds == D_POP && qd[28];
// a dot's places: itself, the four beside it, the corners, and round those
function automatic [5:0] place(input [4:0] i);   // {dx, dy}, -2..2
	case (i)
		5'd0: place = {3'd0, 3'd0};
		5'd1: place = {3'd1, 3'd0};   5'd2: place = {3'd7, 3'd0};   5'd3: place = {3'd0, 3'd1};   5'd4: place = {3'd0, 3'd7};
		5'd5: place = {3'd1, 3'd1};   5'd6: place = {3'd7, 3'd1};   5'd7: place = {3'd1, 3'd7};   5'd8: place = {3'd7, 3'd7};
		5'd9: place = {3'd2, 3'd0};   5'd10: place = {3'd6, 3'd0};  5'd11: place = {3'd0, 3'd2};  5'd12: place = {3'd0, 3'd6};
		5'd13: place = {3'd2, 3'd1};  5'd14: place = {3'd6, 3'd1};  5'd15: place = {3'd2, 3'd7};  5'd16: place = {3'd6, 3'd7};
		5'd17: place = {3'd1, 3'd2};  5'd18: place = {3'd7, 3'd2};  5'd19: place = {3'd1, 3'd6};
		default: place = {3'd7, 3'd6};
	endcase
endfunction
wire [5:0] pl = place(k);
wire [4:0] k_last = sz == 0 ? 5'd0 : sz == 1 ? 5'd4 : sz == 2 ? 5'd8 : 5'd20;
// (the outermost ones at half brightness)
wire       half = (sz == 1 && k != 0) || (sz == 2 && k > 5'd4) || (sz == 3 && k > 5'd8);
reg  [4:0] old = 0;
wire [5:0] sum = {1'b0, old} + {1'b0, z};
wire [4:0] val = mx ? brighter(old, z) : sum[5] ? 5'd31 : sum[4:0];
reg [15:0] word = 0;
always @(posedge clk) begin
	d_req <= (ds == D_READ || ds == D_WRITE) && !g_draw && !clearing;
	case (ds)
		D_IDLE: if (q_r != q_w) ds <= D_POP;  // (qd has had a clock to read)
		D_POP: begin
			q_r <= q_r + 1'd1;
			{mx, sz, z0, y0, x0} <= qd[27:0];
			k <= 0;
			ds <= (qd[28] || clearing) ? D_IDLE : D_PIX;
		end
		D_PIX: begin
			x <= x0 + {{7{pl[5]}}, pl[5:3]};
			y <= y0 + {{7{pl[2]}}, pl[2:0]};
			z <= half ? {1'b0, z0[4:1]} : z0;
			ds <= D_ADDR;
			x3 <= 0;
		end
		D_ADDR: begin                       // x / 3 = x * 683 / 2048, for x up to 1023
			x3 <= x * 11'd683;
			if (x3 != 0 || x == 0) begin
				d_a <= {1'b1, wb, y, x3[18:11]};
				sub <= x[1:0] - {x3[11], 1'b0} - x3[12:11];   // x - 3 (x / 3), 2 bits of it
				dw  <= 0;
				ds  <= (x < W && y < H) ? D_READ : D_WAIT;
				if (!(x < W && y < H)) begin
					if (k == k_last) ds <= D_IDLE; else begin k <= k + 1'd1; ds <= D_PIX; end
				end
			end
		end
		D_READ: if (g_draw) ds <= D_WAIT;
		D_WAIT: if (rtag == T_DRAW) begin
			word <= rdata;
			old  <= sub == 0 ? rdata[4:0] : sub == 1 ? rdata[9:5] : rdata[14:10];
			ds   <= D_JOIN;
		end
		D_JOIN: begin
			d_d <= {1'b0, sub == 2 ? val : word[14:10], sub == 1 ? val : word[9:5], sub == 0 ? val : word[4:0]};
			dw  <= 1;
			ds  <= D_WRITE;
		end
		D_WRITE: if (g_draw) begin
			if (k == k_last) ds <= D_IDLE; else begin k <= k + 1'd1; ds <= D_PIX; end
		end
	endcase
	if (clearing && ds != D_POP) ds <= D_IDLE;
end
endmodule
`default_nettype wire

// NEXTVectrex: the cartridge port, with the cartridge and the BIOS in the
// Next's SRAM.  (MiSTer's vectrex_cartridge.vhd, Copyright (C) 2026
// Videodr0me, made over for an outside memory.)
//
// Standard cartridges are at 0000-7FFF; PB6 picks the half of a 64K one.
// The 256K flash cartridges (SST39SF020A: Vectorblade, Telengard) have four
// banks, of which the CPU sees 48K (0000-BFFF), picked by IRQ and PB6.
//
// The memory, in bytes (the core puts it at the bottom of the SRAM):
//   00000-2FFFF  the cartridge (a flash one: its banks' 48K one after another)
//   30000-300FF  a cartridge's serial EEPROM
//   40000-41FFF  the BIOS, revision 3    42000-43FFF  revision 1
//
// mem_addr follows the CPU's address; the byte comes back in mem_q within a
// few clocks (the CPU's cycle is 16).  mem_inval turns over when the byte
// there may have changed.  aux_* is for the flash's programming and the
// EEPROM: a request each time aux_req turns over, done when aux_ack equals it.
//
// SPDX-License-Identifier: GPL-2.0-or-later
`default_nettype none

module vx_cart
(
	input  wire        clk, reset,
	input  wire        present, flash,
	input  wire [15:0] mask,
	input  wire  [2:0] eeprom_kind,
	input  wire        eeprom_load,
	input  wire        bios_factory,

	input  wire        cpu_strobe,
	input  wire [15:0] cpu_addr,
	input  wire  [7:0] cpu_do,
	input  wire        cpu_rw,
	output wire        cart_sel,
	output wire  [7:0] cart_do,
	output wire  [7:0] rom_do,

	input  wire        pb6_out, pb6_oe,
	output wire        pb6_in,
	input  wire        irq_n,

	output reg  [18:0] mem_addr = 0,
	output reg         mem_inval = 0,
	input  wire  [7:0] mem_q,

	output reg         aux_req = 0,
	input  wire        aux_ack,
	output reg         aux_we = 0,
	output reg  [18:0] aux_addr = 0,
	output reg   [7:0] aux_d = 0,
	input  wire  [7:0] aux_q,

	output wire        busy,
	output reg         changed = 0
);

localparam [15:0] UNLOCK_A = 16'h5555, UNLOCK_B = 16'h2AAA;

// ---- the EEPROM
wire  [2:0] ee_kind = (present && !flash) ? eeprom_kind : 3'd0;
wire        ee_line, ee_busy, ee_changed, ee_req, ee_wr;
wire  [7:0] ee_addr, ee_data;
reg         ee_ready = 0;
wire        pb6_level;
vectrex_eeprom eeprom
(
	.clk(clk), .download(eeprom_load), .reset(reset), .kind(ee_kind),
	.pb6(pb6_level), .host_low(pb6_oe & ~pb6_out), .irq_n(irq_n),
	.line_out(ee_line), .busy(ee_busy), .changed(ee_changed),
	.protect(), .protect_restore(1'b0), .protect_data(2'b00),
	.mem_req(ee_req), .mem_wr(ee_wr), .mem_addr(ee_addr), .mem_data(ee_data),
	.mem_q(aux_q), .mem_ready(ee_ready)
);

// ---- the address
assign pb6_level = pb6_oe ? (pb6_out & ee_line) :
                   ee_kind != 0 ? ee_line : flash ? 1'b1 : mask[15];
assign pb6_in = pb6_level;
wire [1:0]  bank = {irq_n, pb6_level};
function automatic [17:0] mapped(input [1:0] b, input [15:0] a);
	// (a bank is 48K: b x 0xC000 + a)
	mapped = {b, 16'd0} - {2'b00, b, 14'd0} + {2'b00, a};
endfunction
assign cart_sel = present && (flash ? cpu_addr[15:14] != 2'b11 : !cpu_addr[15]);
wire [17:0] cart_a = flash ? mapped(bank, cpu_addr) : {2'b00, {pb6_level, cpu_addr[14:0]} & mask};
always @(posedge clk)
	mem_addr <= cpu_addr[15:13] == 3'b111 ? {5'b10000, bios_factory, cpu_addr[12:0]} : {1'b0, cart_a};
assign rom_do = mem_q;

// ---- the flash chip
localparam F_READ = 0, F_U1 = 1, F_U2 = 2, F_PROG = 3, F_E1 = 4, F_E2 = 5, F_E3 = 6, F_ID = 7;
reg  [2:0] fst = F_READ;
reg        erasing = 0, prog = 0, prog_wr = 0, tog = 0;
reg [17:0] f_addr = 0;
reg  [7:0] f_data = 0;
assign cart_do = (flash && fst == F_ID) ? (cpu_addr[0] ? 8'hB6 : 8'hBF) :
                 erasing ? {1'b0, tog, mem_q[5:0]} : mem_q;
wire       cpu_rd = cpu_strobe & cpu_rw & cart_sel;
wire       cpu_wr = cpu_strobe & ~cpu_rw & cart_sel;
assign busy = erasing | prog | ee_busy;

// ---- requests: one at a time
reg        aux_on = 0, aux_ee = 0, ee_pend = 0, ee_we_q = 0;
reg  [7:0] ee_a_q = 0, ee_d_q = 0;
wire       aux_done = aux_on && aux_ack == aux_req;

always @(posedge clk) begin
	ee_ready <= 0;
	changed  <= ee_changed;
	if (ee_req) begin ee_pend <= 1; ee_we_q <= ee_wr; ee_a_q <= ee_addr; ee_d_q <= ee_data; end

	if (aux_done) begin
		aux_on <= 0;
		if (aux_ee) ee_ready <= 1;
		else if (erasing) begin
			f_addr[11:0] <= f_addr[11:0] + 1'd1;
			if (&f_addr[11:0]) begin erasing <= 0; changed <= 1; mem_inval <= ~mem_inval; end
		end
		else if (prog) begin
			if (!prog_wr) begin prog_wr <= 1; f_data <= f_data & aux_q; end
			else begin prog <= 0; prog_wr <= 0; changed <= 1; mem_inval <= ~mem_inval; end
		end
	end
	else if (!aux_on) begin
		if (ee_pend) begin
			ee_pend <= 0; aux_on <= 1; aux_ee <= 1; aux_req <= ~aux_req;
			aux_we <= ee_we_q; aux_addr <= {11'h300, ee_a_q}; aux_d <= ee_d_q;
		end
		else if (erasing | prog) begin
			aux_on <= 1; aux_ee <= 0; aux_req <= ~aux_req;
			aux_we <= erasing | prog_wr; aux_addr <= {1'b0, f_addr}; aux_d <= erasing ? 8'hFF : f_data;
		end
	end

	if (erasing && cpu_rd) tog <= ~tog;

	if (!present || !flash) fst <= F_READ;
	else if (cpu_wr && !erasing && !prog) begin
		if (cpu_do == 8'hF0 && fst != F_PROG) fst <= F_READ;
		else case (fst)
			F_READ: if (cpu_addr == UNLOCK_A && cpu_do == 8'hAA) fst <= F_U1;
			F_U1:   fst <= (cpu_addr == UNLOCK_B && cpu_do == 8'h55) ? F_U2 : F_READ;
			F_U2:   fst <= cpu_addr != UNLOCK_A ? F_READ : cpu_do == 8'h90 ? F_ID :
			               cpu_do == 8'hA0 ? F_PROG : cpu_do == 8'h80 ? F_E1 : F_READ;
			F_PROG: begin prog <= 1; prog_wr <= 0; f_addr <= cart_a; f_data <= cpu_do; fst <= F_READ; end
			F_E1:   fst <= (cpu_addr == UNLOCK_A && cpu_do == 8'hAA) ? F_E2 : F_READ;
			F_E2:   fst <= (cpu_addr == UNLOCK_B && cpu_do == 8'h55) ? F_E3 : F_READ;
			F_E3:   begin
				if (cpu_do == 8'h30) begin erasing <= 1; f_addr <= {cart_a[17:12], 12'd0}; tog <= 0; end
				fst <= F_READ;
			end
			default: ;
		endcase
	end
end
endmodule
`default_nettype wire

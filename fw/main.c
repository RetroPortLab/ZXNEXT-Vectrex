// NEXTVectrex control firmware: loads the BIOS, cartridges and screen
// overlays from the SD card into the SRAM, keeps the games' saves, and runs
// the OSD menu.  (NEXTGX4000's firmware, made over for the Vectrex: its menu,
// settings file and file list are the same.)
//
// GPL-3.0 (Tyke / Retro Port Lab)
#include "lib.h"
#include "hw.h"
#include "osd.h"
#include "icons.h"
#include "input.h"
#include "fatfs/ff.h"
#include "games.h"
#include "overlay.h"

#include "version.h"     // CORE_VERSION, made from ../VERSION by the Makefile or tools/build_fw.ps1 (0.8)
#define VERSION "NEXTVectrex " CORE_VERSION

// Drives: 0: and 1: are the first FAT32 or exFAT partition of SD0 (the card the
// Next boots from) and SD1; 2: and 3: are SD0's partitions 2 and 3.
PARTITION VolToPart[FF_VOLUMES] = { {0,0}, {1,0}, {0,2}, {0,3} };
static FATFS fs[FF_VOLUMES];
static int sd_mounted;
static int card_ok[FF_VOLUMES];
static int home_card;            // the card with /vectrex: the default drive

// ------------------------------------------------------------ settings
static char game[PATH_LEN];      // the cartridge (its path; empty: none, Mine Storm)
static char ovl_path[PATH_LEN];  // the overlay in the SRAM (empty: none)
static uint8_t bios1;            // the BIOS: 0 revision 3, 1 revision 1
static uint8_t fastboot = 1;     // past the start-up screen
static uint8_t voice_ok;         // the speech ROM is in (/vectrex/sp0256.bin)
static uint8_t voice, voice_lvl; // VecVoice on port 2; its level
static uint8_t autosave = 1;
static uint8_t pause_menu = 1;   // the game stands still while the menu is open
static uint8_t mdpad = 1;        // Mega Drive pads
static uint8_t joyswap = 1;      // player 1 on the right-hand port
static uint8_t ease;             // the stick eases out and back
static uint8_t mouse = 1;        // the mouse is player 1's stick
static uint8_t bright = 1, trails = 1, glow = 2, colour, turn, dark;   // the tube (next/vectrexnext_core.sv)
static uint8_t ovl_on = 1, ovl_tint = 2, ovl_light = 2;
// the keyboard's controls (input.h's KM_ order): player 1 up, down, left,
// right, buttons 1-4; player 2's; reset, pause
static const uint16_t keys_default[KM_COUNT] = { 0x175, 0x172, 0x16B, 0x174, 0x01C, 0x01B, 0x023, 0x02B,
	0x043, 0x042, 0x03B, 0x04B, 0x02E, 0x036, 0x03D, 0x03E,  0x006, 0x004 };
static uint16_t keys[KM_COUNT];
// the pad buttons' jobs, in the order B C Z Y X A Start Mode
enum { J_NONE, J_B1, J_B2, J_B3, J_B4, J_HALF, J_PAUSE, J_RESET, JOBS };
// B fires (button 4 in most games), A is 3, C 2, X 1; Y the half push
static const uint8_t job_default[8] = { J_B4, J_B2, J_NONE, J_HALF, J_B1, J_B3, J_NONE, J_NONE };
static uint8_t job[8] = { J_B4, J_B2, J_NONE, J_HALF, J_B1, J_B3, J_NONE, J_NONE };
static uint8_t hdmi720 = 1;      // a new install starts at 720p
// the picture's position, -50..+50 each, kept as 0..100 (50: the middle; NEXT7800's)
static uint8_t pos[4] = { 50, 50, 50, 50 };   // HDMI left-right, up-down, RGB left-right, up-down
static uint8_t vga_mode;         // VGA connector: 0 as the Next is set up, 1 31 kHz, 2 15 kHz RGB
static int8_t  next_rgb = -1;    // the Next's config.ini: 1 scandoubler=0 (RGB), 0 VGA, -1 not found
static uint8_t lowpass;          // 0 off, 1 light, 2 strong
static uint8_t hdmi_audio = 1;
static uint8_t autoload = 1;     // start the last game

static int running;              // a game is in
static char status_msg[34];
static char cart_info[34];       // the cartridge's size, for the menu

static const char *cfg_name(void) { return "/vectrex/nextvectrex.cfg"; }
static int atoi_(const char *v) { int n = 0; while (*v >= '0' && *v <= '9') n = n * 10 + *v++ - '0'; return n; }

static const struct { const char *key; uint8_t *v; uint8_t max; } cfg_num[] = {
	{ "bios_rev1", &bios1, 1 }, { "fast_boot", &fastboot, 1 }, { "vecvoice", &voice, 1 }, { "vecvoice_level", &voice_lvl, 2 },
	{ "autosave", &autosave, 1 }, { "pause_with_menu", &pause_menu, 1 },
	{ "megadrive_pads", &mdpad, 1 }, { "swap_ports", &joyswap, 1 }, { "stick_eases", &ease, 1 }, { "mouse_stick", &mouse, 1 },
	{ "job_b", &job[0], JOBS - 1 }, { "job_c", &job[1], JOBS - 1 }, { "job_z", &job[2], JOBS - 1 }, { "job_y", &job[3], JOBS - 1 },
	{ "job_x", &job[4], JOBS - 1 }, { "job_a", &job[5], JOBS - 1 }, { "job_start", &job[6], JOBS - 1 }, { "job_mode", &job[7], JOBS - 1 },
	{ "brightness", &bright, 3 }, { "beam_threshold", &dark, 3 }, { "trails", &trails, 3 }, { "glow", &glow, 3 }, { "colour", &colour, 6 }, { "turned", &turn, 2 },
	{ "overlay", &ovl_on, 1 }, { "overlay_tint", &ovl_tint, 3 }, { "overlay_printing", &ovl_light, 3 },
	{ "hdmi_left_right", &pos[0], 100 }, { "hdmi_up_down", &pos[1], 100 }, { "rgb_left_right", &pos[2], 100 }, { "rgb_up_down", &pos[3], 100 },
	{ "lowpass", &lowpass, 2 }, { "hdmi_audio", &hdmi_audio, 1 }, { "autoload", &autoload, 1 },
};
#define CFG_NUMS (sizeof(cfg_num) / sizeof(cfg_num[0]))

static const char *hdmi_name(void) { return hdmi720 ? "720p" : "480p"; }

static void cfg_save(void)
{
	FIL fl; UINT n; char *line = (char *)scratch;
	if (f_open(&fl, cfg_name(), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return;
	snprintf_(line, sizeof(scratch), "game=%s\nhdmi_video=%s\nvga=%s\n", game, hdmi_name(),
	          vga_mode == 1 ? "31k" : vga_mode == 2 ? "15k" : "auto");
	for (unsigned i = 0; i < CFG_NUMS; i++) { int l = strlen(line); snprintf_(line + l, sizeof(scratch) - l, "%s=%u\n", cfg_num[i].key, *cfg_num[i].v); }
	{ int l = strlen(line); snprintf_(line + l, sizeof(scratch) - l, "keys="); }
	for (int i = 0; i < KM_COUNT; i++) { int l = strlen(line); snprintf_(line + l, sizeof(scratch) - l, i ? ",%u" : "%u", keys[i]); }
	{ int l = strlen(line); snprintf_(line + l, sizeof(scratch) - l, "\n"); }
	f_write(&fl, line, strlen(line), &n);
	f_close(&fl);
}

// The Next's own video setting (NextZXOS keeps it): scandoubler=0 is 15 kHz
// RGB for SCART, 1 is 31 kHz VGA (NEXTMegaCD's)
static __attribute__((noinline)) void next_cfg_load(void)
{
	FIL f; UINT n;
	if (f_open(&f, "0:/machines/next/config.ini", FA_READ) != FR_OK &&
	    f_open(&f, "1:/machines/next/config.ini", FA_READ) != FR_OK) return;
	char *data = (char *)scratch;
	f_read(&f, data, sizeof(scratch) - 1, &n);
	data[n] = 0;
	f_close(&f);
	for (char *l = data; *l; ) {
		char *e = strchr(l, '\n'); if (e) *e = 0;
		char *c = strchr(l, ';'); if (c) *c = 0;
		while (*l == ' ' || *l == '\t') l++;
		if (!memcmp(l, "scandoubler", 11)) {
			char *v = strchr(l, '=');
			if (v) { v++; while (*v == ' ') v++; next_rgb = *v == '0'; }
		}
		if (!e) break;
		l = e + 1;
	}
}

static __attribute__((noinline)) void cfg_load(void)
{
	FIL fl; UINT n;
	if (f_open(&fl, cfg_name(), FA_READ) != FR_OK) return;
	char *data = (char *)scratch;
	f_read(&fl, data, sizeof(scratch) - 1, &n);
	data[n] = 0;
	f_close(&fl);
	for (char *l = data; *l; ) {
		char *e = strchr(l, '\n'); if (e) *e = 0;
		char *r = strchr(l, '\r'); if (r) *r = 0;
		char *v = strchr(l, '=');
		if (v) {
			*v++ = 0;
			if (!strcmp(l, "game")) strlcpy_(game, v, PATH_LEN);
			else if (!strcmp(l, "hdmi_video")) hdmi720 = !strcmp(v, "720p");
			else if (!strcmp(l, "keys")) {
				for (int i = 0; i < KM_COUNT && *v; i++) {
					int x = atoi_(v); keys[i] = x < 0x200 ? x : 0;
					while (*v && *v != ',') v++;
					if (*v == ',') v++;
				}
			}
			else if (!strcmp(l, "vga")) vga_mode = !strcmp(v, "31k") ? 1 : !strcmp(v, "15k") ? 2 : 0;
			else for (unsigned i = 0; i < CFG_NUMS; i++) if (!strcmp(l, cfg_num[i].key)) { int x = atoi_(v); *cfg_num[i].v = x > cfg_num[i].max ? cfg_num[i].max : x; }
		}
		if (!e) break;
		l = e + 1;
	}
}

// ------------------------------------------------------------ core control
static uint32_t cfg_shadow;      // the bits only the loader sets: run

// 15 kHz RGB on the VGA connector (HDMI then 480p, without the menu)
static int vga_rgb(void) { return vga_mode == 2 || (vga_mode == 0 && next_rgb == 1); }

static void set_video(void)
{
	VIDEO = (ovl_on && ovl_path[0] ? 1u : 0) | ((uint32_t)ovl_tint << 1) | ((uint32_t)ovl_light << 3) | ((uint32_t)hdmi720 << 14);
	MISC  = (hdmi_audio ? 0 : MISC_DVI) | (vga_rgb() ? MISC_RGB15K : 0);
	uint32_t p = 0;
	for (int i = 0; i < 4; i++) p |= (uint32_t)((pos[i] - 50) & 0x7F) << (i * 7);
	POS_CFG = p;
}

static int joyoff_set;           // the pads kept from the game, as core_write last wrote it
static void core_write(void)
{
	uint32_t c = cfg_shadow & (CC_RUN | CC_COLD);
	c |= CC_LOWPASS(lowpass) | CC_VLEVEL(voice_lvl) | CC_DARK(dark) | CC_BRIGHT(bright) | CC_TRAILS(trails) |
	     CC_GLOW(glow) | CC_COLOUR(colour) | CC_TURN(turn);
	osd_rotate(turn);            // the menu turns with the picture
	if (bios1)       c |= CC_BIOS1;
	if (voice && voice_ok) c |= CC_VOICE;
	if (ease)        c |= CC_EASE;
	if (mouse)       c |= CC_MOUSE;
	if (mdpad)       c |= CC_MDPAD;
	if (joyswap)     c |= CC_JOYSWAP;
	if (pause_menu && osd_visible() && running) c |= CC_PAUSE;
	joyoff_set = osd_visible() || input_pads_held();
	if (joyoff_set) c |= CC_JOYOFF;
	CORE_CFG = c;
	uint32_t m = 0;
	for (int b = 0; b < 8; b++) m |= (uint32_t)(job[b] & 15) << (b * 4);
	CORE_CFG2 = m;
}

// ------------------------------------------------------------ the SRAM
static void sram_wait(void) { while (DL_BUSY & 1) ; }

// bytes from a file into the SRAM at a word address (an even byte in a
// word's low half); 0 if it could not be read whole
static int file_to_sram(FIL *f, uint32_t waddr, uint32_t size)
{
	UINT n;
	uint32_t a = 0;
	DL_ADDR = waddr;
	while (a < size) {
		uint32_t want = size - a > 2048 ? 2048 : size - a;
		if (f_read(f, scratch, want, &n) != FR_OK || !n) break;
		if (n & 1) scratch[n] = 0;
		for (UINT i = 0; i < n; i += 2) DL_DATA = scratch[i] | ((uint32_t)scratch[i + 1] << 8);
		a += n;
	}
	sram_wait();
	return a >= size;
}

static void fill_sram(uint32_t waddr, uint32_t words, uint16_t v)
{
	DL_ADDR = waddr;
	while (words--) DL_DATA = v;
	sram_wait();
}

static uint16_t sram_word(void)
{
	SRAM_RD = 0;
	sram_wait();
	return (uint16_t)SRAM_RD;
}

// ------------------------------------------------------------ the cartridge
static const char *basename_(const char *p) { const char *s = strrchr(p, '/'); return s ? s + 1 : p; }
static int ext_is(const char *name, const char *ext) { const char *e = strrchr(name, '.'); return e && !strcasecmp(e, ext); }

static uint8_t rd8(uint32_t a)
{
	DL_ADDR = SRAM_CART + (a >> 1);
	uint16_t w = sram_word();
	return a & 1 ? w >> 8 : w;
}

// ---- the saves: /vectrex/saves/<the game's name>.sav
// a flash cartridge's 192 KB, a save chip's 256 bytes, or a high score's 12
enum { SV_NONE, SV_FLASH, SV_CHIP, SV_SCORE };
static uint8_t sv_kind, sv_seen, sv_dirty;
static uint32_t sv_t;            // when the game last changed it
static uint32_t cart_cfg;        // core_cfg4, for the cartridge in

static const char *save_name(void)   // (only until the file is open)
{
	static char b[PATH_LEN];
	const int n = sizeof(b);
	strlcpy_(b, "/vectrex/saves/", n);
	int l = strlen(b);
	strlcat_(b, game[0] ? basename_(game) : "Mine Storm", n - 4);
	char *e = strrchr(b + l, '.');
	if (e && game[0]) *e = 0;
	strlcat_(b, ".sav", n);
	return b;
}
static uint8_t score_io(int at, int wr, uint8_t v)
{
	static uint32_t t;
	t ^= 1u << 24;
	CORE_CFG3 = t | ((uint32_t)at << 12) | (wr ? 0x100u : 0) | v;
	for (volatile int i = 0; i < 4; i++) ;      // (it takes five clocks)
	return CORE_STAT3 & 0xFF;
}

// the save, from the console to the card; 0 if it could not be written
static int save_now(void)
{
	FIL f; UINT n;
	int ok = 1;
	sv_dirty = 0;
	if (sv_kind == SV_NONE) return 1;
	f_mkdir("/vectrex/saves");
	if (f_open(&f, save_name(), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return 0;
	if (sv_kind == SV_SCORE) {
		for (int i = 0; i < 12; i++) scratch[i] = score_io(i, 0, 0);
		ok = f_write(&f, scratch, 12, &n) == FR_OK && n == 12;
	}
	else {
		uint32_t a = sv_kind == SV_FLASH ? SRAM_CART : SRAM_CHIP, words = sv_kind == SV_FLASH ? 0x18000 : 128;
		DL_ADDR = a;
		while (words && ok) {
			uint32_t k = words > 512 ? 512 : words;
			for (uint32_t i = 0; i < k; i++) { uint16_t w = sram_word(); scratch[i * 2] = w; scratch[i * 2 + 1] = w >> 8; }
			ok = f_write(&f, scratch, k * 2, &n) == FR_OK && n == k * 2;
			words -= k;
		}
	}
	return f_close(&f) == FR_OK && ok;
}

static void save_load(void)
{
	FIL f; UINT n;
	int have = sv_kind != SV_NONE && f_open(&f, save_name(), FA_READ) == FR_OK;
	if (sv_kind == SV_CHIP) fill_sram(SRAM_CHIP, 128, 0xFFFF);      // (an empty chip)
	if (have) {
		uint32_t sz = f_size(&f);
		if (sv_kind == SV_FLASH && sz == 0x30000) file_to_sram(&f, SRAM_CART, sz);
		else if (sv_kind == SV_CHIP && sz == 256) file_to_sram(&f, SRAM_CHIP, sz);
		else if (sv_kind == SV_SCORE && sz == 12 && f_read(&f, scratch, 12, &n) == FR_OK && n == 12) {
			for (int i = 0; i < 12; i++) score_io(i, 1, scratch[i]);
			score_io(0xFFF, 1, 0xFF);                                   // (that is all of it)
		}
		f_close(&f);
	}
	sv_seen = CORE_STAT & 0xFF;
	sv_dirty = 0;
}

// a change is written once the game has left it alone for a second and a half
static void save_poll(void)
{
	uint8_t c = CORE_STAT & 0xFF;
	if (!running || sv_kind == SV_NONE) { sv_seen = c; return; }
	if (c != sv_seen) { sv_seen = c; sv_dirty = 1; sv_t = millis(); }
	if (sv_dirty && autosave && millis() - sv_t > 1500 && !(CORE_STAT & CS_BUSY) && !save_now())
		strlcpy_(status_msg, "Can't write the save", sizeof(status_msg));
}
static void save_flush(void) { if (sv_dirty && autosave) save_now(); }

// ---- the overlays
// the letters and digits of a name, small, up to its first bracket or dot
static void plain(char *d, const char *s, int n)
{
	int k = 0;
	for (; *s && *s != '(' && *s != '[' && *s != '.' && k < n - 1; s++) {
		char c = tolower(*s);
		if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) d[k++] = c;
	}
	d[k] = 0;
}
static int overlay_set(const char *path)
{
	ovl_path[0] = 0;
	set_video();                                        // (not shown while it loads)
	if (path && overlay_load(path)) strlcpy_(ovl_path, path, PATH_LEN);
	set_video();
	return ovl_path[0] != 0;
}
// the game's own: <game>.art beside it, else the one in /vectrex/overlays
// whose name is the same but for spaces, dashes and brackets; or, if none
// is, the one that is most of the game's name ("Neon_Hawk" for "Neon Hawk
// Demo"), or that starts with all of it ("Blitz!_Action_Football" for
// "Blitz!")
static void overlay_find(void)
{
	static char p[PATH_LEN];
	char want[40], is[40];
	DIR d; FILINFO fi;
	if (game[0]) {
		strlcpy_(p, game, sizeof(p) - 4);
		char *e = strrchr(p, '.');
		if (e) *e = 0;
		strlcat_(p, ".art", sizeof(p));
		if (f_stat(p, &fi) == FR_OK && overlay_set(p)) return;
	}
	plain(want, game[0] ? basename_(game) : "Mine Storm", sizeof(want));
	p[0] = 0;
	int best = 0, wl = strlen(want);
	if (want[0] && f_opendir(&d, "/vectrex/overlays") == FR_OK) {
		while (f_readdir(&d, &fi) == FR_OK && fi.fname[0]) {
			if ((fi.fattrib & AM_DIR) || !ext_is(fi.fname, ".art")) continue;
			plain(is, fi.fname, sizeof(is));
			int il = strlen(is), m = 0;
			if (!strcmp(want, is)) m = 100;
			else if (il >= 5 && il < wl && !memcmp(want, is, il)) m = 10 + il;
			else if (wl >= 5 && wl < il && !memcmp(want, is, wl)) m = 1;
			// (of several, the one with the shortest name: not an "(alt)")
			if (!m || m < best || (m == best && strlen(fi.fname) >= strlen(basename_(p)))) continue;
			best = m;
			snprintf_(p, sizeof(p), "/vectrex/overlays/%s", fi.fname);
		}
		f_closedir(&d);
	}
	overlay_set(p[0] ? p : 0);
}

// ---- the BIOS: /vectrex/bios3.bin and bios1.bin, or a name other
// emulators use (taken as revision 3); 8 KB each
static uint8_t bios_ok;          // bit 0 revision 3, bit 1 revision 1
static int bios_file(const char *name, int rev)
{
	FIL f;
	if (f_open(&f, name, FA_READ) != FR_OK) return 0;
	int ok = f_size(&f) == 8192 && file_to_sram(&f, SRAM_BIOS + rev * 4096, 8192);
	f_close(&f);
	if (ok) bios_ok |= 1 << rev;
	return ok;
}
static void bios_load(void)
{
	static const char *const other[] = { "/vectrex/bios.bin", "/vectrex/vectrex.bin", "/vectrex/rom.dat", "/vectrex/system.img" };
	bios_file("/vectrex/bios1.bin", 1);
	if (!bios_file("/vectrex/bios3.bin", 0))
		for (int i = 0; i < 4 && !bios_file(other[i], 0); i++) ;
}

// ---- VecVoice's speech ROM: /vectrex/sp0256.bin, 4 KB, expanded (rtl/sp0256.vhd)
static void speech_load(void)
{
	FIL f; UINT n = 0, a = 0;
	if (f_open(&f, "/vectrex/sp0256.bin", FA_READ) != FR_OK) return;
	if (f_size(&f) == 4096)
		while (a < 4096 && f_read(&f, scratch, 512, &n) == FR_OK && n)
			for (UINT i = 0; i < n; i++) CORE_CFG5 = 1u << 20 | a++ << 8 | scratch[i];
	CORE_CFG5 = 0;
	f_close(&f);
	voice_ok = a == 4096;
}

// ---- the console
static void core_stop(void)
{
	save_flush();
	cfg_shadow = 0;
	core_write();
	running = 0;
}

// Out of a cold reset (the RAM cleared).  With "fast boot" the reset button
// is pressed for it a fifth of a second later: the BIOS takes that for a warm
// start and leaves its start-up screen out.
static void core_go(void)
{
	cfg_shadow = CC_COLD; core_write();
	delay_ms(2);
	cfg_shadow = CC_COLD | CC_RUN; core_write();
	if (fastboot) {
		delay_ms(210);
		cfg_shadow = 0; core_write();
		delay_ms(1);
	}
	cfg_shadow = CC_RUN;
	running = 1;
	core_write();
}

// Loads a cartridge and starts it (0: none, Mine Storm).  Up to 32 KB is a
// plain ROM; 64 KB has two halves; 256 KB is a flash cartridge with four
// banks of 64 KB, of which the Vectrex sees 48 KB.
static int game_start(const char *path)
{
	FIL fl; UINT n;
	status_msg[0] = 0;
	if (!(bios_ok & (bios1 ? 2 : 1))) {
		if (bios_ok) bios1 = !bios1;
		else { strlcpy_(status_msg, "No BIOS: /vectrex/bios3.bin", sizeof(status_msg)); return 0; }
	}
	uint32_t size = 0, crc = 0xFFFFFFFF, mask = 0;
	int chip = 0;
	if (path) {
		if (f_open(&fl, path, FA_READ) != FR_OK) { strlcpy_(status_msg, "Can't open the file", sizeof(status_msg)); return 0; }
		size = f_size(&fl);
		if (!size || (size > 65536 && size != 262144)) { f_close(&fl); strlcpy_(status_msg, "Not a Vectrex cartridge's size", sizeof(status_msg)); return 0; }
	}
	core_stop();
	CORE_CFG4 = 0;                                      // (the last one out)
	sv_kind = SV_NONE;
	if (path) {
		int ok = 1;
		if (size == 262144) {
			for (int b = 0; b < 4 && ok; b++) { f_lseek(&fl, b * 65536u); ok = file_to_sram(&fl, SRAM_CART + b * 0x6000, 0xC000); }
			cart_cfg = CART_IN | CART_FLASH;
			sv_kind = SV_FLASH;
		}
		else {
			while (mask < size - 1) mask = mask * 2 + 1;
			fill_sram(SRAM_CART, (mask + 1) / 2 ? (mask + 1) / 2 : 1, 0xFFFF);
			ok = file_to_sram(&fl, SRAM_CART, size);
			f_lseek(&fl, 0);
			while (ok && f_read(&fl, scratch, 2048, &n) == FR_OK && n)
				for (UINT i = 0; i < n; i++) crc = crc32_step(crc, scratch[i]);
			cart_cfg = CART_IN | mask;
			chip = ok ? game_eeprom(size, rd8) : 0;
			if (chip) sv_kind = SV_CHIP;
		}
		f_close(&fl);
		if (!ok) { strlcpy_(status_msg, "Can't read the file", sizeof(status_msg)); return 0; }
		strlcpy_(game, path, PATH_LEN);
	}
	else { cart_cfg = 0; game[0] = 0; }
	int sc = size == 262144 || chip ? 0 : game_score(size, ~crc);
	if (sc) sv_kind = SV_SCORE;
	CORE_CFG4 = cart_cfg | CART_SCORE(sc);              // (named first: its bytes are kept in the core)
	save_load();
	cart_cfg |= CART_SCORE(sc) | CART_CHIP(chip);
	CORE_CFG4 = cart_cfg;
	overlay_find();
	if (path) snprintf_(cart_info, sizeof(cart_info), "%u KB%s", (unsigned)((size + 1023) >> 10),
	                    sv_kind == SV_FLASH || sv_kind == SV_CHIP ? ", saves to the card" : sv_kind == SV_SCORE ? ", high score kept" : "");
	else strlcpy_(cart_info, "No cartridge: Mine Storm", sizeof(cart_info));
	core_go();
	sv_seen = CORE_STAT & 0xFF;
	return 1;
}

// the console's reset button (held down, the BIOS starts as a warm start)
static void console_reset(void)
{
	if (!running) { game_start(game[0] ? game : 0); return; }
	cfg_shadow = 0; core_write();
	delay_ms(20);
	cfg_shadow = CC_RUN; core_write();
}

// ------------------------------------------------------------ file list
// (NEXTMegaCD's: only the lines on the screen are held, a window of WIN
// entries in the scratch buffer, so a folder can hold any number of files)
#define WIN  13
#define SLOT 130
#define SLOTP(i) ((char *)scratch + (i) * SLOT)
#define WKEY  SLOTP(WIN)
#define WCAND SLOTP(WIN + 1)
#define FNAME(n) (SLOTP((n) - menu_top) + 1)
#define ISDIR(n) (SLOTP((n) - menu_top)[0] < 2)
static int menu_mode, menu_sel, menu_top;
static int file_count, wn, wrank;
static uint8_t wmode, wkeyed;
static char cur_dir[128] = "/vectrex";
static uint8_t want_art;         // the list is of overlays, not cartridges

static char *mk_entry(char *e, int cls, const char *name) { e[0] = cls; strlcpy_(e + 1, name, SLOT - 1); return e; }
static int ecmp(const char *a, const char *b) { return a[0] != b[0] ? a[0] - b[0] : strcasecmp(a + 1, b + 1); }

static void win_add(int cls, const char *name)
{
	char *c = mk_entry(WCAND, cls, name);
	int i;
	file_count++;
	if (wkeyed) {
		int d = ecmp(c, WKEY);
		if (wmode == 2 ? d >= 0 : wmode ? d < 0 : d <= 0) { if (wmode != 2) wrank++; return; }
	}
	if (wmode != 2) {
		for (i = wn; i > 0 && ecmp(c, SLOTP(i - 1)) < 0; i--) ;
		if (i >= WIN) return;
		if (wn < WIN) wn++;
		memmove(SLOTP(i + 1), SLOTP(i), (wn - 1 - i) * SLOT);
	}
	else {
		for (i = 0; i < wn && ecmp(c, SLOTP(i)) > 0; i++) ;
		if (wn < WIN) { memmove(SLOTP(i + 1), SLOTP(i), (wn - i) * SLOT); wn++; }
		else { if (!i) return; i--; memmove(SLOTP(0), SLOTP(1), i * SLOT); }
	}
	memcpy(SLOTP(i), c, SLOT);
}

static int at_root(const char *p)
{
	if (p[0] && p[1] == ':') p += 2;
	return !p[0] || !strcmp(p, "/");
}
static int is_card_name(const char *n) { return n[0] >= '0' && n[0] < '0' + FF_VOLUMES && n[1] == ':' && !n[2]; }
static const char *drive_name(const char *n)
{
	static char b[16];
	int v = n[0] - '0';
	if (v < 2) snprintf_(b, sizeof(b), "SD card %d", v);
	else snprintf_(b, sizeof(b), "SD%d part %d", VolToPart[v].pd, VolToPart[v].pt);
	return b;
}

static int ext_ok(const char *name) 
{
	if (want_art) return ext_is(name, ".art");
	if (!strcasecmp(name, "bios1.bin") || !strcasecmp(name, "bios3.bin") || !strcasecmp(name, "bios.bin") || !strcasecmp(name, "vectrex.bin") || !strcasecmp(name, "sp0256.bin")) return 0;
	return ext_is(name, ".vec") || ext_is(name, ".bin") || ext_is(name, ".gam") || ext_is(name, ".rom");
}

static void win_load(const char *key, int mode)
{
	DIR d; FILINFO fi;
	wkeyed = key != 0; wmode = mode;
	if (key) memmove(WKEY, key, SLOT);
	file_count = wn = wrank = 0;
	if (!at_root(cur_dir)) win_add(0, "..");
	else {
		int here = (cur_dir[0] && cur_dir[1] == ':') ? cur_dir[0] - '0' : home_card;
		for (int v = 0; v < FF_VOLUMES; v++)
			if (card_ok[v] && v != here) { char dn[3] = { '0' + v, ':', 0 }; win_add(0, dn); }
	}
	if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) return;
	while (f_readdir(&d, &fi) == FR_OK && fi.fname[0]) {
		if (fi.fattrib & (AM_HID | AM_SYS)) continue;
		int dir = (fi.fattrib & AM_DIR) != 0;
		if (!dir && !ext_ok(fi.fname)) continue;
		win_add(dir ? 1 : 2, fi.fname);
	}
	f_closedir(&d);
}

static void win_start(const char *name)
{
	if (name) {
		win_load(mk_entry(WKEY, 2, name), 1);
		menu_top = wrank;
		if (wn) { menu_sel = menu_top; return; }
	}
	win_load(0, 0);
	menu_sel = menu_top = 0;
}

// ------------------------------------------------------------ menu
enum { M_MAIN, M_FILES, M_MACH, M_CTRL, M_VIDEO, M_TUBE, M_OVL, M_SOUND, M_KEYS };
// the Keyboard page: whose keys, their jobs, Default keys, Back
enum { KI_WHO, KI_A0, KI_DEFAULT = KI_A0 + 8, KI_BACK, KEYS_ITEMS };
static uint8_t kwho;             // 0 player 1, 1 player 2, 2 the console
static uint8_t klearn;           // a job waits for its key
static int kjobs(void) { return kwho == 2 ? 2 : 8; }
static int kidx(int a) { return kwho * 8 + a; }
enum { MI_CART, MI_NONE, MI_RESET, MI_MACH, MI_CTRL, MI_KEYS, MI_VIDEO, MI_TUBE, MI_OVL, MI_SOUND, MI_AUTO, MI_EXIT, MAIN_ITEMS };
enum { HI_BIOS, HI_FAST, HI_VOICE, HI_VLEVEL, HI_AUTOSAVE, HI_SAVE, HI_PAUSE, HI_BACK, MACH_ITEMS };
enum { CI_MDPAD, CI_SWAP, CI_EASE, CI_MOUSE, CI_JOB0, CI_DEFAULT = CI_JOB0 + 7, CI_BACK, CTRL_ITEMS };
enum { VI_HDMI, VI_VGA, VI_TURN, VI_HX, VI_HY, VI_RX, VI_RY, VI_BACK, VIDEO_ITEMS };
enum { TI_BRIGHT, TI_DARK, TI_GLOW, TI_TRAILS, TI_COLOUR, TI_BACK, TUBE_ITEMS };
enum { OI_FILE, OI_ON, OI_TINT, OI_LIGHT, OI_BACK, OVL_ITEMS };
enum { SI_LOWPASS, SI_AUDIO, SI_BACK, SOUND_ITEMS };

static int scroll_t, scroll_on;
static int learning;              // the Controls page waits for a pad button
static const char *scrolled(const char *s, int room)
{
	int max = (int)strlen(s) - room;
	if (max <= 0) return s;
	scroll_on = 1;
	if (scroll_t > max + 10) scroll_t = 0;
	int pos = scroll_t < 5 ? 0 : scroll_t - 5;
	return s + (pos > max ? max : pos);
}

static void draw_title(const char *page)
{
	char line[40];
	snprintf_(line, sizeof(line), " %s", page ? page : VERSION);
	osd_print(0, line, 0);
	osd_style(0, ST_TITLE);
}

static void draw_footer(const char *text, int warn)
{
	char line[40];
	snprintf_(line, sizeof(line), " %s", text);
	osd_print(15, line, 0);
	osd_style(15, warn ? ST_WARN : ST_FOOT);
}

static const char *const lp_names[3] = { "off", "light", "strong" };
static const char *const br_names[4] = { "reduced", "standard", "bright", "boost" };
static const char *const dk_names[4] = { "20", "24", "28", "off" };
static const char *const gl_names[4] = { "off", "light", "medium", "strong" };
static const char *const tr_names[4] = { "off", "short", "medium", "long" };
static const char *const co_names[7] = { "Vectrex", "deep blue", "white", "red", "purple", "cyan", "blue" };
static const char *const tu_names[3] = { "upright", "turned left", "turned right" };
static const char *const ti_names[4] = { "light", "medium", "strong", "full" };
static const char *const li_names[4] = { "off", "dim", "medium", "bright" };
static const char *const vl_names[3] = { "normal", "low", "high" };
static const char *const btn_names[8] = { "B", "C", "Z", "Y", "X", "A", "Start", "Mode" };
static const char *const job_names[JOBS] = { "none", "Button 1", "Button 2", "Button 3", "Button 4", "Half push", "Pause", "Reset" };

// the buttons with a job, as text ("B", "B, A", or "none")
static const char *job_buttons(int j)
{
	static char b[24];
	b[0] = 0;
	for (int i = 0; i < 8; i++)
		if (job[i] == j && (mdpad || i < 2)) { if (b[0]) strlcat_(b, ", ", sizeof(b)); strlcat_(b, btn_names[i], sizeof(b)); }
	return b[0] ? b : "none";
}

// a list of settings: a line each
typedef struct { const char *icon, *label, *value; } line_t;
static void draw_lines(const line_t *l, int n, uint32_t under)
{
	for (int i = 0; i < n; i++) {
		osd_item(1 + i, l[i].icon, l[i].label, l[i].value, i == menu_sel, l[i].value != 0);
		if ((under >> i) & 1) osd_rule(1 + i);
	}
	osd_item(1 + n, IC_EXIT, "Back", 0, menu_sel == n, 0);
	draw_footer(menu_sel == n ? "Enter select   Esc back" : "\x1e \x1f change   Esc back", 0);
}
static void dim_line(int line, const char *t) { osd_print(line, t, 0); osd_style(line, ST_DIM); }
static const char *onoff(int v) { return v ? "on" : "off"; }

static void draw_menu(void)
{
	char v[40];
	osd_clear();
	scroll_on = 0;
	if (menu_mode == M_MAIN) {
		draw_title(0);
		for (int i = 0; i < MAIN_ITEMS; i++) {
			int sel = i == menu_sel, l = 1 + i;
			switch (i) {
			case MI_CART: {
				const char *g = game[0] ? basename_(game) : running ? "none" : "load one";
				osd_item(l, IC_FILE, "Cartridge", sel ? scrolled(g, 18) : g, sel, 0);
				break; }
			case MI_NONE:   osd_item(l, IC_EJECT, "Mine Storm (no cartridge)", 0, sel, 0); break;
			case MI_RESET:  osd_item(l, IC_RESET, "Reset the console", 0, sel, 0); break;
			case MI_MACH:   osd_item(l, IC_CHIPSET, "Machine", 0, sel, 0); break;
			case MI_CTRL:   osd_item(l, IC_JOYSTICK, "Controls", 0, sel, 0); break;
			case MI_KEYS:   osd_item(l, IC_KEYBOARD, "Keyboard", 0, sel, 0); break;
			case MI_VIDEO:  osd_item(l, IC_VIDEO, "Picture", 0, sel, 0); break;
			case MI_TUBE:   osd_item(l, IC_VIDEO, "Tube (glow, trails, colour)", 0, sel, 0); break;
			case MI_OVL:    osd_item(l, IC_VIDEO, "Overlay", 0, sel, 0); break;
			case MI_SOUND:  osd_item(l, IC_AUDIO, "Sound", 0, sel, 0); break;
			case MI_AUTO:   osd_item(l, IC_TRACK, "At start", autoload ? "the last game" : "this menu", sel, 1); break;
			case MI_EXIT:   osd_item(l, IC_EXIT, "Exit menu", 0, sel, 0); break;
			}
		}
		if (running && cart_info[0]) { snprintf_(v, sizeof(v), " %s", cart_info); dim_line(14, v); }
		osd_rule(1 + MI_RESET); osd_rule(1 + MI_SOUND); osd_rule(1 + MI_AUTO);
		if (!sd_mounted) draw_footer("No SD card (FAT32 or exFAT)", 1);
		else if (status_msg[0]) draw_footer(status_msg, 1);
		else if (menu_sel == MI_AUTO) draw_footer("\x1e \x1f change   Esc close", 0);
		else draw_footer("Enter select   Esc close", 0);
	}
	else if (menu_mode == M_MACH) {
		line_t l[] = {
			{ IC_KICK, "BIOS (at reset)", bios1 ? "revision 1" : "revision 3" },
			{ IC_RESET, "Fast boot", onoff(fastboot) },
			{ IC_AUDIO, "VecVoice on port 2", voice_ok ? onoff(voice) : "no ROM" },
			{ IC_AUDIO, "VecVoice level", vl_names[voice_lvl] },
			{ IC_FLOPPY, "Save by itself", onoff(autosave) },
			{ IC_FLOPPY, "Save now", 0 },
			{ IC_MACHINE, "Pause with the menu", onoff(pause_menu) } };
		draw_title("Machine");
		draw_lines(l, HI_BACK, 1 << HI_FAST | 1 << HI_VLEVEL | 1 << HI_SAVE | 1 << HI_PAUSE);
		if (menu_sel == HI_VOICE && !voice_ok) draw_footer("Needs /vectrex/sp0256.bin", 0);
		if (menu_sel == HI_SAVE) draw_footer(status_msg[0] ? status_msg : sv_kind == SV_NONE ? "This game keeps no save" : "Enter: save to the card", 0);
	}
	else if (menu_mode == M_CTRL) {
		draw_title("Controls");
		osd_item(1 + CI_MDPAD, IC_JOYSTICK, "Mega Drive pads", onoff(mdpad), menu_sel == CI_MDPAD, 1);
		osd_item(1 + CI_SWAP,  IC_JOYSTICK, "Player 1", joyswap ? "right port" : "left port", menu_sel == CI_SWAP, 1);
		osd_item(1 + CI_EASE,  IC_JOYSTICK, "Stick push", ease ? "gradual" : "full at once", menu_sel == CI_EASE, 1);
		osd_item(1 + CI_MOUSE, IC_JOYSTICK, "Mouse as the stick", onoff(mouse), menu_sel == CI_MOUSE, 1);
		for (int i = 0; i < 7; i++) {
			int sel = menu_sel == CI_JOB0 + i;
			osd_item(1 + CI_JOB0 + i, IC_KEYBOARD, job_names[J_B1 + i], (sel && learning) ? "press a button" : job_buttons(J_B1 + i), sel, 0);
		}
		osd_item(1 + CI_DEFAULT, IC_RESET, "Default buttons", 0, menu_sel == CI_DEFAULT, 0);
		osd_item(1 + CI_BACK, IC_EXIT, "Back", 0, menu_sel == CI_BACK, 0);
		osd_rule(1 + CI_MOUSE); osd_rule(1 + CI_JOB0 + 6);
		{   // the pads' buttons as the core reads them, live: B C Z Y X A Start Mode
			uint32_t raw = JOY_RAW;
			char t[32];
			int n = 0;
			for (int p = 0; p < 2; p++) {
				uint32_t j = p ? (raw >> 11) & 0x3F : raw & 0x3F;
				uint32_t e = p ? (raw >> 17) & 0x1F : (raw >> 6) & 0x1F;
				uint32_t m = p ? (raw >> 23) & 1 : (raw >> 22) & 1;
				uint32_t b = ((j >> 4) & 3) | (e << 2) | (m << 7);
				t[n++] = p ? ' ' : 'P'; if (!p) { t[n++] = 'a'; t[n++] = 'd'; t[n++] = 's'; }
				t[n++] = ' '; t[n++] = '1' + p; t[n++] = ' ';
				for (int i = 0; i < 8; i++) t[n++] = (b >> i) & 1 ? "BCZYXASM"[i] : '.';
			}
			t[n] = 0;
			osd_item(14, 0, t, 0, 0, 0);
			osd_style(14, ST_DIM);
		}
		draw_footer(learning ? "Press the pad button for this" :
		            menu_sel >= CI_JOB0 && menu_sel < CI_DEFAULT ? "Enter, press a button  \x1e none" :
		            menu_sel >= CI_DEFAULT ? "Start + Z opens this menu" : "\x1e \x1f change   Esc back", 0);
	}
	else if (menu_mode == M_KEYS) {
		static const char *const who_names[3] = { "player 1", "player 2", "the console" };
		static const char *const pjob[8] = { "Up", "Down", "Left", "Right", "Button 1", "Button 2", "Button 3", "Button 4" };
		static const char *const cjob[2] = { "Reset", "Pause" };
		draw_title("Keyboard");
		osd_item(1 + KI_WHO, IC_KEYBOARD, "Keys for", who_names[kwho], menu_sel == KI_WHO, 1);
		for (int a = 0; a < kjobs(); a++) {
			int sel = menu_sel == KI_A0 + a;
			char kn[12];
			input_key_name(keys[kidx(a)], kn);
			osd_item(1 + KI_A0 + a, IC_KEYBOARD, kwho == 2 ? cjob[a] : pjob[a], (sel && klearn) ? "press a key" : kn, sel, 0);
		}
		osd_item(1 + KI_DEFAULT, IC_RESET, "Default keys", 0, menu_sel == KI_DEFAULT, 0);
		osd_item(1 + KI_BACK, IC_EXIT, "Back", 0, menu_sel == KI_BACK, 0);
		osd_rule(1 + KI_WHO); osd_rule(1 + KI_DEFAULT - 1);
		draw_footer(klearn ? "Press a key  (Esc cancel, Bksp none)" :
		            menu_sel == KI_WHO ? "\x1e \x1f change   Esc back" :
		            menu_sel < KI_DEFAULT ? "Enter, then press the key" : "Enter select   Esc back", 0);
	}
	else if (menu_mode == M_VIDEO) {
		int rgb = vga_rgb();
		static const char *const pos_lbl[4] = { "HDMI left-right", "HDMI up-down", "RGB left-right", "RGB up-down" };
		char pv[4][6];
		line_t l[VI_BACK] = {
			{ IC_VIDEO, "HDMI video", rgb ? "black (VGA is RGB)" : hdmi720 ? "720p (VGA off)" : "480p" },
			{ IC_VIDEO, "VGA", vga_mode == 1 ? "31 kHz" : vga_mode == 2 ? "15 kHz RGB" : rgb ? "as Next: RGB" : "as Next: 31 kHz" },
			{ IC_VIDEO, "Picture", tu_names[turn] } };
		for (int i = 0; i < 4; i++) {
			int p = pos[i] - 50;
			snprintf_(pv[i], sizeof(pv[i]), p > 0 ? "+%d" : "%d", p);
			l[VI_HX + i].icon = IC_VIDEO; l[VI_HX + i].label = pos_lbl[i]; l[VI_HX + i].value = pv[i];
		}
		static uint32_t t0, f0, rate;                 // the game's redraws a second
		uint32_t t = millis(), f = CORE_STAT2 & 0xFF;
		if (t - t0 >= 1000) { rate = t - t0 < 3000 ? (((f - f0) & 0xFF) * 1000 + (t - t0) / 2) / (t - t0) : 0; t0 = t; f0 = f; }
		draw_title("Picture");
		draw_lines(l, VI_BACK, 1 << VI_VGA | 1 << VI_TURN | 1 << VI_RY);
		for (int i = 0; i < 4; i++)                   // (the ones not in use now)
			if ((i >= 2) != rgb && menu_sel != VI_HX + i) osd_style(1 + VI_HX + i, ST_DIM);
		if (menu_sel >= VI_HX && menu_sel <= VI_RY) draw_footer("\x1e \x1f move   Enter middle", 0);
		dim_line(10, " Turned: for a screen stood on");
		dim_line(11, " its side, a bigger picture");
		if (rate && !pause_menu) { snprintf_(v, sizeof(v), " The game redraws %u times a second", (unsigned)rate); dim_line(13, v); }
	}
	else if (menu_mode == M_TUBE) {
		line_t l[] = {
			{ IC_VIDEO, "Brightness", br_names[bright] },
			{ IC_VIDEO, "Beam cut-off", dk_names[dark] },
			{ IC_VIDEO, "Glow", gl_names[glow] },
			{ IC_VIDEO, "Trails", tr_names[trails] },
			{ IC_VIDEO, "Colour", co_names[colour] } };
		draw_title("Tube");
		draw_lines(l, TI_BACK, 1 << TI_COLOUR);
		dim_line(8, " Cut-off: the faintest beam that");
		dim_line(9, " still shows. Lower shows more.");
	}
	else if (menu_mode == M_OVL) {
		const char *g = ovl_path[0] ? basename_(ovl_path) : "none";
		line_t l[] = {
			{ IC_FILE, "File", menu_sel == OI_FILE ? scrolled(g, 20) : g },
			{ IC_VIDEO, "Overlay", onoff(ovl_on) },
			{ IC_VIDEO, "Tint", ti_names[ovl_tint] },
			{ IC_VIDEO, "Printing", li_names[ovl_light] } };
		draw_title("Overlay");
		draw_lines(l, OI_BACK, 1 << OI_FILE | 1 << OI_LIGHT);
		dim_line(8,  " A game's own is found by name,");
		dim_line(9,  " beside it or in");
		dim_line(10, " /vectrex/overlays (.art)");
		if (menu_sel == OI_FILE) draw_footer(status_msg[0] ? status_msg : "Enter choose  \x1e the game's own", 0);
	}
	else if (menu_mode == M_SOUND) {
		line_t l[] = {
			{ IC_AUDIO, "Low-pass filter", lp_names[lowpass] },
			{ IC_AUDIO, "HDMI audio", hdmi_audio ? "on" : "off (DVI)" } };
		draw_title("Sound");
		draw_lines(l, SI_BACK, 1 << SI_AUDIO);
	}
	else {
		draw_title(want_art ? "Choose an overlay" : "Choose a cartridge");
		for (int i = 0; i < 13; i++) {
			int n = menu_top + i;
			if (i >= wn) break;
			const char *ic = ISDIR(n) ? (strcmp(FNAME(n), "..") ? IC_FOLDER : IC_PARENT) : IC_FILE;
			const char *nm = !strcmp(FNAME(n), "..") ? "Parent folder" : is_card_name(FNAME(n)) ? drive_name(FNAME(n)) : FNAME(n);
			if (n == menu_sel) { strlcpy_(v, scrolled(nm, 28), 29); nm = v; }
			osd_item(2 + i, ic, nm, 0, n == menu_sel, 0);
		}
		osd_scrollbar(2, 13, menu_top, 13, file_count);
		snprintf_(v, sizeof(v), " %s", cur_dir[0] ? cur_dir : "/");
		osd_print(1, v, 0);
		osd_style(1, ST_DIM);
		osd_rule(1);
		if (!file_count) osd_item(3, 0, want_art ? "No overlays here" : "No cartridges here", 0, 0, 0);
		draw_footer(want_art ? ".art overlays" : ".vec .bin .gam .rom", 0);
	}
	osd_update();
}

static void menu_open(void)
{
	input_release_all();
	menu_mode = M_MAIN; menu_sel = 0; learning = 0;
	osd_show(1);
	core_write();               // (the pads held off)
	draw_menu();
}

static void menu_close(void)
{
	learning = 0;
	input_pad_learn(0);
	klearn = 0; input_learn_key(0);
	osd_show(0);
	input_pads_hold();          // (the pads kept from the game until every button is up)
	core_write();
}

static void open_files(int art)
{
	const char *at = art ? ovl_path : game;
	want_art = art;
	menu_mode = M_FILES;
	strlcpy_(cur_dir, at[0] ? at : art ? "/vectrex/overlays/" : "/vectrex/", sizeof(cur_dir));
	char *s = strrchr(cur_dir, '/'); if (s) *s = 0; else cur_dir[0] = 0;
	DIR d; if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) strcpy(cur_dir, "/vectrex"); else f_closedir(&d);
	win_start(at[0] ? basename_(at) : 0);
}

static void turn_by(uint8_t *v, int n, int k) { *v = (*v + (k == MK_LEFT ? n - 1 : 1)) % n; }
static int items(void)
{
	switch (menu_mode) {
	case M_MAIN: return MAIN_ITEMS; case M_MACH: return MACH_ITEMS; case M_CTRL: return CTRL_ITEMS; case M_KEYS: return KEYS_ITEMS;
	case M_VIDEO: return VIDEO_ITEMS; case M_TUBE: return TUBE_ITEMS; case M_OVL: return OVL_ITEMS; default: return SOUND_ITEMS;
	}
}
static int parent(void)          // the main menu's line for this page
{
	switch (menu_mode) {
	case M_MACH: return MI_MACH; case M_CTRL: return MI_CTRL; case M_KEYS: return MI_KEYS; case M_VIDEO: return MI_VIDEO;
	case M_TUBE: return MI_TUBE; case M_OVL: return MI_OVL; default: return MI_SOUND;
	}
}
static void to_page(int m) { status_msg[0] = 0; menu_mode = m; menu_sel = 0; }

static __attribute__((noinline)) void file_key(int k)
{
	switch (k) {
	case MK_UP:
		if (menu_sel <= 0) break;
		if (--menu_sel < menu_top) {
			int e = menu_top + wn - 1;
			win_load(SLOTP(wn - 1), 2); menu_top = e - wn;
			if (wn < WIN) { win_load(0, 0); menu_top = 0; }
		}
		break;
	case MK_DOWN:
		if (menu_sel >= file_count - 1) break;
		if (++menu_sel >= menu_top + wn) { win_load(SLOTP(0), 0); menu_top++; }
		break;
	case MK_LEFT:
		if (menu_top < WIN) win_start(0);
		else { win_load(SLOTP(0), 2); menu_top -= wn; menu_sel = menu_top; }
		break;
	case MK_RIGHT:
		if (menu_top + wn < file_count) { menu_top += wn; win_load(SLOTP(wn - 1), 0); menu_sel = menu_top; }
		else if (file_count) menu_sel = file_count - 1;
		break;
	case MK_ESC: case MK_BACK:
		if (want_art) { menu_mode = M_OVL; menu_sel = OI_FILE; } else { menu_mode = M_MAIN; menu_sel = MI_CART; }
		break;
	case MK_ENTER:
		if (!file_count) break;
		if (ISDIR(menu_sel)) {
			if (!strcmp(FNAME(menu_sel), "..")) { char *s = strrchr(cur_dir, '/'); if (s) *s = 0; }
			else if (is_card_name(FNAME(menu_sel))) strlcpy_(cur_dir, FNAME(menu_sel), sizeof(cur_dir));
			else { strlcat_(cur_dir, "/", sizeof(cur_dir)); strlcat_(cur_dir, FNAME(menu_sel), sizeof(cur_dir)); }
			win_start(0);
		}
		else {
			static char path[PATH_LEN];
			snprintf_(path, sizeof(path), "%s/%s", cur_dir, FNAME(menu_sel));
			draw_footer("Loading...", 0); osd_update();
			if (want_art) {
				menu_mode = M_OVL; menu_sel = OI_FILE;
				if (!overlay_set(path)) strlcpy_(status_msg, "Can't read this overlay", sizeof(status_msg));
			}
			else {
				menu_mode = M_MAIN; menu_sel = MI_CART;
				if (game_start(path)) { cfg_save(); menu_close(); }
			}
		}
		break;
	default:
		if (k > 0 && k < 0x100) { char l[2] = { (char)k, 0 }; win_start(l); }
		break;
	}
}

static __attribute__((noinline)) void menu_key(int k)
{
	int go = k == MK_ENTER;
	scroll_t = 0;
	if (menu_mode == M_FILES) { file_key(k); if (osd_visible()) draw_menu(); return; }
	if (menu_mode == M_CTRL && learning) {
		if (k == MK_ESC || k == MK_BACK) { learning = 0; input_pad_learn(0); }
		draw_menu();
		return;
	}
	if (menu_mode == M_KEYS && klearn) return;              // (the key comes by keys_poll)
	int n = items();
	if (k == MK_UP || k == MK_DOWN) {
		do menu_sel = (menu_sel + (k == MK_UP ? n - 1 : 1)) % n;
		while ((menu_mode == M_KEYS && menu_sel >= KI_A0 + kjobs() && menu_sel < KI_DEFAULT) ||
		       (menu_mode == M_VIDEO && menu_sel == VI_HDMI && vga_rgb()));
		if (menu_mode != M_MAIN) status_msg[0] = 0;
		draw_menu();
		return;
	}
	if (k == MK_ESC || k == MK_BACK || (go && menu_mode != M_MAIN && menu_sel == n - 1)) {
		if (menu_mode == M_MAIN) { menu_close(); return; }
		int p = parent();
		to_page(M_MAIN); menu_sel = p;
		draw_menu();
		return;
	}
	if (k != MK_LEFT && k != MK_RIGHT && !go) return;
	switch (menu_mode) {
	case M_MAIN:
		status_msg[0] = 0;
		if (menu_sel == MI_AUTO) { autoload = !autoload; cfg_save(); break; }
		if (k == MK_LEFT) break;
		switch (menu_sel) {
		case MI_CART:   open_files(0); break;
		case MI_NONE:   if (go) { draw_footer("Loading...", 0); osd_update(); if (game_start(0)) { cfg_save(); menu_close(); return; } } break;
		case MI_RESET:  if (go) { console_reset(); if (running) { menu_close(); return; } } break;
		case MI_MACH:   to_page(M_MACH); break;
		case MI_CTRL:   to_page(M_CTRL); break;
		case MI_KEYS:   to_page(M_KEYS); break;
		case MI_VIDEO:  to_page(M_VIDEO); if (vga_rgb()) menu_sel = VI_VGA; break;
		case MI_TUBE:   to_page(M_TUBE); break;
		case MI_OVL:    to_page(M_OVL); break;
		case MI_SOUND:  to_page(M_SOUND); break;
		case MI_EXIT:   if (go) { menu_close(); return; } break;
		}
		draw_menu();
		return;
	case M_MACH:
		switch (menu_sel) {
		case HI_BIOS:     if (bios_ok == 3) bios1 = !bios1; else strlcpy_(status_msg, "One BIOS only", sizeof(status_msg)); break;
		case HI_FAST:     fastboot = !fastboot; break;
		case HI_VOICE:    if (voice_ok) voice = !voice; break;
		case HI_VLEVEL:   turn_by(&voice_lvl, 3, k); break;
		case HI_AUTOSAVE: autosave = !autosave; break;
		case HI_SAVE:     if (go && running && sv_kind != SV_NONE) strlcpy_(status_msg, save_now() ? "Saved" : "Can't write the save", sizeof(status_msg)); break;
		case HI_PAUSE:    pause_menu = !pause_menu; break;
		}
		break;
	case M_CTRL:
		if (menu_sel == CI_MDPAD)      mdpad = !mdpad;
		else if (menu_sel == CI_SWAP)  joyswap = !joyswap;
		else if (menu_sel == CI_EASE)  ease = !ease;
		else if (menu_sel == CI_MOUSE) mouse = !mouse;
		else if (menu_sel < CI_DEFAULT) {
			int j = J_B1 + menu_sel - CI_JOB0;
			if (go) { learning = 1; input_pad_learn(1); }
			else if (k == MK_LEFT) for (int b = 0; b < 8; b++) if (job[b] == j) job[b] = J_NONE;
		}
		else if (go) memcpy(job, job_default, sizeof(job));
		break;
	case M_KEYS:
		if (menu_sel == KI_WHO) turn_by(&kwho, 3, k);
		else if (menu_sel < KI_DEFAULT) { if (go) { klearn = 1; input_learn_key(1); } }
		else if (go) { memcpy(keys, keys_default, sizeof(keys)); input_keymap(keys); }
		break;
	case M_VIDEO:
		switch (menu_sel) {
		case VI_HDMI: if (!vga_rgb()) hdmi720 = !hdmi720; break;
		case VI_VGA:  turn_by(&vga_mode, 3, k); break;
		case VI_TURN: turn_by(&turn, 3, k); break;
		case VI_HX: case VI_HY: case VI_RX: case VI_RY: {
			uint8_t *q = &pos[menu_sel - VI_HX];
			if (go) *q = 50; else if (k == MK_LEFT) { if (*q) (*q)--; } else if (*q < 100) (*q)++;
			break; }
		}
		break;
	case M_TUBE:
		switch (menu_sel) {
		case TI_BRIGHT: turn_by(&bright, 4, k); break;
		case TI_DARK:   turn_by(&dark, 4, k); break;
		case TI_GLOW:   turn_by(&glow, 4, k); break;
		case TI_TRAILS: turn_by(&trails, 4, k); break;
		case TI_COLOUR: turn_by(&colour, 7, k); break;
		}
		break;
	case M_OVL:
		switch (menu_sel) {
		case OI_FILE:
			if (go) { open_files(1); draw_menu(); return; }
			if (k == MK_LEFT) { draw_footer("Loading...", 0); osd_update(); overlay_find(); }
			break;
		case OI_ON:    ovl_on = !ovl_on; break;
		case OI_TINT:  turn_by(&ovl_tint, 4, k); break;
		case OI_LIGHT: turn_by(&ovl_light, 4, k); break;
		}
		break;
	case M_SOUND:
		if (menu_sel == SI_LOWPASS) turn_by(&lowpass, 3, k); else hdmi_audio = !hdmi_audio;
		break;
	}
	set_video(); core_write(); cfg_save();
	draw_menu();
}

// The menu with a joystick: directions move (repeating while held),
// fire 1 = Enter, fire 2 = back.  Either port.
static void joy_menu_poll(void)
{
	static uint32_t prev, t_next;
	uint32_t in = INPUTS, j = (in & 0x3F) | ((in >> 8) & 0x3F);
	uint32_t now = millis(), pressed = j & ~prev;
	prev = j;
	if (learning || input_pads_held()) return;
	if (pressed & 0x08) input_menu_push(MK_UP);
	if (pressed & 0x04) input_menu_push(MK_DOWN);
	if (pressed & 0x02) input_menu_push(MK_LEFT);
	if (pressed & 0x01) input_menu_push(MK_RIGHT);
	if (pressed & 0x10) input_menu_push(MK_ENTER);
	if (pressed & 0x20) input_menu_push(MK_ESC);
	if (pressed & 0x0F) t_next = now + 400;
	else if (((j & 0x0C) || ((j & 3) && menu_mode == M_VIDEO && menu_sel >= VI_HX && menu_sel <= VI_RY)) && (int32_t)(now - t_next) >= 0) {
		input_menu_push((j & 0x08) ? MK_UP : (j & 0x04) ? MK_DOWN : (j & 0x02) ? MK_LEFT : MK_RIGHT);
		t_next = now + 80;
	}
}

// the Keyboard page waits for a key: Esc gives up, Backspace leaves the job
// without one, any other key is the job's (and no other job's)
static void keys_poll(void)
{
	if (!klearn) return;
	int k = input_learnt_key();
	if (!k) return;
	klearn = 0;
	if (k != 0x076) {
		int i = kidx(menu_sel - KI_A0);
		if (k == 0x066 || k == 0x200) keys[i] = 0;
		else {
			for (int j = 0; j < KM_COUNT; j++) if (keys[j] == k) keys[j] = 0;
			keys[i] = k;
		}
		input_keymap(keys);
		cfg_save();
	}
	draw_menu();
}

// the Controls page waits for a pad button: it takes the job
static void learn_poll(void)
{
	if (!learning) return;
	int b = input_pad_learnt();
	if (b < 0) return;
	int j = J_B1 + menu_sel - CI_JOB0;
	for (int i = 0; i < 8; i++) if (job[i] == j) job[i] = J_NONE;   // (one button a job)
	job[b] = j;
	learning = 0;
	core_write(); cfg_save();
	draw_menu();
}

// ------------------------------------------------------------ main
static __attribute__((noinline)) void pick_home_card(void)
{
	FILINFO fi;
	int has0 = card_ok[0] && f_stat("0:/vectrex", &fi) == FR_OK;
	int has1 = card_ok[1] && f_stat("1:/vectrex", &fi) == FR_OK;
	home_card = (!has0 && has1) || (!card_ok[0] && card_ok[1]);
	f_chdrive(home_card ? "1:" : "0:");
}

int main(void)
{
	POST = 0x01;
	printf_("\n" VERSION "\n");
	CORE_CFG = 0;
	set_video();
	osd_show(0);
	input_init();

	for (int tries = 0; tries < 3 && !card_ok[0]; tries++) {
		card_ok[0] = f_mount(&fs[0], "0:", 1) == FR_OK;
		if (!card_ok[0]) delay_ms(200);
	}
	card_ok[1] = f_mount(&fs[1], "1:", 1) == FR_OK;
	for (int v = 2; v < FF_VOLUMES; v++) {
		int c = VolToPart[v].pd;
		if (!card_ok[c] || fs[c].volbase == 0) continue;
		char dn[3] = { '0' + v, ':', 0 };
		card_ok[v] = f_mount(&fs[v], dn, 1) == FR_OK;
		if (card_ok[v] && fs[v].volbase == fs[c].volbase) { f_unmount(dn); card_ok[v] = 0; }
	}
	sd_mounted = card_ok[0] | card_ok[1];
	pick_home_card();
	POST = sd_mounted ? 0x02 : 0x42;
	memcpy(keys, keys_default, sizeof(keys));
	if (sd_mounted) { next_cfg_load(); cfg_load(); }
	input_keymap(keys);
	set_video();
	core_write();

	if (sd_mounted) { bios_load(); speech_load(); }
	// (a card with no games yet starts with Mine Storm)
	int ok = sd_mounted && autoload && (game[0] ? game_start(game) || (bios_ok && game_start(0)) : game_start(0));
	if (!ok) menu_open();

	input_pads(1);
	for (;;) {
		input_poll();
		if ((osd_visible() || input_pads_held()) != joyoff_set) core_write();
		POST = 0x80 | ((millis() >> 9) & 0x3F);
		uint32_t mp;
		if (input_mouse_packet(&mp)) CORE_CFG6 = mp;
		if (input_take_menu_toggle()) { if (osd_visible()) menu_close(); else menu_open(); }
		if (input_take_reset()) console_reset();
		save_poll();
		if (osd_visible()) {
			joy_menu_poll();
			learn_poll();
			keys_poll();
			{   // the Controls page's live pad line
				static uint32_t jr;
				if (menu_mode == M_CTRL && JOY_RAW != jr) { jr = JOY_RAW; draw_menu(); }
				static uint32_t vt;                   // (the Picture page's redraws a second)
				if (menu_mode == M_VIDEO && millis() - vt >= 1000) { vt = millis(); draw_menu(); }
			}
			int k; while ((k = input_menu_key())) menu_key(k);
			static uint32_t scroll_next;
			if (scroll_on && osd_visible() && (int32_t)(millis() - scroll_next) >= 0) {
				scroll_next = millis() + 220;
				scroll_t++;
				draw_menu();
			}
		}
	}
}

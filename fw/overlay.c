// NEXTVectrex: reads a screen overlay (MiSTer's .art files) into the SRAM.
//
// An .art file ("VART") has the picture at four sizes, each with a palette
// (RGBA) and its rows packed: a row is its length in bits (16), then packets,
// lowest bit first: 0nnnnnnn n+1 colours, each written out; 10nnnnnn one
// colour n+1 times; 11nnnnnn n+1 places the same as the row above.  Rows start
// on 8-byte steps.
//
// The 916 x 720 one is used: its middle 540 columns are the tube's picture.
// Every second row and column of it goes to the SRAM, 270 x 360, as 4-bit
// alpha, red, green and blue (next/vx_mem.sv).
#include "lib.h"
#include "hw.h"
#include "games.h"
#include "overlay.h"

#define W    916
#define H    720
#define LEFT 188
#define row  (scratch)                      // the row's colours (their numbers), kept for the next
#define pal  ((uint16_t *)(scratch + 920))  // 256 colours, 4-4-4-4
#define buf  (scratch + 1432)
#define BUF  1024

static FIL *fp;
static uint32_t fpos;                       // the file's place, in bytes
static uint16_t bn, bp;                     // the buffer's bytes, and the place in it
static uint32_t bits;
static int      nbits, bad;

static uint8_t byte_(void)
{
	if (bp == bn) {
		UINT n;
		if (f_read(fp, buf, BUF, &n) != FR_OK || !n) { bad = 1; return 0; }
		bn = n; bp = 0;
	}
	fpos++;
	return buf[bp++];
}
static void to(uint32_t at) { f_lseek(fp, at); fpos = at; bn = bp = 0; }
static uint32_t get(int n)
{
	while (nbits < n) { bits |= (uint32_t)byte_() << nbits; nbits += 8; }
	uint32_t v = bits & ((1u << n) - 1);
	bits >>= n; nbits -= n;
	return v;
}
static uint32_t le(int n) { uint32_t v = 0; for (int i = 0; i < n; i++) v |= (uint32_t)byte_() << (i * 8); return v; }

int overlay_load(const char *path)
{
	static FIL f;
	fp = &f; bad = 0;
	if (f_open(&f, path, FA_READ) != FR_OK) return 0;
	to(0);
	uint32_t po = 0, yo = 0;
	int bpp = 0, planes, pe = 0;
	if (le(4) != 0x54524156) { f_close(&f); return 0; }             // "VART"
	le(3); planes = byte_();
	for (int i = 0; i < planes && i < 8 && !bpp && !bad; i++) {
		to(64 + 48 * i);
		uint32_t w = le(2), h = le(2);
		if (w != W || h != H) continue;
		le(2); bpp = byte_(); byte_();
		pe = le(2); le(2);
		po = le(4); le(4); yo = le(4);
	}
	if (bad || (bpp != 4 && bpp != 6 && bpp != 8) || pe > 256) { f_close(&f); return 0; }
	to(po);
	for (int i = 0; i < pe; i++) {
		uint32_t c = le(4);                                             // R, G, B, A
		uint16_t v = 0;
		for (int k = 0; k < 4; k++) {                                   // to 0-15, rounded: (x + 8) / 17
			uint32_t x = (((c >> (k * 8)) & 255) + 8) * 241 >> 12;
			v |= x << (k == 3 ? 12 : 8 - k * 4);
		}
		pal[i] = v;
	}
	to(yo);
	memset(row, 0, W);
	for (int y = 0; y < H && !bad; y++) {
		le(2);
		bits = 0; nbits = 0;
		for (int x = 0; x < W && !bad; ) {
			uint32_t c = get(8);
			int n = (c & (c & 0x80 ? 0x3F : 0x7F)) + 1;
			if (x + n > W) { bad = 1; break; }
			if (!(c & 0x80)) while (n--) row[x++] = get(bpp);
			else if (!(c & 0x40)) { uint8_t v = get(bpp); while (n--) row[x++] = v; }
			else x += n;
		}
		while ((fpos - yo) & 7) byte_();
		if (y & 1) continue;
		DL_ADDR = SRAM_OVL + (y >> 1) * 512;
		for (int x = LEFT; x < LEFT + 540; x += 2) DL_DATA = pal[row[x]];
	}
	while (DL_BUSY & 1) ;
	f_close(&f);
	return !bad;
}

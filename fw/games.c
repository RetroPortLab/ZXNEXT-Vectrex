// NEXTVectrex: what is known about cartridges: which have a save chip, and
// where the games without one keep their high score.  (The tables are
// MiSTer's vectrex_save_catalog.sv, Copyright (C) 2026 Videodr0me,
// GPL-2.0-or-later.)
#include "lib.h"
#include "games.h"

static const struct { uint16_t at; uint8_t kb; uint8_t kind; const char *title; } chips[] = {
	{ 0x8011, 64, EE_UNIO,    "VECTOR PILOT" },
	{ 0x8011, 64, EE_I2C,     "VECTOR PATROL" },
	{ 0x0011, 32, EE_DS2430A, "THRUST FOR VECTREX" },
	{ 0x0011, 32, EE_DS2431,  "KARL QUAPPE" },
	{ 0x0011, 32, EE_DS2431,  "RELEASE" },
	{ 0x0011, 32, EE_DS2431,  "ROCKS" },
	{ 0x0011, 32, EE_DS2431,  "PUCK! V0.53DS" },
};
// Vector Pilot has a version with the other chip, known by its driver
static const uint8_t pilot_i2c[8] = { 0xC6, 0x0E, 0xD7, 0x04, 0x0F, 0x05, 0xC6, 0x18 };

static const struct { uint32_t crc; uint16_t size; uint8_t kind; } scores[] = {
	{ 0x92709b11,  8192, SC_BIOS }, { 0xb2313487,  8192, SC_BIOS }, { 0x050bd949,  8192, SC_BIOS }, { 0xb7510971,  4096, SC_BIOS },
	{ 0xa2fa649b,  4096, SC_BIOS }, { 0xeafe2455,  4096, SC_BIOS }, { 0x0f11ce0c,  8192, SC_TEAM }, { 0xf1b1de78,  4096, SC_BIOS },
	{ 0x6c1afa52,  4096, SC_BIOS }, { 0x9dcfd5b7, 12288, SC_BIOS }, { 0x13a35c8a,  8192, SC_BIOS }, { 0xe61a7de3,  8192, SC_TEAM },
	{ 0x4bb13472,  4096, SC_BIOS }, { 0xda1ac0db,  8192, SC_BIOS }, { 0xafefa29c,  8192, SC_BIOS }, { 0xf5b3b374,  4096, SC_BIOS },
	{ 0xa7471784,  8192, SC_BIOS }, { 0xc10f37d8,  8192, SC_BIOS }, { 0x34a98132,  4096, SC_BIOS }, { 0x707c8ffe,  4096, SC_BIOS },
	{ 0x5c4611c8,  4096, SC_BIOS }, { 0x62a61843,  8192, SC_BIOS }, { 0x02f41733,  8192, SC_BIOS }, { 0xc9039623,  4096, SC_BIOS },
	{ 0x4de1f06b,  4096, SC_BIOS }, { 0x7967a8cb,  4096, SC_BIOS }, { 0x3768d8c3,  4096, SC_BIOS }, { 0xbb4791f1,  8192, SC_RACE },
	{ 0x521107c3,  8192, SC_BIOS }, { 0x2ee20103,  8192, SC_BIOS }, { 0xf2c6e043,  5649, SC_BIRD }, { 0xbcc8e15b, 24685, SC_AGON },
};

int game_score(uint32_t size, uint32_t crc)
{
	if (!size) return SC_BIOS;                  // Mine Storm, in the BIOS
	for (unsigned i = 0; i < sizeof(scores) / sizeof(scores[0]); i++)
		if (scores[i].size == size && scores[i].crc == crc) return scores[i].kind;
	return 0;
}

int game_eeprom(uint32_t size, uint8_t (*rd)(uint32_t))
{
	for (unsigned i = 0; i < sizeof(chips) / sizeof(chips[0]); i++) {
		uint32_t cap = chips[i].kb * 1024u, at = chips[i].at;
		if (size > cap || size <= cap / 2) continue;
		const char *t = chips[i].title;
		int n = 0;
		while (t[n] && (rd(at + n) & 0x7F) == (uint8_t)t[n]) n++;
		if (t[n]) continue;
		if (chips[i].kind == EE_UNIO) {
			int k = 0;
			while (k < 8 && rd(0x7EBF + k) == pilot_i2c[k]) k++;
			if (k == 8) return EE_I2C;
		}
		return chips[i].kind;
	}
	return 0;
}

uint32_t crc32_step(uint32_t c, uint8_t b)
{
	static const uint32_t t[16] = { 0, 0x1db71064, 0x3b6e20c8, 0x26d930ac, 0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
		0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c, 0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c };
	c ^= b;
	c = (c >> 4) ^ t[c & 15];
	return (c >> 4) ^ t[c & 15];
}

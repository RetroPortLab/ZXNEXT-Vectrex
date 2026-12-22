// The save devices' and score layouts' numbers (MiSTer's vectrex_save_catalog,
// Copyright (C) 2026 Videodr0me, GPL-2.0-or-later).  NEXTVectrex: the lists of
// games are in the firmware (fw/games.c), which knows the file it loads.
package vectrex_save_catalog;
	localparam logic [2:0] EE_NONE = 0, EE_UNIO = 1, EE_I2C = 2, EE_DS2430A = 3, EE_DS2431 = 4;
	localparam logic [2:0] SCORE_NONE = 0, SCORE_BIOS = 1, SCORE_TEAM = 2,
	                       SCORE_RACE = 3, SCORE_BIRD = 4, SCORE_AGON = 5;
endpackage

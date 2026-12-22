#ifndef GAMES_H
#define GAMES_H
#include <stdint.h>
enum { EE_NONE, EE_UNIO, EE_I2C, EE_DS2430A, EE_DS2431 };       // rtl/vectrex_save_catalog.sv
enum { SC_NONE, SC_BIOS, SC_TEAM, SC_RACE, SC_BIRD, SC_AGON };
int game_score(uint32_t size, uint32_t crc);                     // where its high score is, or 0
int game_eeprom(uint32_t size, uint8_t (*rd)(uint32_t));         // its save chip, or 0
uint32_t crc32_step(uint32_t c, uint8_t b);
#endif

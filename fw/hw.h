// NEXTVectrex control processor: hardware registers (see next/host_soc.v and
// next/vectrexnext_core.sv)
#ifndef HW_H
#define HW_H

#include <stdint.h>

#define REG(n) (*(volatile uint32_t *)(0x10000000u + ((n) << 2)))

#define HOST_CTRL   REG(0x00)   // bit2 OSD
#define HOST_UIO  1
#define HOST_FPGA 2
#define HOST_OSD  4
#define HOST_DATA   REG(0x01)   // write: an OSD byte/word
#define SPI_DATA    REG(0x02)   // write: send byte; read: [8] busy, [7:0] rx
#define SPI_CTRL    REG(0x03)   // [0] SD CS (1 = deselect), [1] card, [2] flash (CS, clock and MISO), [15:8] divider
#define PS2_KBD     REG(0x04)   // read: [8] valid, [7:0] byte (pops)
#define PS2_MOUSE   REG(0x05)
#define KEYB_LO     REG(0x06)   // Next membrane matrix bits 0..31
#define KEYB_HI     REG(0x07)   // bits 32..55
#define PS2_LINES   REG(0x0A)   // write [3:2] data low, [1:0] clk low; read [3:2] data, [1:0] clk
#define UART        REG(0x0B)   // write byte / read [0] busy
#define MISC        REG(0x0C)   // [1] 15 kHz RGB on VGA, [2] DVI (no HDMI audio), [7] reboot to the Next
#define INPUTS      REG(0x0D)   // [5:0] joy L, [13:8] joy R, [18:16] buttons
#define MS_TIMER    REG(0x0E)   // milliseconds since power-on
#define DL_ADDR     REG(0x0F)   // the SRAM: word address
#define DL_DATA     REG(0x10)   // the SRAM: a word there (the address steps)
#define DL_BUSY     REG(0x11)   // [0] a word written or read is still on its way
#define POST        REG(0x12)   // status code
#define SPI_BURST   REG(0x18)   // write: receive N bytes (0xFF out); read: next 32-bit word, first byte in [7:0]
#define JOY_RAW     REG(0x1A)   // [5:0] joy L, [10:6] L: Z Y X A Start, [16:11] joy R, [21:17] R: Z Y X A Start, [22] L Mode, [23] R Mode
#define VIDEO       REG(0x1B)   // [0] overlay, [2:1] its tint, [4:3] its printing, [14] 720p
#define CORE_CFG    REG(0x1C)
#define CORE_STAT   REG(0x1D)   // [7:0] counts the saves' changes, [8] busy, [15] paused
#define CORE_STAT2  REG(0x1E)   // [7:0] counts the game's redraws
#define CORE_STAT3  REG(0x28)   // [7:0] a high score's byte
#define CORE_CFG3   REG(0x2E)   // a high score's byte: [7:0] data, [8] write, [23:12] address, [24] turned over: do it
#define CORE_CFG4   REG(0x2F)   // the cartridge (CART_)
#define SPI_CRC     REG(0x1F)   // read: [0] the last burst (data + its 2 CRC bytes) failed CRC16
#define KEY         REG(0x20)   // [9] pressed, [8] E0, [7:0] PS/2 set 2 code
#define SRAM_RD     REG(0x2B)   // write: read the word at DL_ADDR; read: the word (the address steps)
#define CORE_CFG2   REG(0x2D)   // a job for each pad button, 4 bits each: B C Z Y X A Start Mode
#define CORE_CFG5   REG(0x30)   // the speech ROM's bytes: [7:0] data, [19:8] address, [20] write
#define CORE_CFG6   REG(0x31)   // the mouse's packets (MiSTer's ps2_mouse)
#define POS_CFG     REG(0x32)   // the picture's position, 7 bits each (two's complement): HDMI x, y, RGB x, y
#define KBJOY       REG(0x33)   // the keyboard's controls (0.9): [11:0] player 1, [23:12] player 2, as core_cfg2's joystick bits

#define BTN_DRIVE  (1u << 16)   // "Drive" / DivMMC button
#define BTN_NMI    (1u << 17)   // NMI / Multiface button
#define BTN_RESET  (1u << 18)

// core_cfg (next/vectrexnext_core.sv)
#define CC_RUN        (1u << 0)
#define CC_COLD       (1u << 1)
#define CC_BIOS1      (1u << 2)
#define CC_PAUSE      (1u << 3)
#define CC_VLEVEL(m)  ((uint32_t)(m) << 4)
#define CC_VOICE      (1u << 6)
#define CC_EASE       (1u << 7)
#define CC_MOUSE      (1u << 8)
#define CC_MDPAD      (1u << 11)
#define CC_JOYSWAP    (1u << 12)
#define CC_LOWPASS(m) ((uint32_t)(m) << 13)
#define CC_JOYOFF     (1u << 16)
#define CC_DARK(m)    ((uint32_t)(m) << 17)
#define CC_BRIGHT(m)  ((uint32_t)(m) << 19)
#define CC_TRAILS(m)  ((uint32_t)(m) << 21)
#define CC_GLOW(m)    ((uint32_t)(m) << 23)
#define CC_COLOUR(m)  ((uint32_t)(m) << 25)
#define CC_TURN(m)    ((uint32_t)(m) << 28)
// core_cfg4: the cartridge
#define CART_IN       (1u << 16)    // ([15:0] its address mask)
#define CART_FLASH    (1u << 17)
#define CART_CHIP(m)  ((uint32_t)(m) << 18)
#define CART_SCORE(m) ((uint32_t)(m) << 21)
#define CS_BUSY       (1u << 8)     // core_status: a flash or chip write is going on
// SRAM (word addresses: rtl/vx_cart.sv, next/vx_mem.sv)
#define SRAM_CART   0x000000u
#define SRAM_CHIP   0x018000u
#define SRAM_BIOS   0x020000u
#define SRAM_OVL    0x080000u
static inline uint32_t millis(void) { return MS_TIMER; }
void delay_ms(uint32_t ms);

#endif

# ZXNEXT-Vectrex

The GCE Vectrex, the console with its own vector screen, for the ZX Spectrum Next (KS3).

## What's new

- 0.5: with the picture turned for a screen stood on its side (Picture > Turned), the menu turns with it.
- 0.4: VecVoice's speech ROM now comes from your SD card, like the BIOS. It is no longer in the download.
- 0.3: the picture can be moved, on HDMI and on 15 kHz RGB. A picture of the Vectrex on the Next's cores screen.
- 0.1: the first version. Not yet tested on a Next.

## Installing

Copy the zip's folders to the root of your Next's SD card:
- `machines/vectrex/` holds the core (`core3.bit`, `core.cfg` and `core.nxi`).
- `vectrex/` is for the BIOS, your cartridges and the overlays.

Then choose **Vectrex** from the Next's cores menu.

## SD card files

| File | Where |
|---|---|
| The Vectrex's BIOS (8 KB) | `/vectrex/bios3.bin` (revision 3), and `/vectrex/bios1.bin` (revision 1) if you have it |
| VecVoice's speech ROM (4 KB), only for VecVoice games | `/vectrex/sp0256.bin` |
| Cartridges: `.vec`, `.bin`, `.gam`, `.rom` | `/vectrex`, or folders in it |
| Screen overlays: MiSTer's Vectrex `.art` files | `/vectrex/overlays`, or beside the game with the same name |

No ROMs are in this download. The core needs the BIOS to start. Mine Storm is built into it, so with no cartridge you get Mine Storm.

The speech ROM is the SP0256-AL2's in the expanded 4 KB form that MiSTer's Vectrex core uses, not the chip's own 2 KB. Without it everything else works, and VecVoice stays off.

The core keeps its settings in `/vectrex/nextvectrex.cfg` and the games' saves in `/vectrex/saves`.

**Overlays** are found by the game's name: `Star Castle.vec` uses `Star_Castle.art`. Spaces, dashes and anything in brackets don't matter. You can also pick one yourself on the **Overlay** page.

**Saves:** flash cartridges (Vectorblade, Telengard) and cartridges with a save chip (such as Vector Pilot, Vector Patrol, Thrust and Karl Quappe) are saved by themselves, a second or two after the game writes. The high score is also kept for Mine Storm and for most of the original games.

## Controls

Mega Drive pads are on by default. To use Atari-style sticks, turn **Controls > Mega Drive pads** off.

| Pad button | Vectrex |
|---|---|
| X | Button 1 |
| C | Button 2 |
| A | Button 3 |
| B | Button 4 (fire in most games) |
| Y | Half push: hold it and the stick only goes half way |
| Z, Start, Mode | nothing (give them a job on the Controls page) |

Player 1 is the right-hand joystick port by default (**Controls > Player 1** changes it).

To give an action a different button, open **Controls**, choose the action, press Enter, then press the pad button you want. **Default buttons** puts them all back.

**The stick:** the Vectrex's joystick is analogue. **Controls > Stick push** chooses whether the d-pad pushes it all the way at once, or eases it out and back for finer aiming.

**Mouse:** a PS/2 mouse moves player 1's stick directly, and the stick springs back when the mouse rests. The left mouse button is button 4, the right one button 2.

**Keyboard:** every key can be changed on the menu's **Keyboard** page. The keys to start with:

| Action | Player 1 | Player 2 |
|---|---|---|
| Up, down, left, right | Cursor keys | I, K, J, L |
| Buttons 1, 2, 3, 4 | A, S, D, F | 5, 6, 7, 8 |

| Key | Action |
|---|---|
| F2 | Reset |
| F3, or the Next's NMI button | Pause and unpause |

**Opening the menu:** press F12, the Next's Drive button, Extend + Enter, or Start + Z on a 6-button Mega Drive pad.

Holding the Next's Reset button for 2 seconds returns to the Next.

## The menu

- **Cartridge**: choose a game. **Mine Storm (no cartridge)** takes the game out.
- **Reset the console**: starts the game again.
- **Machine**: the BIOS revision; fast boot (skips the start-up screen); VecVoice speech on controller port 2, and its level; saving by itself, or now; and whether the game pauses while the menu is open.
- **Controls** and **Keyboard**: see above.
- **Picture**: HDMI as 720p (the default) or 480p; the VGA connector (31 kHz or 15 kHz RGB); and the picture turned left or right, for a screen stood on its side. The picture's position, -50 to +50 each way: HDMI (and 31 kHz VGA) left-right and up-down, and 15 kHz RGB left-right and up-down; Enter puts it back in the middle. In 15 kHz RGB the HDMI picture is black, with sound.
- **Tube**: brightness; the beam cut-off (which faint lines still show); the glow round the lines; how long moving lines leave a trail; and the tube's colour.
- **Overlay**: which one, on or off, how strongly it tints, and how bright its printing is.
- **Sound**: a low-pass filter; HDMI audio on or off.
- **At start**: start the last game, or this menu.

## Credits

- Core for the Next, with its vector frame buffer, glow and overlays: Tyke (Retro Port Lab).
- The Vectrex: MiSTer's core, by Dar (darfpga), Sorgelig, Alan Steremberg (alanswx) and Videodr0me. GPL.
- 6809: Greg Miller. 6522: Gideon Zweijtzer. AY sound: JT49 by Jose Tejada. SP0256 speech: Dar, after Joseph Zbiciak and Tim Lindner's work.
- The overlay file format and the lists of games that save: Videodr0me.
- Photo of the Vectrex on the cores screen: Evan-Amos (Wikimedia Commons).

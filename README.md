# First-Person Gate Array

A first-person shooter game built entirely from digital logic on a small FPGA board, with no
processor anywhere (no soft CPU, no microcontroller). The 3D renderer, monsters, game rules,
keyboard and mouse interface and the sound are all state machines and memories written in VHDL.

## What the game is

Fight your way through a textured 3D maze of thirteen rooms joined by halls and doors, each a
little harder than the last, collecting health, armor, ammo and weapons. The monsters see you,
chase you and shoot back: Grunts fire instant shots, Fiends throw fireballs you can dodge,
Brutes charge and bite, and the Boss waits in the pillared arena at the end. The exit switch
is in a small room behind a locked door in the arena, and the Boss carries its key: defeat the
Boss, then press the switch to finish. You start with a pistol and earn the other weapons:
the first Grunt you defeat drops the rifle (automatic fire) and the next one the shotgun.
Armor takes damage before health, and doors stay open once opened, so you can see which rooms
you have been through.

There is a status bar, a title screen, a red death screen (Space or fire to try again), a
screen that congratulates you at the end, and stereo sound effects and music.

## Hardware and main blocks

- **Board:** Digilent Cmod A7-35T (a Xilinx Artix-7 FPGA with 512 KB of external SRAM and 4 MB
  of flash).
- **Video:** 320x240 pixels, each drawn as a 2x2 block on a standard 640x480, 60 Hz VGA monitor
  through a Digilent Pmod VGA. Colors come from a 256-entry palette.
- **Input:** a PS/2 keyboard and a PS/2 mouse through two Digilent Pmod PS2 boards.
- **Sound:** stereo through a Digilent Pmod I2S2 to headphones or speakers.
- **Boot:** the design and all game data load from the board's flash at power-up, so no PC is
  needed.

The modules plug into a small custom carrier PCB (KiCad files in `pcb/`). Inside the FPGA, the
main blocks are:

| Block | What it does |
| --- | --- |
| Ray engine | Casts one ray per screen column through the tile map to find the walls |
| Column rasterizer | Draws each column: walls, floors, ceilings, lighting |
| Sprite engine | Draws monsters, items and fireballs, hidden correctly behind walls |
| Overlay | Weapon, crosshair, status bar and text screens |
| Game core | Player movement, collision, doors, monsters, weapons, pickups, the level |
| Frame renderer | Runs each frame through the engines above, in order |
| Display controller | Reads the finished frame from SRAM and sends it to the monitor |
| PS/2 host | Talks to the keyboard and mouse |
| Audio mixer | Mixes 8 sound effect voices and the music, streamed from flash, to the I2S DAC |
| SRAM and flash controllers | Shared memory access and loading game data at boot |

[Inside the design](#inside-the-design-power-up-to-picture) follows a frame through them.

## Controls

| Action | Keys |
| --- | --- |
| Move forward / back | W / S, or the up / down arrows |
| Strafe | A / D |
| Turn | Mouse, or the left / right arrows |
| Fire | Left click, or K (pistol and shotgun: once per press; rifle: hold) |
| Use (doors, switches) | Space |
| Run | Hold Shift |
| Duck | Hold C |
| Peek left / right | Hold Q / E |
| Weapons | 1 pistol, 2 shotgun, 3 rifle; right click or the wheel cycles |
| Pause | Esc |

## Inside the design: power-up to picture

### Power-up

1. One clock block turns the board's 12 MHz oscillator into a 100 MHz system clock (game,
   drawing, memory, sound) and a 25 MHz pixel clock (the monitor). The VGA, PS/2 and I2S outputs
   stay off until the carrier PCB's 3.3 V has been present for 10 ms.
2. The asset loader reads the game data from flash. It first checks a tag and an ID that must
   match the bitstream (game data built for a different design is refused, and the RGB LED
   turns blue). It then copies the sprite art into SRAM, the level's 64 x 64 tile map (walls,
   doors, the exit switch, floor and ceiling textures and heights, light levels) into on-chip
   memory, and the monsters, items and start position into the game core.
3. The PS/2 host starts the mouse (reset, wheel detection, reporting on) and listens to the
   keyboard, and the title screen comes up.

### One frame

The game steps exactly once per frame, 59.5 times a second, and every frame follows the same
path:

1. **Frame start.** Two framebuffers live in SRAM: the monitor shows the front one while the
   back one is drawn. Partway down the screen (line 115), the buffer manager starts the next
   frame, so drawing overlaps the rest of the current refresh.
2. **Input.** The keyboard and mouse state is frozen into a 40-bit snapshot: movement, turning
   (mouse motion plus arrow keys), fire, use, weapon choice and the other keys. The game only
   ever sees this snapshot, which is why a recorded run of snapshots replays exactly.
3. **Game step.** The game core, one large state machine, runs one step of the rules:
   - the player turns, moves and slides along walls, and opens doors or presses the switch
     with Use;
   - firing checks which monster sits at the center of the view (the shotgun checks 7 columns
     around it), using where the monsters were drawn in the previous frame, and damages the
     nearest one in front of the wall. The damage depends on the weapon and the distance
     (closer hits harder, the shotgun most of all);
   - every monster takes its turn: wake up on seeing the player or being shot, chase,
     attack, take pain, die and drop items, each state with its own timer and animation frame;
   - fireballs fly and hit, items are picked up, doors open (the locked one only once the Boss
     is defeated), and the level-end and death rules run;
   - every event with a sound (shots, doors, pickups, a monster seeing you, attacking, getting
     hurt or dying) issues a sound command, up to four per frame, with a volume from its
     distance and a stereo pan from where it is to the side.

   The step ends by handing the drawing blocks the camera, the open doors, a table of every
   visible object (position, animation frame, light) and the HUD values, and the sound commands
   to the audio mixer.
4. **Walls, floors and ceilings.** For each of the 320 screen columns, the ray engine walks a
   ray across the tile map cell by cell until it meets a wall (a door counts as a wall where it
   is still closed). One divider turns the distance into a height on screen, which splits the
   column into ceiling, wall and floor spans, with more spans where floor or ceiling heights
   change. The column rasterizer then fills each span with textured wall, floor or ceiling
   pixels, darkened with distance and by the cell's light level. Each column's wall depth is
   kept for the next pass.
5. **Objects.** The sprite engine projects every monster, item and fireball, draws them far to
   near, and skips any pixel that lies behind the wall in its column. It also records where each
   monster landed on screen, which the next frame's shots use.
6. **Overlay.** A small program of draw commands puts the weapon (bobbing as the player
   walks), the crosshair, the status bar with its numbers and the PAUSED box on top. On the
   title, death and end screens it draws the text pages instead.
   Pickups show as a gold flash of the whole screen, not as text.
7. **Swap.** When the frame is complete, the buffer manager swaps the two buffers at the next
   vertical blank, so the monitor never shows a half-drawn frame. A frame not finished by then
   is shown one refresh later, and a counter records it.

### On the monitor

In the 25 MHz pixel clock domain, the display controller fetches each 320-pixel line of the
front buffer from SRAM into a small line buffer and sends every pixel twice across and every
line twice down. A 256-entry palette turns each 8-bit pixel into an 18-bit color, the
whole-screen tint is applied (red when hurt, gold on pickups), and 2x2 dithering brings the
color down to the 4 bits per channel the Pmod VGA can show. This is the only place where the
two clocks meet.

### Sound

The audio mixer plays 8 sound effect voices and one music voice at once and hands a new stereo
sample to the I2S transmitter 48,828 times a second; the Pmod I2S2 turns it into sound. The
sounds and the music are 8-bit, 11,025 Hz recordings in flash; the mixer keeps the start of each
in a small on-chip RAM and streams the rest from flash as it plays. Each new sound takes a free
voice; when all eight are busy it replaces the least important one playing, or is dropped if it
matters no more than that one. Each voice is scaled by its volume and spread between left and
right by its pan, and the music plays quieter while more than four effects sound.

### Memory sharing

The SRAM has four ports, and an arbiter takes turns between them, one access every two clocks:
the display (always first, so the picture never breaks up), the drawing blocks' pixel writes,
the sprite art (written by the asset loader at boot, then read by the sprite engine), and the
debug port with the replay unit. The flash is shared too: the audio mixer's refills go first,
so the sound never runs dry, then the asset loader.

### Debugging

Over the board's USB serial link, the debug port reads and writes registers and memory, the
replay unit records or plays back the input snapshots together with a checksum of the game
state for every frame, and the live viewer streams the picture to a PC.

## How it was checked

A Python model of the whole game (`tools/model/`) is the reference. It generates the
textures, the level, the sounds and the music, and the "golden" frames, game states and audio
samples. Every block in the build has a self-checking testbench, and the ones that compute game,
picture or sound data match the model bit for bit. The largest test boots the complete design
from a simulated flash chip, plays a scripted session and listens to the I2S output.

To look at what the game draws, `tools/model/view_frames.py` saves frames as PNG images in
`build/preview/`: `session 60 300` renders frames 60 and 300 of the test session from the model,
and `file build/sim/tb_shooter_top_BOOT_ARTfalse_CHECK_FRAMES12_rtl_frames.txt` shows the
frames the system test read back from the simulated design (one file per run variant, saved
on every run).

## Software

- Vivado 2025.1, for synthesis, implementation, the bitstream and flash image, and the xsim
  simulator that runs the testbenches. The scripts look for it in `D:/Xilinx/2025.1`; set
  `VIVADO_BIN` for `scripts/run_sim.py` and edit the two UNISIM paths in `vhdl_ls.toml` if it
  is installed somewhere else.
- Python 3.9 or newer. The model, asset generators, flash image builder, style checkers and
  `scripts/run_sim.py` need only the standard library.
- `pyserial` and `pygame-ce` (`pip install -r requirements.txt`), needed only by the PC tools
  in `tools/uart/`. [uv](https://docs.astral.sh/uv/) can fetch them on the fly instead.
- Optional: VS Code with the VHDL LS extension (`hbohlin.vhdl-ls`) for navigation and live
  errors in the VHDL, set up by `vhdl_ls.toml` in the repository root.

## Project structure

| Folder | Contents |
| --- | --- |
| `rtl/` | The hardware design (VHDL), one block per file |
| `sim/` | Simulation testbenches and models of the SRAM, flash, keyboard, mouse, monitor and DAC |
| `constraints/` | Pin assignments and timing constraints for the board |
| `scripts/` | Build the bitstream and run the simulations |
| `tools/` | Python: game model, asset generators, flash image, style checks, PC tools |
| `assets/levels/` | Readable text picture of the level map, written by the model |
| `pcb/` | KiCad 10 carrier PCB: schematic, layout, Pmod socket footprints |
| `build/` | Everything generated (not kept in git) |

At the top level, `requirements.txt` lists the Python packages for the UART tools and
`vhdl_ls.toml` configures the VHDL language server.

### RTL files (`rtl/`)

Files marked *generated* are written by `tools/model/build_assets.py` (or the script named in
their header) and are not edited by hand.

- `top/`
  - `shooter_top.vhd`: top level of the game, connecting every block to the board pins.
  - `bringup_top.vhd`: second top level with test pages for checking the board, PCB and wiring.
  - `power_gate.vhd`: keeps the module outputs off until the PCB's 3.3 V has been on for 10 ms.
- `pkg/`
  - `hw_pkg.vhd`: board, clock and VGA timing constants, and the SRAM and flash memory map.
  - `game_pkg.vhd`: frame size, SRAM port numbers and the packed words passed between blocks.
  - `render_types_pkg.vhd`: bit layouts shared by the game core and the renderer.
  - `game_tables_pkg.vhd`: monster states and parameters, fireball speeds, animation frames and
    the game data ID (generated).
  - `render_pkg.vhd`: renderer constants, the sine, screen column and floor row tables
    (generated).
  - `map_init_pkg.vhd`: power-on contents of the tile map (generated).
  - `palette_pkg.vhd`: power-on contents of the palette (generated).
  - `text_pkg.vhd`: fixed on-screen text (generated).
- `clock/clock_reset.vhd`: 100 MHz system and 25 MHz pixel clocks from the 12 MHz oscillator,
  a phase-shifted 100 MHz clock that captures SRAM read data, and the resets.
- `common/`
  - `synchronizer.vhd`: flip-flop chain for a bit entering a clock domain.
  - `pulse_sync.vhd`: moves single-clock pulses from one clock domain to the other.
  - `reset_sync.vhd`: reset that asserts at once and releases in step with the clock.
  - `debounce.vhd`: cleans up the board's push buttons.
  - `sync_fifo.vhd`: general single-clock FIFO with valid/ready handshakes.
- `ps2/`
  - `ps2_rx.vhd`, `ps2_tx.vhd`: receive one frame from, and send one byte to, a PS/2 device.
  - `ps2_host.vhd`: both directions on one pair of open-drain lines.
  - `ps2_keyboard.vhd`: turns scan codes into held-key bits for the keys the game uses.
  - `ps2_mouse.vhd`: starts the mouse (wheel mode if it has a wheel) and collects its packets.
  - `input_snapshot.vhd`: freezes all input into the 40-bit word the game reads each frame.
  - `ps2_input.vhd`: wrapper for the whole keyboard and mouse path.
- `game/`
  - `game_core.vhd`: the game rules, one step per frame.
  - `asset_loader.vhd`: checks the game data in flash at boot and copies the art and level into
    place.
  - `core_crc.vhd`: CRC-32 of the game state each frame, for comparing runs with the model.
- `render/`
  - `frame_renderer.vhd`: runs the wall, sprite and overlay passes of each frame in order.
  - `render_top.vhd`: wall pass, joining the ray engine, the rasterizer and the depth buffer.
  - `ray_engine.vhd`: casts one ray per screen column through the tile map.
  - `divider.vhd`: sequential divider, one quotient bit per clock.
  - `column_rasterizer.vhd`: fills each column's wall, floor and ceiling pixels.
  - `sprite_engine.vhd`: draws monsters, items and fireballs, hidden behind nearer walls.
  - `sprite_fifo.vhd`: small pixel queue inside the sprite engine.
  - `overlay.vhd`: weapon, crosshair, status bar and the text screens.
  - `overlay_bcd.vhd`: binary to decimal digits for the status bar numbers.
  - `tile_map.vhd`: the 64 x 64 level map in block RAM.
  - `wall_rom.vhd`, `flat_rom.vhd`, `switch_rom.vhd`: wall, floor/ceiling and exit switch
    textures (generated).
  - `light_rom.vhd`: darker shade of each color for every light level (generated).
- `display/`
  - `vga_timing.vhd`: 640x480 at 60 Hz counters and sync pulses.
  - `buffer_manager.vhd`: chooses the front and back framebuffers and swaps them in blanking.
  - `line_fetcher.vhd`: copies each line of the front buffer out of SRAM.
  - `line_buffer.vhd`: dual-clock memory that hands each line to the pixel clock.
  - `palette_ram.vhd`: the 256-entry color palette.
  - `display_pixel.vhd`: palette lookup, screen tint and dithering at the pixel clock.
  - `display_controller.vhd`: wrapper for the whole display path.
  - `font_rom.vhd`: 8x8 character font (generated).
- `memory/`
  - `sram_controller.vhd`: pin-level read and write timing of the external SRAM.
  - `sram_arbiter.vhd`: shares the SRAM between four ports, the display first.
  - `sram_port_mux.vhd`: splits one arbiter port between two users.
- `flash/`
  - `flash_reader.vhd`: SPI reads from the configuration flash after boot.
  - `flash_arbiter.vhd`: shares the reader between the audio mixer (first) and the asset
    loader.
- `uart/uart_rx.vhd`, `uart/uart_tx.vhd`: serial receiver and transmitter for the USB link.
- `debug/`
  - `debug_port.vhd`: serial commands for registers and memory, and the live frame stream.
  - `replay_unit.vhd`: records or replays the input snapshots with a checksum per frame.
- `bringup/` (used only by `bringup_top`)
  - `text_painter.vhd`: draws the text test page.
  - `page_rom.vhd`: layout of the test page (generated by `tools/bringup/make_page.py`).
  - `sram_tester.vhd`: write and read-back test of the SRAM.
  - `flash_probe.vhd`: reads the flash ID and the game data header.
- `audio/`
  - `audio_mixer.vhd`: 8 sound effect voices and the music, streamed from flash and mixed.
  - `audio_ram.vhd`: the mixer's sample memory (the start of every sound and the play rings).
  - `i2s_tx.vhd`: serial audio out to the Pmod I2S2.
  - `tone_gen.vhd`: a 440 Hz test tone in place of the mixer (bring-up and debug).

## Instructions

Run every command from the repository root.

1. Install the software listed in [Software](#software).
2. Create the generated files, which the testbenches and the flash image both read:
   `python tools/model/build_assets.py` writes the art, the level, the ROM packages and the
   test data, and `python tools/flash_image/make_gamedata.py` packs the game data into
   `build/gamedata.bin`.
3. Optionally, run every testbench with `python scripts/run_sim.py` (the full-system test
   takes the longest).
4. Build the bitstream and the flash image with the script:
   `vivado -mode batch -source scripts/build.tcl -tclargs shooter_top` writes
   `build/shooter_top/shooter_top.bit` and `shooter_top.mcs` (bitstream and game data
   together). `bringup_top` (board and wiring test pages) builds the same way.

   Optionally, do the same build by hand in the Vivado window:

   1. Create a new RTL project for the part `xc7a35tcpg236-1`, inside `build/` (for example
      `build/vivado/`) so it stays out of git.
   2. Add Sources: Add Directories with `rtl/` (its subfolders are included), file type VHDL
      (not VHDL 2008), "Copy sources into project" unchecked; then add the constraints file
      `constraints/cmod_a7_shooter.xdc`. Set `shooter_top` (or `bringup_top`) as the top.
   3. In Settings, Implementation: Place Design directive ExtraTimingOpt, Post-Place Phys Opt
      Design enabled with directive AggressiveExplore, Route Design directive Explore. The
      default strategy misses timing by a few hundredths of a nanosecond.
   4. Run Synthesis, Run Implementation and Generate Bitstream. The bitstream is written to
      `<project>.runs/impl_1/shooter_top.bit`; Open Implemented Design shows the layout, and
      Report Timing Summary and Report Utilization show the results.
   5. Tools, Generate Memory Configuration File: format MCS, custom memory size 4 MB,
      interface SPIx4; load the bitstream at address 0x00000000 and, under Load data files,
      `build/gamedata.bin` at 0x00220000 (both direction up).

   Vivado shows a few reviewed messages and design checks as warnings that `build.tcl`
   lowers to INFO or waives (listed with the reasons near the top of the script); they are
   expected.
5. In the Vivado Hardware Manager, add the configuration memory device and program
   `shooter_top.mcs` into the board's flash. It holds both the design and the game data (art,
   level, sounds and music). Loading only the `.bit` keeps whatever game data the flash already
   had; the design checks that the two were built together and, if not, loads nothing and
   lights the RGB LED blue.
6. Plug the Cmod A7, the Pmod VGA, both Pmod PS2 boards, the Pmod I2S2 and the level shifter
   into the carrier PCB, add the jumper from the 3.3 V pin of Pmod JA to the PCB's 3V3 IN
   header, and connect the keyboard, the mouse, the monitor and headphones or speakers.
7. Power the board from a USB wall charger. The game boots from flash on its own in about a
   second.

Other commands while working on the design:

| Task | Command |
| --- | --- |
| Rerun only testbenches whose inputs changed | `python scripts/run_sim.py --changed` |
| Run some testbenches | `python scripts/run_sim.py tb_sram tb_ray_engine` |
| Check the code style | `python tools/style/check_vhdl_style.py` |
| Check the code structure | `python tools/style/check_vhdl_structure.py` |

## Watching the game without a monitor

`tools/uart/live_view.py` (or double-click `tools/uart/live_view.bat`) shows the game in a
window over the board's USB cable, like a second monitor. It finds the board by itself and
reconnects when the board is reset, reprogrammed or unplugged; close the window to stop it.
The board streams each new frame at 12 Mbaud, sending only the pixels that changed since the
frame before, run-length encoded, so the window keeps up with the game's 59.5 frames a second;
a whole new view while turning fast takes longer. The keyboard and mouse stay on the board.
`tools/uart/debug_uart.py` reads and writes registers and memory (`uv run
tools/uart/debug_uart.py auto status` lists the status words, `dump 0 out.png` saves a
framebuffer as an image).

## Art and sound

All textures, sprites, sounds and music are original, generated by `tools/model/`. No assets
from other games are used.

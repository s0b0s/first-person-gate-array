--------------------------------------------------------------------------
-- Company:        Johns Hopkins University Whiting School of Engineering
--                 Department of Electrical and Computer Engineering
-- Engineer:       Matthew Gordon
--
-- Create Date:    10/21/2026
-- Design Name:    2D Overlay
-- Module Name:    overlay
-- Project Name:   First-Person Gate Array
-- Target Devices: Digilent Cmod A7-35T, Artix-7 FPGAs
-- Tool versions:  Vivado 2025.1, VHDL-93
-- Description:    2D overlay, drawn last into the back buffer: status bar,
--                 crosshair, weapon, PAUSED box, debug counters, and the
--                 title, death and score pages (the text screens have no
--                 3D view under them). Bit-exact with draw_overlay() in
--                 tools/model/overlay.py.
--
--                 Each screen is a program of draw commands (PROG, chosen
--                 by the game flow: title, death, score, or the HUD while
--                 playing or paused) run in order, later ones overwriting
--                 earlier ones. Each command has a condition on the HUD
--                 word (always, paused, debug on). Commands:
--                   RECT  solid fill (backgrounds, bar, crosshair arms)
--                   TEXT  string ROM entry, 8x8 font, scale 1 or 2, lit
--                         pixels only, optionally centered
--                   BLIT  weapon art (frames 43..49) from SRAM scaled x2,
--                         texel 255 transparent
--                 HUD: weapon at x 96, y 88 + bob; crosshair 2 pixels
--                 thick, arms 3 long, around a 2 x 2 gap at columns
--                 159..160 and rows 119..120; status bar (rows 208..239)
--                 HEALTH, ARMOR, AMMO, WEAPON with equal gaps; PAUSED box
--                 at x 97 while paused; four debug counters while the
--                 HUD debug bit (F1) is set.
--                 String ROM: 19 strings of up to 40 characters. A run of
--                 one lowercase letter is a number field, right-aligned
--                 with leading spaces, like num() in the model. The 8
--                 fields (health, armor, ammo, weapon, debug counters 0..3)
--                 are converted to BCD at start (overlay_bcd, about 25
--                 clocks each).
--                 Pixels leave through one valid/ready output register,
--                 which drops off-screen pixels like the model's put().
--                 Clock domain: clk_i (system). Inputs must be stable from
--                 start_i until done_o, which pulses when the last pixel
--                 has been taken.
--
-- Dependencies:   VHDL-93, IEEE.std_logic_1164, IEEE.numeric_std, game_pkg,
--                 render_types_pkg, render_pkg, game_tables_pkg, hw_pkg,
--                 palette_pkg, text_pkg, font_rom, overlay_bcd
--
-- Revision:
-- Revision 0.01 - File Created
-- Revision 1.00 - First working version
-- Revision 1.02 - Character ROM output registered, pixel address
--                 by shift-add (full-design timing)
-- Revision 1.03 - Plain signals instead of records; one-process state machine;
--                 PROG entries are 64-bit command words (CMD_* fields)
-- Revision 1.04 - Rifle message; strings up to 39 characters; weapon frames
--                 51..57
-- Revision 1.05 - No health bonus message; weapon frames 50..56
-- Revision 1.06 - One level: no messages, minimap, automap, key squares,
--                 briefing or ending page; weapon frames 43..49
-- Additional Comments:
--                 None.
--------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.hw_pkg.all;
use work.game_pkg.all;
use work.render_types_pkg.all;
use work.render_pkg.all;
use work.game_tables_pkg.all;
use work.palette_pkg.all;
use work.text_pkg.all;

entity overlay is
	port(
		clk_i: in std_logic; -- System clock
		rst_i: in std_logic; -- Asynchronous reset, active high
		start_i: in std_logic; -- Pulse: draw the overlay
		buf_i: in std_logic; -- Framebuffer to draw into
		hud_i: in std_logic_vector(HUD_BITS - 1 downto 0); -- HUD word (render_types_pkg)
		debug_i: in std_logic_vector(4 * 24 - 1 downto 0); -- Debug counters 0..3
		m_req_o: out std_logic; -- SRAM arbiter master (weapon art reads)
		m_addr_o: out std_logic_vector(18 downto 0);
		m_gnt_i: in std_logic;
		m_rvalid_i: in std_logic;
		m_rdata_i: in std_logic_vector(7 downto 0);
		pix_valid_o: out std_logic; -- Pixel write port
		pix_ready_i: in std_logic;
		pix_data_o: out std_logic_vector(PIXW_BITS - 1 downto 0);
		busy_o: out std_logic; -- Drawing
		done_o: out std_logic -- Pulse: every pixel taken
	);
end overlay;

architecture arch of overlay is
	component font_rom is
		port(
			clk_i: in std_logic;
			char_i: in std_logic_vector(6 downto 0);
			row_i: in std_logic_vector(2 downto 0);
			bits_o: out std_logic_vector(7 downto 0)
		);
	end component;
	component overlay_bcd is
		port(
			clk_i: in std_logic;
			rst_i: in std_logic;
			start_i: in std_logic;
			value_i: in std_logic_vector(23 downto 0);
			done_o: out std_logic;
			digits_o: out std_logic_vector(31 downto 0)
		);
	end component;

	------------------------------------------------------------------
	-- Colors (tools/model/overlay.py)
	------------------------------------------------------------------
	-- 16 * ramp + shade: palette ramps of 16 shades, darkest first
	constant C_BAR: natural := 16 * 14 + 3;
	constant C_TITLE_BG: natural := 16 * 4 + 2;
	constant C_SCORE_BG: natural := 16 * 7 + 2;
	constant C_DEAD_BG: natural := 16 * 4 + 9; -- Blood red (red ramp, shade 9)

	------------------------------------------------------------------
	-- String ROM: 19 strings, 40 characters each (padded)
	------------------------------------------------------------------
	-- Placeholders (number fields): a health, b armor, c ammo, d weapon,
	-- e f g h debug counters 0..3
	constant STR_HEALTH: string := "HEALTH";
	constant STR_ARMOR: string := "ARMOR";
	constant STR_AMMO: string := "AMMO";
	constant STR_WEAPON: string := "WEAPON";
	constant STR_V_HEALTH: string := "aaa%";
	constant STR_V_ARMOR: string := "bbb%";
	constant STR_V_AMMO: string := "ccc";
	constant STR_V_WEAPON: string := "d";
	constant STR_DBG0: string := "RENDER  eeeeeee";
	constant STR_DBG1: string := "SRAM    fffffff";
	constant STR_DBG2: string := "LATE    ggggggg";
	constant STR_DBG3: string := "SPRITES hhhhhhh";

	constant STR_COUNT: natural := 19;
	constant STR_LEN: natural := 40;
	subtype str40_t is string(1 to STR_LEN);
	type str_table_t is array (0 to STR_COUNT - 1) of str40_t;
	type len_table_t is array (0 to STR_COUNT - 1) of natural;

	function pad(s: string) return str40_t is
		variable r: str40_t := (others => ' ');
	begin
		for i in 1 to s'length loop
			r(i) := s(s'low + i - 1);
		end loop;
		return r;
	end function;

	-- String numbers: 0 FIRST-PERSON, 1 GATE ARRAY, 2 PRESS, 3 CONGRATULATIONS, 4 YOU REACHED
	-- THE END, 5..8 status bar labels, 9..12 status bar values, 13 PAUSED, 14 YOU DIED,
	-- 15..18 debug counters
	constant STRS: str_table_t := (
		pad(TITLE_0), pad(TITLE_1), pad(PRESS), pad(WIN_0), pad(WIN_1),
		pad(STR_HEALTH), pad(STR_ARMOR), pad(STR_AMMO), pad(STR_WEAPON), pad(STR_V_HEALTH),
		pad(STR_V_ARMOR), pad(STR_V_AMMO), pad(STR_V_WEAPON), pad(PAUSED), pad(DIED),
		pad(STR_DBG0), pad(STR_DBG1), pad(STR_DBG2), pad(STR_DBG3)
	);
	constant LENS: len_table_t := (
		TITLE_0'length, TITLE_1'length, PRESS'length, WIN_0'length, WIN_1'length,
		STR_HEALTH'length, STR_ARMOR'length, STR_AMMO'length, STR_WEAPON'length,
		STR_V_HEALTH'length, STR_V_ARMOR'length, STR_V_AMMO'length, STR_V_WEAPON'length,
		PAUSED'length, DIED'length, STR_DBG0'length, STR_DBG1'length, STR_DBG2'length,
		STR_DBG3'length
	);

	-- Character ROM entries, 9 bits: bit 8 = 0: ASCII in 6:0; bit 8 = 1:
	-- number field in 4:0, digit position in 7:5 (0 = ones; the count of
	-- the same letter after it)
	type char_rom_t is array (0 to 2047) of std_logic_vector(8 downto 0);

	function build_char_rom return char_rom_t is
		variable rom: char_rom_t := (others => (others => '0'));
		variable c: character;
		variable run: natural;
		variable code: natural;
	begin
		for s in 0 to STR_COUNT - 1 loop
			for i in 1 to STR_LEN loop
				c := STRS(s)(i);
				code := character'pos(c);
				if ((c >= 'a') and (c <= 'h')) then
					-- Placeholder: its digit position is the number of the same letter after it
					run := 0;
					for j in i + 1 to STR_LEN loop
						exit when STRS(s)(j) /= c;
						run := run + 1;
					end loop;
					rom(s * STR_LEN + i - 1) := '1' & std_logic_vector(to_unsigned(run, 3)) &
						std_logic_vector(to_unsigned(code - character'pos('a'), 5));
				else
					rom(s * STR_LEN + i - 1) := "00" & std_logic_vector(to_unsigned(code, 7));
				end if;
			end loop;
		end loop;
		return rom;
	end function;

	constant CHAR_ROM: char_rom_t := build_char_rom;

	------------------------------------------------------------------
	-- Draw programs
	------------------------------------------------------------------
	constant OP_RECT: natural := 0;
	constant OP_TEXT: natural := 1;
	constant OP_BLIT: natural := 2;
	constant OP_END: natural := 3;
	constant C_ALWAYS: natural := 0;
	constant C_PAUSED: natural := 1;
	constant C_DEBUG: natural := 2;

	-- Command word fields
	constant CMD_BITS: natural := 64;
	constant CMD_OP_LO: natural := 0; -- 2:0 OP_*
	constant CMD_OP_HI: natural := 2;
	constant CMD_COND_LO: natural := 3; -- 5:3 condition C_*
	constant CMD_COND_HI: natural := 5;
	constant CMD_X_LO: natural := 6; -- 16:6 x, signed
	constant CMD_X_HI: natural := 16;
	constant CMD_Y_LO: natural := 17; -- 27:17 y, signed
	constant CMD_Y_HI: natural := 27;
	constant CMD_W_LO: natural := 28; -- 36:28 rect width
	constant CMD_W_HI: natural := 36;
	constant CMD_H_LO: natural := 37; -- 45:37 rect height
	constant CMD_H_HI: natural := 45;
	constant CMD_COLOR_LO: natural := 46; -- 53:46 palette index
	constant CMD_COLOR_HI: natural := 53;
	-- 55:54 unused (0)
	constant CMD_SCALE2: natural := 56; -- TEXT: scale 2 (else 1)
	constant CMD_CENTER: natural := 57; -- TEXT: centered (x ignored)
	constant CMD_STR_LO: natural := 58; -- 63:58 TEXT: string number
	constant CMD_STR_HI: natural := 63;

	subtype cmd_word_type is std_logic_vector(CMD_BITS - 1 downto 0);

	function cmd(op, cond, x, y, w, h, color, scale, center, str: integer) return cmd_word_type is
		variable word: cmd_word_type := (others => '0');
	begin
		word(CMD_OP_HI downto CMD_OP_LO) := std_logic_vector(to_unsigned(op, 3));
		word(CMD_COND_HI downto CMD_COND_LO) := std_logic_vector(to_unsigned(cond, 3));
		word(CMD_X_HI downto CMD_X_LO) := std_logic_vector(to_signed(x, 11));
		word(CMD_Y_HI downto CMD_Y_LO) := std_logic_vector(to_signed(y, 11));
		word(CMD_W_HI downto CMD_W_LO) := std_logic_vector(to_unsigned(w, 9));
		word(CMD_H_HI downto CMD_H_LO) := std_logic_vector(to_unsigned(h, 9));
		word(CMD_COLOR_HI downto CMD_COLOR_LO) := std_logic_vector(to_unsigned(color, 8));
		if (scale = 2) then
			word(CMD_SCALE2) := '1';
		end if;
		if (center = 1) then
			word(CMD_CENTER) := '1';
		end if;
		word(CMD_STR_HI downto CMD_STR_LO) := std_logic_vector(to_unsigned(str, 6));
		return word;
	end function;

	constant NOP: cmd_word_type := cmd(OP_END, C_ALWAYS, 0, 0, 0, 0, 0, 1, 0, 0);

	constant PROG_TITLE: natural := 0;
	constant PROG_SCORE: natural := 5;
	constant PROG_DEAD: natural := 10;
	constant PROG_HUD: natural := 13;
	type prog_type is array (0 to 63) of cmd_word_type;
	-- cmd(op, cond, x, y, w, h, color, scale, center, str)
	constant PROG: prog_type := (
		-- Title page
		0 => cmd(OP_RECT, C_ALWAYS, 0, 0, 320, 240, C_TITLE_BG, 1, 0, 0),
		1 => cmd(OP_TEXT, C_ALWAYS, 0, 60, 0, 0, COLOR_YELLOW, 2, 1, 0), -- FIRST-PERSON
		2 => cmd(OP_TEXT, C_ALWAYS, 0, 80, 0, 0, COLOR_YELLOW, 2, 1, 1), -- GATE ARRAY
		3 => cmd(OP_TEXT, C_ALWAYS, 0, 184, 0, 0, COLOR_WHITE, 1, 1, 2),
		4 => NOP,
		-- Score page: the end of the game
		5 => cmd(OP_RECT, C_ALWAYS, 0, 0, 320, 240, C_SCORE_BG, 1, 0, 0),
		6 => cmd(OP_TEXT, C_ALWAYS, 0, 30, 0, 0, COLOR_YELLOW, 2, 1, 3), -- CONGRATULATIONS
		7 => cmd(OP_TEXT, C_ALWAYS, 0, 56, 0, 0, COLOR_WHITE, 1, 1, 4),
		8 => cmd(OP_TEXT, C_ALWAYS, 0, 196, 0, 0, COLOR_LIGHT_GRAY, 1, 1, 2),
		9 => NOP,
		-- Death page: plain red
		10 => cmd(OP_RECT, C_ALWAYS, 0, 0, 320, 240, C_DEAD_BG, 1, 0, 0),
		11 => cmd(OP_TEXT, C_ALWAYS, 0, 116, 0, 0, COLOR_WHITE, 1, 1, 14),
		12 => NOP,
		-- HUD over the 3D view (playing, paused)
		13 => cmd(OP_BLIT, C_ALWAYS, 96, 88, 0, 0, 0, 1, 0, 0), -- Weapon at y + bob
		-- Crosshair: a plus 2 pixels thick around a 2 x 2 gap at columns 159..160 and
		-- rows 119..120, arms 3 long. The weapons are drawn x2, so their center line
		-- falls between columns 159 and 160; an even-width crosshair shares it (a
		-- 1-pixel one cannot), and the hitscan column 160 is inside it
		14 => cmd(OP_RECT, C_ALWAYS, 159, 116, 2, 3, COLOR_WHITE, 1, 0, 0),
		15 => cmd(OP_RECT, C_ALWAYS, 159, 121, 2, 3, COLOR_WHITE, 1, 0, 0),
		16 => cmd(OP_RECT, C_ALWAYS, 156, 119, 3, 2, COLOR_WHITE, 1, 0, 0),
		17 => cmd(OP_RECT, C_ALWAYS, 161, 119, 3, 2, COLOR_WHITE, 1, 0, 0),
		-- Status bar: four groups with equal gaps (23 or 24 pixels) between them and at the
		-- edges; each label and each value at its widest (100%, 200, 3) centered in its
		-- group, counting only lit columns (a glyph is 5 of its 8 columns)
		18 => cmd(OP_RECT, C_ALWAYS, 0, 208, 320, 32, C_BAR, 1, 0, 0),
		19 => cmd(OP_TEXT, C_ALWAYS, 29, 211, 0, 0, COLOR_LIGHT_GRAY, 1, 0, 5), -- HEALTH
		20 => cmd(OP_TEXT, C_ALWAYS, 115, 211, 0, 0, COLOR_LIGHT_GRAY, 1, 0, 6), -- ARMOR
		21 => cmd(OP_TEXT, C_ALWAYS, 193, 211, 0, 0, COLOR_LIGHT_GRAY, 1, 0, 7), -- AMMO
		22 => cmd(OP_TEXT, C_ALWAYS, 252, 211, 0, 0, COLOR_LIGHT_GRAY, 1, 0, 8), -- WEAPON
		23 => cmd(OP_TEXT, C_ALWAYS, 23, 221, 0, 0, COLOR_YELLOW, 2, 0, 9),
		24 => cmd(OP_TEXT, C_ALWAYS, 105, 221, 0, 0, COLOR_YELLOW, 2, 0, 10),
		25 => cmd(OP_TEXT, C_ALWAYS, 187, 221, 0, 0, COLOR_YELLOW, 2, 0, 11),
		26 => cmd(OP_TEXT, C_ALWAYS, 269, 221, 0, 0, COLOR_YELLOW, 2, 0, 12),
		-- PAUSED box (3 pixels left of center, like the word: its last glyph's blank
		-- columns), debug counters
		27 => cmd(OP_RECT, C_PAUSED, 97, 96, 120, 24, COLOR_BLACK, 1, 0, 0),
		28 => cmd(OP_TEXT, C_PAUSED, 0, 100, 0, 0, COLOR_WHITE, 2, 1, 13),
		29 => cmd(OP_TEXT, C_DEBUG, 4, 16, 0, 0, COLOR_LIGHT_CYAN, 1, 0, 15),
		30 => cmd(OP_TEXT, C_DEBUG, 4, 26, 0, 0, COLOR_LIGHT_CYAN, 1, 0, 16),
		31 => cmd(OP_TEXT, C_DEBUG, 4, 36, 0, 0, COLOR_LIGHT_CYAN, 1, 0, 17),
		32 => cmd(OP_TEXT, C_DEBUG, 4, 46, 0, 0, COLOR_LIGHT_CYAN, 1, 0, 18),
		others => NOP
	);

	------------------------------------------------------------------
	-- State
	------------------------------------------------------------------
	type overlay_state_type is (
		OVERLAY_IDLE, -- Wait for start_i
		OVERLAY_BCD_GO, -- Convert number field
		OVERLAY_BCD_WAIT,
		OVERLAY_FETCH, -- Read command pc, check its condition, dispatch
		OVERLAY_NEXT, -- Command finished
		OVERLAY_RECT, -- Fill rx, ry, rw x rh, then the next command
		OVERLAY_TXT_CHAR, -- Character ROM read
		OVERLAY_TXT_REG, -- ROM output register (timing: the BRAM read alone is 2.4 ns)
		OVERLAY_TXT_DEC, -- Character (or digit) known
		OVERLAY_TXT_FONT, -- Font ROM read of (ch, row)
		OVERLAY_TXT_BITS, -- Font row known
		OVERLAY_TXT_EMIT, -- Lit pixels of the row
		OVERLAY_BLIT_REQ, -- Ask the SRAM for one art texel
		OVERLAY_BLIT_WAIT, -- Wait for it
		OVERLAY_BLIT_EMIT, -- Its 2x2 pixels
		OVERLAY_BLIT_ADV, -- Next texel
		OVERLAY_FLUSH, -- Wait for the last pixel to leave
		OVERLAY_DONE
	);

	type digits_type is array (0 to 7) of std_logic_vector(31 downto 0);

	signal overlay_state: overlay_state_type := OVERLAY_IDLE;
	signal pc: natural range 0 to 63 := 0;
	signal field: natural range 0 to 7 := 0; -- Number field being converted
	signal digits: digits_type := (others => (others => '0'));
	-- Rect
	signal rx, ry: integer range -2048 to 2047 := 0;
	signal rw, rh: natural range 0 to 511 := 0;
	signal rc: natural range 0 to 255 := 0;
	signal i, j: natural range 0 to 511 := 0;
	-- Text
	signal caddr: natural range 0 to 2047 := 0;
	signal len: natural range 0 to 40 := 0;
	signal k: natural range 0 to 40 := 0;
	signal cx: integer range -2048 to 2047 := 0;
	signal ty: integer range -2048 to 2047 := 0;
	signal scale: natural range 1 to 2 := 1;
	signal tc: natural range 0 to 255 := 0;
	signal ch: std_logic_vector(6 downto 0) := (others => '0');
	signal row: natural range 0 to 7 := 0;
	signal bits: std_logic_vector(7 downto 0) := (others => '0'); -- Font row, or the blit texel
	signal b: natural range 0 to 7 := 0;
	signal dx, dy: natural range 0 to 1 := 0;
	-- Blit
	signal addr: unsigned(18 downto 0) := (others => '0');
	signal u, v: natural range 0 to 127 := 0;
	signal fw, fh: natural range 0 to 127 := 0;
	signal bx, by: integer range -2048 to 2047 := 0;
	signal d: natural range 0 to 3 := 0;
	signal done: std_logic := '0';

	-- HUD fields
	signal flow: natural range 0 to 7;
	signal wframe: natural range 0 to 255;
	signal bob: natural range 0 to 7;
	signal debug_on: std_logic;

	-- Current command (PROG(pc)) and what it selects
	signal cmd_word: cmd_word_type;
	signal cmd_op: natural range 0 to 7;
	signal cmd_cond: natural range 0 to 7;
	signal cmd_x, cmd_y: integer range -1024 to 1023;
	signal cmd_w, cmd_h: natural range 0 to 511;
	signal cmd_color: natural range 0 to 255;
	signal cmd_scale: natural range 1 to 2;
	signal cmd_str: natural range 0 to 63;
	signal cond_ok: std_logic; -- The command's condition holds
	signal str_sel: natural range 0 to STR_COUNT - 1; -- String the TEXT command prints
	signal text_len: natural range 0 to 40;
	signal wf: natural range 0 to FRAME_TABLE'high; -- Weapon frame

	-- Character decode: a literal, or a digit (or a leading space) of a number field
	signal dec_f: natural range 0 to 7;
	signal dec_pos: natural range 0 to 7;
	signal dec_dg: std_logic_vector(31 downto 0);
	signal dec_val: unsigned(3 downto 0);
	signal ndig: natural range 1 to 8;
	signal dec_ch: std_logic_vector(6 downto 0);

	-- ROM outputs
	signal char_q: std_logic_vector(8 downto 0) := (others => '0');
	signal char_r: std_logic_vector(8 downto 0) := (others => '0'); -- char_q one clock later
	signal font_bits: std_logic_vector(7 downto 0);
	signal font_row: std_logic_vector(2 downto 0); -- row as 3 bits
	signal bcd_start, bcd_done: std_logic;
	signal bcd_value: std_logic_vector(23 downto 0);
	signal bcd_digits: std_logic_vector(31 downto 0);

	-- Pixel output stage
	signal emit_req: std_logic;
	signal emit_ack: std_logic;
	signal ex, ey: integer range -4096 to 4095;
	signal ecolor: natural range 0 to 255;
	signal can_load: std_logic;
	signal pix_valid: std_logic := '0';
	signal pix_data: std_logic_vector(PIXW_BITS - 1 downto 0) := (others => '0');
begin
	flow <= to_integer(unsigned(hud_i(HUD_FLOW_HI downto HUD_FLOW_LO)));
	wframe <= to_integer(unsigned(hud_i(HUD_WFRAME_HI downto HUD_WFRAME_LO)));
	bob <= to_integer(unsigned(hud_i(HUD_BOB_HI downto HUD_BOB_LO)));
	debug_on <= hud_i(HUD_DEBUG);

	------------------------------------------------------------------
	-- Current command
	------------------------------------------------------------------
	cmd_word <= PROG(pc);
	cmd_op <= to_integer(unsigned(cmd_word(CMD_OP_HI downto CMD_OP_LO)));
	cmd_cond <= to_integer(unsigned(cmd_word(CMD_COND_HI downto CMD_COND_LO)));
	cmd_x <= to_integer(signed(cmd_word(CMD_X_HI downto CMD_X_LO)));
	cmd_y <= to_integer(signed(cmd_word(CMD_Y_HI downto CMD_Y_LO)));
	cmd_w <= to_integer(unsigned(cmd_word(CMD_W_HI downto CMD_W_LO)));
	cmd_h <= to_integer(unsigned(cmd_word(CMD_H_HI downto CMD_H_LO)));
	cmd_color <= to_integer(unsigned(cmd_word(CMD_COLOR_HI downto CMD_COLOR_LO)));
	cmd_scale <= 2 when (cmd_word(CMD_SCALE2) = '1') else 1;
	cmd_str <= to_integer(unsigned(cmd_word(CMD_STR_HI downto CMD_STR_LO)));

	-- A command is skipped when its condition on the HUD word fails
	cond_ok <= '0' when (((cmd_cond = C_PAUSED) and (flow /= 3)) or
		((cmd_cond = C_DEBUG) and (debug_on = '0'))) else '1';

	-- String of a TEXT command; numbers past the ROM read string 0
	str_sel <= 0 when (cmd_str > STR_COUNT - 1) else cmd_str;
	text_len <= LENS(str_sel);

	-- Guard: a weapon frame number past the table reads the pistol, the first of the
	-- seven weapon frames that end the table (art.py WEAPON_BASE)
	wf <= wframe when (wframe <= FRAME_TABLE'high) else FRAME_TABLE'high - 6;

	------------------------------------------------------------------
	-- Character decode, like num(v, width) in the model: char_r is a
	-- literal or digit dec_pos of field dec_f (leading zeros as spaces)
	------------------------------------------------------------------
	dec_f <= 7 when (unsigned(char_r(4 downto 0)) > 7) else to_integer(unsigned(char_r(4 downto 0)));
	dec_pos <= to_integer(unsigned(char_r(7 downto 5)));
	dec_dg <= digits(dec_f);
	dec_val <= unsigned(dec_dg(4 * dec_pos + 3 downto 4 * dec_pos));
	-- Significant digits: one past the highest nonzero digit (at least 1)
	ndig <= 8 when (dec_dg(31 downto 28) /= "0000") else
		7 when (dec_dg(27 downto 24) /= "0000") else
		6 when (dec_dg(23 downto 20) /= "0000") else
		5 when (dec_dg(19 downto 16) /= "0000") else
		4 when (dec_dg(15 downto 12) /= "0000") else
		3 when (dec_dg(11 downto 8) /= "0000") else
		2 when (dec_dg(7 downto 4) /= "0000") else
		1;
	-- Leading zeros are blanked
	dec_ch <= char_r(6 downto 0) when (char_r(8) = '0') else
		std_logic_vector(resize(dec_val, 7) + 16#30#) when ((dec_pos = 0) or (dec_pos < ndig)) else
		"0100000"; -- 16#30# = ASCII '0'; "0100000" = space

	------------------------------------------------------------------
	-- ROMs and helpers
	------------------------------------------------------------------
	process(clk_i)
	begin
		if rising_edge(clk_i) then
			char_q <= CHAR_ROM(caddr);
			-- Packs into the BRAM output register, so the decode starts from a fast flop
			char_r <= char_q;
		end if;
	end process;

	font_row <= std_logic_vector(to_unsigned(row, 3));

	fonts: font_rom
		port map (
			clk_i => clk_i,
			char_i => ch,
			row_i => font_row,
			bits_o => font_bits
		);

	-- Value of number field f (placeholder letter 'a' + f)
	with field select bcd_value <=
		std_logic_vector(resize(unsigned(hud_i(HUD_HEALTH_HI downto HUD_HEALTH_LO)), 24)) when 0,
		std_logic_vector(resize(unsigned(hud_i(HUD_ARMOR_HI downto HUD_ARMOR_LO)), 24)) when 1,
		std_logic_vector(resize(unsigned(hud_i(HUD_AMMO_HI downto HUD_AMMO_LO)), 24)) when 2,
		std_logic_vector(resize(unsigned(hud_i(HUD_WEAPON_HI downto HUD_WEAPON_LO)), 24)) when 3,
		debug_i(23 downto 0) when 4,
		debug_i(47 downto 24) when 5,
		debug_i(71 downto 48) when 6,
		debug_i(95 downto 72) when others;
	bcd_start <= '1' when (overlay_state = OVERLAY_BCD_GO) else '0';

	bcd: overlay_bcd
		port map (
			clk_i => clk_i,
			rst_i => rst_i,
			start_i => bcd_start,
			value_i => bcd_value,
			done_o => bcd_done,
			digits_o => bcd_digits
		);

	------------------------------------------------------------------
	-- Pixel being offered this cycle
	------------------------------------------------------------------
	process(overlay_state, rx, ry, i, j, rc, bits, b, cx, scale, dx, ty, row, dy, tc, bx, by, u, v, d)
	begin
		emit_req <= '0';
		ex <= 0;
		ey <= 0;
		ecolor <= 0;
		case overlay_state is
			when OVERLAY_RECT =>
				emit_req <= '1';
				ex <= rx + i;
				ey <= ry + j;
				ecolor <= rc;
			when OVERLAY_TXT_EMIT =>
				-- Font rows are MSB first: bit 7 is the leftmost pixel
				if (bits(7 - b) = '1') then
					emit_req <= '1';
				end if;
				ex <= cx + b * scale + dx;
				ey <= ty + row * scale + dy;
				ecolor <= tc;
			when OVERLAY_BLIT_EMIT =>
				emit_req <= '1';
				-- d = 0..3 walks the 2x2 block: bit 0 is the x offset, bit 1 the y offset
				ex <= bx + 2 * u + (d mod 2);
				ey <= by + 2 * v + (d / 2);
				ecolor <= to_integer(unsigned(bits));
			when others =>
				null;
		end case;
	end process;

	-- Output register loads when empty or being emptied
	can_load <= (not pix_valid) or pix_ready_i;
	emit_ack <= emit_req and can_load;

	-- Output register: off-screen pixels are accepted and dropped.
	-- y * 320 + x as (y << 8) + (y << 6) + x: a DSP multiply failed 100 MHz
	process(clk_i, rst_i)
	begin
		if (rst_i = '1') then
			pix_valid <= '0';
			pix_data <= (others => '0');
		elsif rising_edge(clk_i) then
			if (can_load = '1') then
				if ((emit_req = '1') and (ex >= 0) and (ex < 320) and (ey >= 0) and (ey < 240)) then
					pix_valid <= '1';
					pix_data <= buf_i & std_logic_vector(shift_left(to_unsigned(ey, 17), 8) +
						shift_left(to_unsigned(ey, 17), 6) + to_unsigned(ex, 17)) &
						std_logic_vector(to_unsigned(ecolor, 8));
				else
					pix_valid <= '0';
				end if;
			end if;
		end if;
	end process;

	------------------------------------------------------------------
	-- State machine
	------------------------------------------------------------------
	process(clk_i, rst_i)
	begin
		if (rst_i = '1') then
			overlay_state <= OVERLAY_IDLE;
			pc <= 0;
			field <= 0;
			digits <= (others => (others => '0'));
			rx <= 0;
			ry <= 0;
			rw <= 0;
			rh <= 0;
			rc <= 0;
			i <= 0;
			j <= 0;
			caddr <= 0;
			len <= 0;
			k <= 0;
			cx <= 0;
			ty <= 0;
			scale <= 1;
			tc <= 0;
			ch <= (others => '0');
			row <= 0;
			bits <= (others => '0');
			b <= 0;
			dx <= 0;
			dy <= 0;
			addr <= (others => '0');
			u <= 0;
			v <= 0;
			fw <= 0;
			fh <= 0;
			bx <= 0;
			by <= 0;
			d <= 0;
			done <= '0';
		elsif rising_edge(clk_i) then
			done <= '0';
			case overlay_state is
				when OVERLAY_IDLE =>
					if (start_i = '1') then
						field <= 0;
						overlay_state <= OVERLAY_BCD_GO;
					end if;

				when OVERLAY_BCD_GO =>
					overlay_state <= OVERLAY_BCD_WAIT;

				when OVERLAY_BCD_WAIT =>
					if (bcd_done = '1') then
						digits(field) <= bcd_digits;
						if (field = 7) then
							-- All 8 fields converted: pick the screen's program
							case flow is
								when 0 =>
									pc <= PROG_TITLE;
								when 4 =>
									pc <= PROG_DEAD;
								when 5 =>
									pc <= PROG_SCORE;
								when others =>
									pc <= PROG_HUD;
							end case;
							overlay_state <= OVERLAY_FETCH;
						else
							field <= field + 1;
							overlay_state <= OVERLAY_BCD_GO;
						end if;
					end if;

				when OVERLAY_FETCH =>
					if (cmd_op = OP_END) then
						overlay_state <= OVERLAY_FLUSH;
					elsif (cond_ok = '0') then
						pc <= pc + 1;
					else
						case cmd_op is
							when OP_RECT =>
								rx <= cmd_x;
								ry <= cmd_y;
								rw <= cmd_w;
								rh <= cmd_h;
								i <= 0;
								j <= 0;
								rc <= cmd_color;
								overlay_state <= OVERLAY_RECT;
							when OP_TEXT =>
								len <= text_len;
								caddr <= str_sel * STR_LEN;
								k <= 0;
								scale <= cmd_scale;
								tc <= cmd_color;
								ty <= cmd_y;
								if (cmd_word(CMD_CENTER) = '1') then
									-- (320 - len * 8 * scale) // 2 (model's text_center); the
									-- shift rounds down like Python's //, "/ 2" would not
									cx <= to_integer(shift_right(to_signed(320 - text_len * 8 * cmd_scale, 12), 1));
								else
									cx <= cmd_x;
								end if;
								overlay_state <= OVERLAY_TXT_CHAR;
							when OP_BLIT =>
								addr <= to_unsigned(ART_BASE + FRAME_TABLE(wf)(0), 19);
								fw <= FRAME_TABLE(wf)(1);
								fh <= FRAME_TABLE(wf)(2);
								u <= 0;
								v <= 0;
								bx <= cmd_x;
								by <= cmd_y + bob;
								overlay_state <= OVERLAY_BLIT_REQ;
							when others =>
								overlay_state <= OVERLAY_FLUSH;
						end case;
					end if;

				when OVERLAY_NEXT =>
					pc <= pc + 1;
					overlay_state <= OVERLAY_FETCH;

				when OVERLAY_RECT =>
					-- Row by row: i steps across, j down
					if (emit_ack = '1') then
						if (i = rw - 1) then
							i <= 0;
							if (j = rh - 1) then
								j <= 0;
								overlay_state <= OVERLAY_NEXT;
							else
								j <= j + 1;
							end if;
						else
							i <= i + 1;
						end if;
					end if;

				-- Text: one character at a time, one font row at a time
				when OVERLAY_TXT_CHAR =>
					overlay_state <= OVERLAY_TXT_REG;

				when OVERLAY_TXT_REG =>
					overlay_state <= OVERLAY_TXT_DEC;

				when OVERLAY_TXT_DEC =>
					ch <= dec_ch;
					row <= 0;
					if (dec_ch = "0100000") then
						-- A space has no lit pixels: go straight to the last bit
						row <= 7;
						b <= 7;
						bits <= (others => '0');
						overlay_state <= OVERLAY_TXT_EMIT;
					else
						overlay_state <= OVERLAY_TXT_FONT;
					end if;

				when OVERLAY_TXT_FONT =>
					overlay_state <= OVERLAY_TXT_BITS;

				when OVERLAY_TXT_BITS =>
					bits <= font_bits;
					b <= 0;
					dx <= 0;
					dy <= 0;
					overlay_state <= OVERLAY_TXT_EMIT;

				when OVERLAY_TXT_EMIT =>
					if ((bits(7 - b) = '0') or (emit_ack = '1')) then
						-- Next scale step, next bit, next row, next character
						if ((bits(7 - b) = '1') and (dx /= scale - 1)) then
							dx <= dx + 1;
						elsif ((bits(7 - b) = '1') and (dy /= scale - 1)) then
							dx <= 0;
							dy <= dy + 1;
						else
							dx <= 0;
							dy <= 0;
							if (b /= 7) then
								b <= b + 1;
							elsif (row /= 7) then
								row <= row + 1;
								overlay_state <= OVERLAY_TXT_FONT;
							elsif (k = len - 1) then
								overlay_state <= OVERLAY_NEXT;
							else
								k <= k + 1;
								caddr <= caddr + 1;
								cx <= cx + 8 * scale;
								overlay_state <= OVERLAY_TXT_CHAR;
							end if;
						end if;
					end if;

				-- Weapon blit: texel by texel, column-major, 2x2 pixels each
				when OVERLAY_BLIT_REQ =>
					if (m_gnt_i = '1') then
						overlay_state <= OVERLAY_BLIT_WAIT;
					end if;

				when OVERLAY_BLIT_WAIT =>
					if (m_rvalid_i = '1') then
						bits <= m_rdata_i;
						d <= 0;
						if (m_rdata_i = x"FF") then -- Texel 255 is transparent
							overlay_state <= OVERLAY_BLIT_ADV;
						else
							overlay_state <= OVERLAY_BLIT_EMIT;
						end if;
					end if;

				when OVERLAY_BLIT_EMIT =>
					if (emit_ack = '1') then
						if (d = 3) then
							overlay_state <= OVERLAY_BLIT_ADV;
						else
							d <= d + 1;
						end if;
					end if;

				when OVERLAY_BLIT_ADV =>
					addr <= addr + 1;
					overlay_state <= OVERLAY_BLIT_REQ;
					if (v = fh - 1) then
						v <= 0;
						if (u = fw - 1) then
							overlay_state <= OVERLAY_NEXT;
						else
							u <= u + 1;
						end if;
					else
						v <= v + 1;
					end if;

				when OVERLAY_FLUSH =>
					if (pix_valid = '0') then
						overlay_state <= OVERLAY_DONE;
					end if;

				when OVERLAY_DONE =>
					done <= '1';
					overlay_state <= OVERLAY_IDLE;

				when others =>
					null;
			end case;
		end if;
	end process;

	m_req_o <= '1' when (overlay_state = OVERLAY_BLIT_REQ) else '0';
	m_addr_o <= std_logic_vector(addr);
	pix_valid_o <= pix_valid;
	pix_data_o <= pix_data;
	busy_o <= '0' when (overlay_state = OVERLAY_IDLE) else '1';
	done_o <= done;
end arch;

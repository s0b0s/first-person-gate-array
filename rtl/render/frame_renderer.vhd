--------------------------------------------------------------------------
-- Company:        Johns Hopkins University Whiting School of Engineering
--                 Department of Electrical and Computer Engineering
-- Engineer:       Matthew Gordon
--
-- Create Date:    10/21/2026
-- Design Name:    Frame Renderer
-- Module Name:    frame_renderer
-- Project Name:   First-Person Gate Array
-- Target Devices: Digilent Cmod A7-35T, Artix-7 FPGAs
-- Tool versions:  Vivado 2025.1, VHDL-93
-- Description:    Renders one frame into the back buffer, in the order of
--                 tools/model/frame.py:
--                   1. walls, floors, ceilings (render_top), writing the
--                      z-buffer
--                   2. sprites, far to near (sprite_engine)
--                   3. 2D overlay (overlay)
--                 Text screens (title, death, score) run only the overlay.
--                 Shared by phase: pixel write port, SRAM art reads
--                 (master 1), z-buffer read (sprites, else game core
--                 hitscan); tile map port B belongs to the wall pass.
--                 Clip lists go straight from render_top to the sprite
--                 engine, their only reader.
--                 Frame inputs must be stable from start_i to done_o.
--                 Clock domain: clk_i (system).
--
-- Dependencies:   VHDL-93, IEEE.std_logic_1164, IEEE.numeric_std,
--                 render_types_pkg, game_pkg, render_top, sprite_engine,
--                 overlay
--
-- Revision:
-- Revision 0.01 - File Created
-- Revision 1.00 - First working version
-- Revision 1.20 - Heights: clip lists to the sprite engine
-- Revision 1.30 - One level: no minimap seen bits or light effects
-- Additional Comments:
--                 None.
--------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.game_pkg.all;
use work.render_types_pkg.all;

entity frame_renderer is
	port(
		clk_i: in std_logic; -- System clock
		rst_i: in std_logic; -- Asynchronous reset, active high
		start_i: in std_logic; -- Pulse: render one frame
		cam_x_i: in std_logic_vector(POS_BITS - 1 downto 0); -- Camera (with peek), Q6.16
		cam_y_i: in std_logic_vector(POS_BITS - 1 downto 0);
		angle_i: in std_logic_vector(ANGLE_BITS - 1 downto 0);
		eye_i: in std_logic_vector(EYE_BITS - 1 downto 0);
		doors_i: in std_logic_vector(DOORS_BITS - 1 downto 0);
		hud_i: in std_logic_vector(HUD_BITS - 1 downto 0);
		debug_i: in std_logic_vector(4 * 24 - 1 downto 0); -- F1 overlay counters
		buf_i: in std_logic; -- Framebuffer to draw
		-- Sprite table (game core), 1-clock read
		spr_addr_o: out std_logic_vector(4 downto 0);
		spr_data_i: in std_logic_vector(SPR_BITS - 1 downto 0);
		spr_count_i: in std_logic_vector(5 downto 0);
		-- Hitscan inputs for the game core (last frame), 1-clock reads
		gz_addr_i: in std_logic_vector(8 downto 0);
		gz_data_o: out std_logic_vector(15 downto 0);
		span_raddr_i: in std_logic_vector(4 downto 0);
		span_rdata_o: out std_logic_vector(SPAN_BITS - 1 downto 0);
		span_count_o: out std_logic_vector(5 downto 0);
		-- Tile map: port A (ray engine) and port B while rendering
		map_a_addr_o: out std_logic_vector(11 downto 0);
		map_a_data_i: in std_logic_vector(23 downto 0);
		map_b_addr_o: out std_logic_vector(11 downto 0);
		map_b_data_i: in std_logic_vector(23 downto 0);
		-- SRAM art reads (arbiter master 1)
		m_req_o: out std_logic;
		m_addr_o: out std_logic_vector(18 downto 0);
		m_gnt_i: in std_logic;
		m_rvalid_i: in std_logic;
		m_rdata_i: in std_logic_vector(7 downto 0);
		-- Pixel write port
		pix_valid_o: out std_logic;
		pix_ready_i: in std_logic;
		pix_data_o: out std_logic_vector(PIXW_BITS - 1 downto 0);
		busy_o: out std_logic; -- Frame in progress
		done_o: out std_logic; -- Pulse: every pixel handed to the pixel port
		cycles_o: out std_logic_vector(23 downto 0) -- Clocks the last frame took
	);
end frame_renderer;

architecture arch of frame_renderer is
	component render_top is
		port(
			clk_i: in std_logic;
			rst_i: in std_logic;
			start_i: in std_logic;
			pos_x_i: in std_logic_vector(POS_BITS - 1 downto 0);
			pos_y_i: in std_logic_vector(POS_BITS - 1 downto 0);
			angle_i: in std_logic_vector(ANGLE_BITS - 1 downto 0);
			eye_i: in std_logic_vector(EYE_BITS - 1 downto 0);
			doors_i: in std_logic_vector(DOORS_BITS - 1 downto 0);
			buf_i: in std_logic;
			map_a_addr_o: out std_logic_vector(11 downto 0);
			map_a_data_i: in std_logic_vector(23 downto 0);
			map_b_addr_o: out std_logic_vector(11 downto 0);
			map_b_data_i: in std_logic_vector(23 downto 0);
			pix_valid_o: out std_logic;
			pix_ready_i: in std_logic;
			pix_data_o: out std_logic_vector(PIXW_BITS - 1 downto 0);
			zbuf_addr_i: in std_logic_vector(8 downto 0);
			zbuf_data_o: out std_logic_vector(15 downto 0);
			clip_raddr_i: in std_logic_vector(12 downto 0);
			clip_rdata_o: out std_logic_vector(CLIP_BITS - 1 downto 0);
			ccount_raddr_i: in std_logic_vector(8 downto 0);
			ccount_rdata_o: out std_logic_vector(4 downto 0);
			done_o: out std_logic
		);
	end component;
	component sprite_engine is
		port(
			clk_i: in std_logic;
			rst_i: in std_logic;
			start_i: in std_logic;
			cam_x_i: in std_logic_vector(POS_BITS - 1 downto 0);
			cam_y_i: in std_logic_vector(POS_BITS - 1 downto 0);
			angle_i: in std_logic_vector(ANGLE_BITS - 1 downto 0);
			eye_i: in std_logic_vector(EYE_BITS - 1 downto 0);
			buf_i: in std_logic;
			spr_addr_o: out std_logic_vector(4 downto 0);
			spr_data_i: in std_logic_vector(SPR_BITS - 1 downto 0);
			spr_count_i: in std_logic_vector(5 downto 0);
			zwall_addr_o: out std_logic_vector(8 downto 0);
			zwall_data_i: in std_logic_vector(15 downto 0);
			m_req_o: out std_logic;
			m_addr_o: out std_logic_vector(18 downto 0);
			m_gnt_i: in std_logic;
			m_rvalid_i: in std_logic;
			m_rdata_i: in std_logic_vector(7 downto 0);
			pix_valid_o: out std_logic;
			pix_ready_i: in std_logic;
			pix_data_o: out std_logic_vector(PIXW_BITS - 1 downto 0);
			span_raddr_i: in std_logic_vector(4 downto 0);
			span_rdata_o: out std_logic_vector(SPAN_BITS - 1 downto 0);
			span_count_o: out std_logic_vector(5 downto 0);
			busy_o: out std_logic;
			done_o: out std_logic;
			pixels_o: out std_logic_vector(15 downto 0);
			clip_addr_o: out std_logic_vector(12 downto 0);
			clip_data_i: in std_logic_vector(CLIP_BITS - 1 downto 0);
			ccount_addr_o: out std_logic_vector(8 downto 0);
			ccount_data_i: in std_logic_vector(4 downto 0)
		);
	end component;
	component overlay is
		port(
			clk_i: in std_logic;
			rst_i: in std_logic;
			start_i: in std_logic;
			buf_i: in std_logic;
			hud_i: in std_logic_vector(HUD_BITS - 1 downto 0);
			debug_i: in std_logic_vector(4 * 24 - 1 downto 0);
			m_req_o: out std_logic;
			m_addr_o: out std_logic_vector(18 downto 0);
			m_gnt_i: in std_logic;
			m_rvalid_i: in std_logic;
			m_rdata_i: in std_logic_vector(7 downto 0);
			pix_valid_o: out std_logic;
			pix_ready_i: in std_logic;
			pix_data_o: out std_logic_vector(PIXW_BITS - 1 downto 0);
			busy_o: out std_logic;
			done_o: out std_logic
		);
	end component;

	-- Phases of one frame
	type phase_t is (P_IDLE, P_WALLS, P_SPRITES, P_OVERLAY);
	signal phase: phase_t := P_IDLE;
	signal walls_start, sprites_start, overlay_start: std_logic := '0';
	signal walls_done, sprites_done, overlay_done: std_logic;
	signal done: std_logic := '0';
	signal count: unsigned(23 downto 0) := (others => '0');
	signal cycles: unsigned(23 downto 0) := (others => '0');
	signal text_screen: std_logic;

	-- Engine ports
	signal w_pix_valid, s_pix_valid, o_pix_valid: std_logic;
	signal w_pix_data, s_pix_data, o_pix_data: std_logic_vector(PIXW_BITS - 1 downto 0);
	signal s_req, o_req: std_logic;
	signal s_addr, o_addr: std_logic_vector(18 downto 0);
	signal s_zaddr: std_logic_vector(8 downto 0);
	signal zaddr: std_logic_vector(8 downto 0);
	signal zdata: std_logic_vector(15 downto 0);
	signal clip_addr: std_logic_vector(12 downto 0);
	signal clip_data: std_logic_vector(CLIP_BITS - 1 downto 0);
	signal ccount_addr: std_logic_vector(8 downto 0);
	signal ccount_data: std_logic_vector(4 downto 0);
begin
	-- Text screens (flow 0 title, 4 death, 5 score; frame.TEXT_FLOWS) skip the 3D view
	process(hud_i)
		variable f: natural range 0 to 7;
	begin
		f := to_integer(unsigned(hud_i(HUD_FLOW_HI downto HUD_FLOW_LO)));
		if ((f = 0) or (f = 4) or (f = 5)) then
			text_screen <= '1';
		else
			text_screen <= '0';
		end if;
	end process;

	------------------------------------------------------------------
	-- Phase sequencer
	------------------------------------------------------------------
	process(clk_i, rst_i)
	begin
		if (rst_i = '1') then
			phase <= P_IDLE;
			walls_start <= '0';
			sprites_start <= '0';
			overlay_start <= '0';
			done <= '0';
			count <= (others => '0');
			cycles <= (others => '0');
		elsif rising_edge(clk_i) then
			walls_start <= '0';
			sprites_start <= '0';
			overlay_start <= '0';
			done <= '0';
			-- Frame time counter: runs only while drawing, saturates at 2^24 - 1
			if (phase /= P_IDLE) and (count /= x"FFFFFF") then
				count <= count + 1;
			end if;
			case phase is
				when P_IDLE =>
					if (start_i = '1') then
						count <= (others => '0');
						if (text_screen = '1') then
							overlay_start <= '1';
							phase <= P_OVERLAY;
						else
							walls_start <= '1';
							phase <= P_WALLS;
						end if;
					end if;
				when P_WALLS =>
					if (walls_done = '1') then
						sprites_start <= '1';
						phase <= P_SPRITES;
					end if;
				when P_SPRITES =>
					if (sprites_done = '1') then
						overlay_start <= '1';
						phase <= P_OVERLAY;
					end if;
				when P_OVERLAY =>
					if (overlay_done = '1') then
						done <= '1';
						cycles <= count + 1; -- + 1 includes this last clock
						phase <= P_IDLE;
					end if;
			end case;
		end if;
	end process;

	------------------------------------------------------------------
	-- Engines
	------------------------------------------------------------------
	walls: render_top
		port map (
			clk_i => clk_i,
			rst_i => rst_i,
			start_i => walls_start,
			pos_x_i => cam_x_i,
			pos_y_i => cam_y_i,
			angle_i => angle_i,
			eye_i => eye_i,
			doors_i => doors_i,
			buf_i => buf_i,
			map_a_addr_o => map_a_addr_o,
			map_a_data_i => map_a_data_i,
			map_b_addr_o => map_b_addr_o,
			map_b_data_i => map_b_data_i,
			pix_valid_o => w_pix_valid,
			pix_ready_i => pix_ready_i,
			pix_data_o => w_pix_data,
			zbuf_addr_i => zaddr,
			zbuf_data_o => zdata,
			clip_raddr_i => clip_addr,
			clip_rdata_o => clip_data,
			ccount_raddr_i => ccount_addr,
			ccount_rdata_o => ccount_data,
			done_o => walls_done
		);

	sprites: sprite_engine
		port map (
			clk_i => clk_i,
			rst_i => rst_i,
			start_i => sprites_start,
			cam_x_i => cam_x_i,
			cam_y_i => cam_y_i,
			angle_i => angle_i,
			eye_i => eye_i,
			buf_i => buf_i,
			spr_addr_o => spr_addr_o,
			spr_data_i => spr_data_i,
			spr_count_i => spr_count_i,
			zwall_addr_o => s_zaddr,
			zwall_data_i => zdata,
			m_req_o => s_req,
			m_addr_o => s_addr,
			m_gnt_i => m_gnt_i,
			m_rvalid_i => m_rvalid_i,
			m_rdata_i => m_rdata_i,
			pix_valid_o => s_pix_valid,
			pix_ready_i => pix_ready_i,
			pix_data_o => s_pix_data,
			span_raddr_i => span_raddr_i,
			span_rdata_o => span_rdata_o,
			span_count_o => span_count_o,
			busy_o => open,
			done_o => sprites_done,
			pixels_o => open,
			clip_addr_o => clip_addr,
			clip_data_i => clip_data,
			ccount_addr_o => ccount_addr,
			ccount_data_i => ccount_data
		);

	hud: overlay
		port map (
			clk_i => clk_i,
			rst_i => rst_i,
			start_i => overlay_start,
			buf_i => buf_i,
			hud_i => hud_i,
			debug_i => debug_i,
			m_req_o => o_req,
			m_addr_o => o_addr,
			m_gnt_i => m_gnt_i,
			m_rvalid_i => m_rvalid_i,
			m_rdata_i => m_rdata_i,
			pix_valid_o => o_pix_valid,
			pix_ready_i => pix_ready_i,
			pix_data_o => o_pix_data,
			busy_o => open,
			done_o => overlay_done
		);

	------------------------------------------------------------------
	-- Shared ports by phase. Ready and read data go to every engine;
	-- only the current phase's engine drives valid, so only it transfers.
	------------------------------------------------------------------
	pix_valid_o <= w_pix_valid when (phase = P_WALLS) else
		s_pix_valid when (phase = P_SPRITES) else
		o_pix_valid when (phase = P_OVERLAY) else '0';
	pix_data_o <= w_pix_data when (phase = P_WALLS) else
		s_pix_data when (phase = P_SPRITES) else
		o_pix_data;
	m_req_o <= s_req when (phase = P_SPRITES) else
		o_req when (phase = P_OVERLAY) else '0';
	m_addr_o <= s_addr when (phase = P_SPRITES) else o_addr;
	-- The wall z-buffer: the sprite engine's while it draws, otherwise the game core's hitscan
	zaddr <= s_zaddr when (phase = P_SPRITES) else gz_addr_i;
	gz_data_o <= zdata;

	busy_o <= '0' when (phase = P_IDLE) else '1';
	done_o <= done;
	cycles_o <= std_logic_vector(cycles);
end arch;

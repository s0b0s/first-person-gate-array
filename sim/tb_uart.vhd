--------------------------------------------------------------------------
-- Company:        Johns Hopkins University Whiting School of Engineering
--                 Department of Electrical and Computer Engineering
-- Engineer:       Matthew Gordon
--
-- Create Date:    10/21/2026
-- Design Name:    UART Testbench
-- Module Name:    tb_uart
-- Project Name:   First-Person Gate Array
-- Target Devices: Simulation only (Vivado xsim)
-- Tool versions:  Vivado 2025.1 xsim, VHDL-2008
-- Description:    Self-checking testbench for uart_tx and uart_rx:
--                 1. 1 Mbaud loopback (tx1 -> rx1): 256 bytes back to back,
--                    in order, no idle gap between frames.
--                 2. tx1 bit timing: the first frame (0x00) holds the line
--                    low 9000 ns (start and 8 data bits); its stop bit and
--                    the next frame's start bit last 1000 ns each.
--                 3. 115,200 baud loopback (tx2 -> rx2): 8 bytes.
--                 4. rx3 (1 Mbaud) from a source 3% slow and 3% fast.
--                 5. A low stop bit gives frame_err and no byte; a break gives
--                    no bytes; the next byte after it is received normally.
--                 6. 12 Mbaud (8.33 clocks per bit, fractional timing):
--                    64 bytes back to back tx4 -> rx4, each frame exactly
--                    84 clocks; start bit and 8 zero bits last exactly
--                    750 ns (9 ideal bits); rx5 from an ideal source and
--                    from sources 2% slow and 2% fast.
--                 The path 1 sender, path 2 stimulus and path 4 process hand
--                 their counts to the path 3 process on their own signals.
--
-- Dependencies:   VHDL-2008, IEEE.std_logic_1164, IEEE.numeric_std, tb_pkg,
--                 uart_tx, uart_rx
--
-- Revision:
-- Revision 0.01 - File Created
-- Revision 1.00 - First working version
-- Revision 1.01 - Procedure-based checks instead of a protected type
-- Revision 1.02 - 12 Mbaud paths
-- Revision 1.03 - Header describes the bit timing check on a 0x00 frame
-- Additional Comments:
--                 None.
--------------------------------------------------------------------------
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use work.tb_pkg.all;

entity tb_uart is
end tb_uart;

architecture arch of tb_uart is
	component uart_tx is
		generic(
			CLK_HZ: natural := 100_000_000;
			BAUD: natural := 1_000_000
		);
		port(
			clk_i: in std_logic;
			rst_i: in std_logic;
			data_i: in std_logic_vector(7 downto 0);
			valid_i: in std_logic;
			ready_o: out std_logic;
			tx_o: out std_logic
		);
	end component;
	component uart_rx is
		generic(
			CLK_HZ: natural := 100_000_000;
			BAUD: natural := 1_000_000
		);
		port(
			clk_i: in std_logic;
			rst_i: in std_logic;
			rx_i: in std_logic;
			data_o: out std_logic_vector(7 downto 0);
			valid_o: out std_logic;
			frame_err_o: out std_logic
		);
	end component;

	constant PERIOD: time := 10 ns;
	constant LOOP_BYTES: natural := 256;

	signal clk: std_logic := '0';
	signal rst: std_logic := '1';
	signal done: boolean := false;
	signal tx1_checks, tx1_errors: natural := 0; -- Path 1 sender check counts
	signal p2_checks, p2_errors: natural := 0; -- Path 2 stimulus check counts

	-- Path 1: 1 Mbaud loopback
	signal tx1_data: std_logic_vector(7 downto 0) := (others => '0');
	signal tx1_valid: std_logic := '0';
	signal tx1_ready: std_logic;
	signal line1: std_logic;
	signal rx1_data: std_logic_vector(7 downto 0);
	signal rx1_valid, rx1_err: std_logic;
	signal rx1_count: natural := 0;
	signal rx1_bad: natural := 0;
	signal rx1_errs: natural := 0;

	-- Path 2: 115,200 baud loopback
	signal tx2_data: std_logic_vector(7 downto 0) := (others => '0');
	signal tx2_valid: std_logic := '0';
	signal tx2_ready: std_logic;
	signal line2: std_logic;
	signal rx2_data: std_logic_vector(7 downto 0);
	signal rx2_valid, rx2_err: std_logic;

	-- Path 3: testbench serial source into a 1 Mbaud receiver
	signal line3: std_logic := '1';
	signal rx3_data: std_logic_vector(7 downto 0);
	signal rx3_valid, rx3_err: std_logic;
	type byte_log_t is array (0 to 63) of std_logic_vector(7 downto 0);
	signal rx3_log: byte_log_t := (others => (others => '0'));
	signal rx3_bytes: natural := 0;
	signal rx3_ferrs: natural := 0;

	-- Path 4: 12 Mbaud loopback, and a testbench source into a 12 Mbaud receiver
	constant BIT12: time := 83333 ps; -- 1 / 12 MHz
	signal tx4_data: std_logic_vector(7 downto 0) := (others => '0');
	signal tx4_valid: std_logic := '0';
	signal tx4_ready: std_logic;
	signal line4: std_logic;
	signal rx4_data: std_logic_vector(7 downto 0);
	signal rx4_valid, rx4_err: std_logic;
	signal rx4_count, rx4_bad, rx4_errs: natural := 0;
	signal zero_run4: time := 0 ns; -- Low time of the first 12 Mbaud frame (byte 0x00)
	signal line5: std_logic := '1';
	signal rx5_data: std_logic_vector(7 downto 0);
	signal rx5_valid, rx5_err: std_logic;
	signal rx5_log: byte_log_t := (others => (others => '0'));
	signal rx5_bytes, rx5_ferrs: natural := 0;
	signal p4_checks, p4_errors: natural := 0; -- Path 4 check counts
	signal p4_done: boolean := false;

	-- Drive one 8N1 frame with the given bit time and stop bit level
	procedure send_serial(signal line: out std_logic; data: std_logic_vector(7 downto 0);
		bit_time: time; stop: std_logic) is
	begin
		line <= '0';
		wait for bit_time;
		for i in 0 to 7 loop
			line <= data(i);
			wait for bit_time;
		end loop;
		line <= stop;
		wait for bit_time;
		line <= '1';
	end procedure;

begin
	tx1: uart_tx
		generic map (
			BAUD => 1_000_000
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			data_i => tx1_data,
			valid_i => tx1_valid,
			ready_o => tx1_ready,
			tx_o => line1
		);

	rx1: uart_rx
		generic map (
			BAUD => 1_000_000
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			rx_i => line1,
			data_o => rx1_data,
			valid_o => rx1_valid,
			frame_err_o => rx1_err
		);

	tx2: uart_tx
		generic map (
			BAUD => 115_200
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			data_i => tx2_data,
			valid_i => tx2_valid,
			ready_o => tx2_ready,
			tx_o => line2
		);

	rx2: uart_rx
		generic map (
			BAUD => 115_200
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			rx_i => line2,
			data_o => rx2_data,
			valid_o => rx2_valid,
			frame_err_o => rx2_err
		);

	rx3: uart_rx
		generic map (
			BAUD => 1_000_000
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			rx_i => line3,
			data_o => rx3_data,
			valid_o => rx3_valid,
			frame_err_o => rx3_err
		);

	tx4: uart_tx
		generic map (
			BAUD => 12_000_000
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			data_i => tx4_data,
			valid_i => tx4_valid,
			ready_o => tx4_ready,
			tx_o => line4
		);

	rx4: uart_rx
		generic map (
			BAUD => 12_000_000
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			rx_i => line4,
			data_o => rx4_data,
			valid_o => rx4_valid,
			frame_err_o => rx4_err
		);

	rx5: uart_rx
		generic map (
			BAUD => 12_000_000
		)
		port map (
			clk_i => clk,
			rst_i => rst,
			rx_i => line5,
			data_o => rx5_data,
			valid_o => rx5_valid,
			frame_err_o => rx5_err
		);

	-- Clock
	process
	begin
		if (done) then
			wait;
		end if;
		clk <= '0';
		wait for PERIOD / 2;
		clk <= '1';
		wait for PERIOD / 2;
	end process;

	-- Reset
	process
	begin
		rst <= '1';
		wait for 10.5 * PERIOD;
		rst <= '0';
		wait;
	end process;

	-- Path 1 receiver checker: bytes must arrive as 0, 1, 2, ... (x 37)
	process(clk)
	begin
		if rising_edge(clk) then
			if (rx1_valid = '1') then
				if (unsigned(rx1_data) /= to_unsigned((rx1_count * 37) mod 256, 8)) then
					rx1_bad <= rx1_bad + 1;
				end if;
				rx1_count <= rx1_count + 1;
			end if;
			if (rx1_err = '1') then
				rx1_errs <= rx1_errs + 1;
			end if;
		end if;
	end process;

	-- Path 1 sender: back to back through valid/ready
	process
		variable t_first, t_last: time;
		variable checks, errors: natural := 0;
	begin
		wait until (rst = '0');
		wait until rising_edge(clk);
		for i in 0 to LOOP_BYTES - 1 loop
			tx1_data <= std_logic_vector(to_unsigned((i * 37) mod 256, 8));
			tx1_valid <= '1';
			loop
				wait until rising_edge(clk);
				exit when (tx1_ready = '1');
			end loop;
			if (i = 0) then
				t_first := now;
			end if;
			t_last := now;
		end loop;
		tx1_valid <= '0';
		-- 255 frames between the first and the last handshake: exactly
		-- 10 bit times each when there is no gap
		check(t_last - t_first = 255 * 10 * 1000 ns, "no gap between frames, took " &
			time'image(t_last - t_first), checks, errors);
		tx1_checks <= checks;
		tx1_errors <= errors;
		wait;
	end process;

	-- Stimulus for path 2 and the bit timing check (path 3 has its own process)
	process
		variable t0, t1: time;
		variable checks, errors: natural := 0;
	begin
		wait until (rst = '0');

		-- 2. Bit timing of path 1: watch the first frame (data 0x00:
		-- start bit and 8 data bits low = 9000 ns, then a 1000 ns stop)
		wait until falling_edge(line1);
		t0 := now;
		wait until rising_edge(line1);
		t1 := now;
		check(t1 - t0 = 9000 ns, "start + 8 zero bits last 9000 ns, got " &
			time'image(t1 - t0), checks, errors);
		-- Second frame is 37 = 0x25 = 00100101, sent LSB first: 1,0,1,0,0,1,0,0.
		-- The line falls at its start bit right after the stop bit.
		wait until falling_edge(line1);
		check(now - t1 = 1000 ns, "stop bit lasts 1000 ns, got " & time'image(now - t1),
			checks, errors);
		t0 := now;
		wait until rising_edge(line1);
		check(now - t0 = 1000 ns, "start bit lasts 1000 ns", checks, errors);
		p2_checks <= checks;
		p2_errors <= errors;

		-- 3. 115,200 baud loopback
		for i in 0 to 7 loop
			tx2_data <= std_logic_vector(to_unsigned(16#A5# + 17 * i, 8));
			tx2_valid <= '1';
			loop
				wait until rising_edge(clk);
				exit when (tx2_ready = '1');
			end loop;
			tx2_valid <= '0';
			loop
				wait until rising_edge(clk);
				exit when ((rx2_valid = '1') or (rx2_err = '1'));
			end loop;
			check((rx2_valid = '1') and
				(unsigned(rx2_data) = to_unsigned((16#A5# + 17 * i) mod 256, 8)),
				"115200 byte " & integer'image(i) & " got " & to_hex(rx2_data), checks, errors);
			p2_checks <= checks;
			p2_errors <= errors;
		end loop;
		wait;
	end process;

	-- Path 4 recorders: rx4 bytes must be (k * 29) mod 256; rx5 bytes are logged
	process(clk)
	begin
		if rising_edge(clk) then
			if (rx4_valid = '1') then
				if (unsigned(rx4_data) /= to_unsigned((rx4_count * 29) mod 256, 8)) then
					rx4_bad <= rx4_bad + 1;
				end if;
				rx4_count <= rx4_count + 1;
			end if;
			if (rx4_err = '1') then
				rx4_errs <= rx4_errs + 1;
			end if;
			if (rx5_valid = '1') then
				rx5_log(rx5_bytes mod 64) <= rx5_data;
				rx5_bytes <= rx5_bytes + 1;
			end if;
			if (rx5_err = '1') then
				rx5_ferrs <= rx5_ferrs + 1;
			end if;
		end if;
	end process;

	-- Path 4 bit timing: the first frame is 0x00, so the line stays low for
	-- the start bit and 8 data bits
	process
		variable t0: time;
	begin
		wait until falling_edge(line4);
		t0 := now;
		wait until rising_edge(line4);
		zero_run4 <= now - t0;
		wait;
	end process;

	-- Path 4 sender and checks (the only driver of line5)
	process
		variable t_first, t_last: time;
		variable checks, errors: natural := 0;
	begin
		wait until (rst = '0');
		wait until rising_edge(clk);
		for i in 0 to 63 loop
			tx4_data <= std_logic_vector(to_unsigned((i * 29) mod 256, 8));
			tx4_valid <= '1';
			loop
				wait until rising_edge(clk);
				exit when (tx4_ready = '1');
			end loop;
			if (i = 0) then
				t_first := now;
			end if;
			t_last := now;
		end loop;
		tx4_valid <= '0';
		-- 10 bits of 9, 8, 8, 9, 8, 8, 9, 8, 8, 9 clocks = 84 clocks per frame
		check(t_last - t_first = 63 * 84 * PERIOD, "12 Mbaud frames back to back, took " &
			time'image(t_last - t_first), checks, errors);
		check(zero_run4 = 750 ns, "12 Mbaud start + 8 zero bits last 750 ns, got " &
			time'image(zero_run4), checks, errors);
		-- rx5: an ideal source, then 2% slow and 2% fast
		for i in 0 to 7 loop
			send_serial(line5, std_logic_vector(to_unsigned(16#5A# + 23 * i, 8)), BIT12, '1');
		end loop;
		for i in 0 to 7 loop
			send_serial(line5, std_logic_vector(to_unsigned(16#81# + 41 * i, 8)), BIT12 * 102 / 100, '1');
		end loop;
		for i in 0 to 7 loop
			send_serial(line5, std_logic_vector(to_unsigned(16#0F# + 59 * i, 8)), BIT12 * 98 / 100, '1');
		end loop;
		wait for 2 us;
		check(rx4_count = 64, "12 Mbaud loopback received " & integer'image(rx4_count) &
			" bytes", checks, errors);
		check((rx4_bad = 0) and (rx4_errs = 0), "12 Mbaud loopback: " & integer'image(rx4_bad) &
			" wrong bytes, " & integer'image(rx4_errs) & " framing errors", checks, errors);
		check((rx5_bytes = 24) and (rx5_ferrs = 0), "12 Mbaud receiver: " & integer'image(rx5_bytes) &
			" of 24 bytes, " & integer'image(rx5_ferrs) & " framing errors", checks, errors);
		for i in 0 to 7 loop
			check(unsigned(rx5_log(i)) = to_unsigned((16#5A# + 23 * i) mod 256, 8),
				"12 Mbaud byte " & integer'image(i) & " got " & to_hex(rx5_log(i)), checks, errors);
			check(unsigned(rx5_log(8 + i)) = to_unsigned((16#81# + 41 * i) mod 256, 8),
				"12 Mbaud 2% slow byte " & integer'image(i) & " got " & to_hex(rx5_log(8 + i)),
				checks, errors);
			check(unsigned(rx5_log(16 + i)) = to_unsigned((16#0F# + 59 * i) mod 256, 8),
				"12 Mbaud 2% fast byte " & integer'image(i) & " got " & to_hex(rx5_log(16 + i)),
				checks, errors);
		end loop;
		p4_checks <= checks;
		p4_errors <= errors;
		p4_done <= true;
		wait;
	end process;

	-- Path 3 recorder: every byte and framing error from rx3
	process(clk)
	begin
		if rising_edge(clk) then
			if (rx3_valid = '1') then
				rx3_log(rx3_bytes mod 64) <= rx3_data;
				rx3_bytes <= rx3_bytes + 1;
			end if;
			if (rx3_err = '1') then
				rx3_ferrs <= rx3_ferrs + 1;
			end if;
		end if;
	end process;

	-- Path 3 (the only driver of line3): 4. baud error, checks, then
	-- 5. framing error and recovery
	process
		variable checks, errors: natural := 0;
	begin
		wait until (rst = '0');
		wait for 1 us;
		-- 4. Baud error on the receive side: 3% slow, 3% fast
		for i in 0 to 15 loop
			send_serial(line3, std_logic_vector(to_unsigned(i * 16 + 15 - i, 8)), 1030 ns, '1');
		end loop;
		wait for 100 ns;
		for i in 0 to 15 loop
			send_serial(line3, std_logic_vector(to_unsigned(255 - i * 13, 8)), 970 ns, '1');
		end loop;
		wait until (rx1_count = LOOP_BYTES);
		wait for 400 us; -- Path 2 finishes well before this
		check(rx3_bytes = 32, "baud error test received " & integer'image(rx3_bytes) &
			" of 32 bytes", checks, errors);
		check(rx3_ferrs = 0, "no framing errors at +/-3% baud error", checks, errors);
		for i in 0 to 15 loop
			check(unsigned(rx3_log(i)) = to_unsigned(i * 16 + 15 - i, 8),
				"3% slow byte " & integer'image(i) & " got " & to_hex(rx3_log(i)), checks, errors);
			check(unsigned(rx3_log(16 + i)) = to_unsigned(255 - i * 13, 8),
				"3% fast byte " & integer'image(i) & " got " & to_hex(rx3_log(16 + i)), checks, errors);
		end loop;

		-- A frame with a low stop bit, then the line held low (break)
		send_serial(line3, x"3C", 1000 ns, '0');
		line3 <= '0';
		wait for 30 us;
		check(rx3_ferrs = 1, "exactly one framing error, got " & integer'image(rx3_ferrs),
			checks, errors);
		check(rx3_bytes = 32, "no byte from a bad frame or a break", checks, errors);
		line3 <= '1';
		wait for 3 us;
		send_serial(line3, x"C3", 1000 ns, '1');
		wait for 2 us;
		check(rx3_bytes = 33, "byte received after the break", checks, errors);
		check(rx3_log(32) = x"C3", "byte after the break is " & to_hex(rx3_log(32)), checks, errors);

		check(rx1_count = LOOP_BYTES, "loopback received " & integer'image(rx1_count) &
			" bytes", checks, errors);
		check(rx1_bad = 0, "loopback wrong bytes: " & integer'image(rx1_bad), checks, errors);
		check(rx1_errs = 0, "loopback framing errors: " & integer'image(rx1_errs), checks, errors);
		if (not p4_done) then
			wait until p4_done;
		end if;
		done <= true;
		wait for 1 ns; -- The other processes' last counts reach their signals a delta later
		tb_finish("tb_uart", checks + tx1_checks + p2_checks + p4_checks,
			errors + tx1_errors + p2_errors + p4_errors);
		wait;
	end process;
end arch;

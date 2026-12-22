-- NEXTVectrex 0.4: the memory for the SP0256's speech ROM.  The ROM itself is
-- not here: the firmware loads it from the SD card (/vectrex/sp0256.bin, 4 KB,
-- in the expanded format sp0256.vhd reads), and without it VecVoice stays off.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sp0256_rom is
port (
	clk   : in  std_logic;
	addr  : in  std_logic_vector(11 downto 0);
	data  : out std_logic_vector(7 downto 0);
	we    : in  std_logic;
	waddr : in  std_logic_vector(11 downto 0);
	wdata : in  std_logic_vector(7 downto 0)
);
end entity;

architecture rtl of sp0256_rom is
	type mem_t is array (0 to 4095) of std_logic_vector(7 downto 0);
	signal mem : mem_t := (others => (others => '0'));
	attribute ram_style : string;
	attribute ram_style of mem : signal is "block";
begin
process (clk)
begin
	if rising_edge(clk) then
		if we = '1' then
			mem(to_integer(unsigned(waddr))) <= wdata;
		end if;
		data <= mem(to_integer(unsigned(addr)));
	end if;
end process;
end architecture;

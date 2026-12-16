-------------------------------------------------------------------------------
-- instruction_fields
--
-- Purely combinational header field extractor for the 15-bit IF/ID instruction
-- header (word bits 31..17).
--
-- Interface contract: docs/interfaces/component_interfaces.md
-- Field layout:       docs/architecture/01_isa_and_control_unit.md sec. 1.1
--                     rtl/common/isa_pkg.vhd
--
-- Written in portable synthesizable VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.cpu_types_pkg.all;
use work.isa_pkg.all;

entity instruction_fields is
  port (
    header : in  header_t;
    opcode : out opcode_t;
    rd     : out reg_idx_t;
    ra     : out reg_idx_t;
    rb     : out reg_idx_t;
    idx    : out std_logic
  );
end entity instruction_fields;

architecture rtl of instruction_fields is
begin
  opcode <= header(HDR_OPCODE_HI downto HDR_OPCODE_LO);
  rd     <= header(HDR_RDST_HI   downto HDR_RDST_LO);
  ra     <= header(HDR_RSRC1_HI  downto HDR_RSRC1_LO);
  rb     <= header(HDR_RSRC2_HI  downto HDR_RSRC2_LO);
  idx    <= header(HDR_IDX_BIT);
end architecture rtl;

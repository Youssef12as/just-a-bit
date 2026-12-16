-------------------------------------------------------------------------------
-- Experimental Candidate CU-2: Quine-McCluskey Equation Decoder
--
-- Direct transcription of docs/architecture/01_isa_and_control_unit.md sec. 5
-- using shared isa_pkg subtypes, for functional equivalence checking against
-- tb_dm_control_unit and ALM/timing comparison against the case-based RTL.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.isa_pkg.all;

entity Control_Unit is
  port (
    Opcode      : in  opcode_t;
    SwpStep     : in  std_logic;
    IS_2WORD    : out std_logic;
    Is_HLT      : out std_logic;
    Is_Cond_Br  : out std_logic;
    Uses_Ra     : out std_logic;
    Uses_Rb     : out std_logic;
    IS_SWP      : out std_logic;
    SWINT       : out std_logic;
    ALU_Op      : out alu_op_t;
    Is_INC      : out std_logic;
    Is_Imm      : out std_logic;
    Is_Input    : out std_logic;
    EN_ZN       : out std_logic;
    EN_C        : out std_logic;
    SetC        : out std_logic;
    JMP         : out std_logic;
    Br_JZ       : out std_logic;
    Br_JN       : out std_logic;
    Br_JC       : out std_logic;
    Is_Pop      : out std_logic;
    MemRead     : out std_logic;
    MemWrite    : out std_logic;
    Is_Stack_Op : out std_logic;
    MemDataSel  : out std_logic;
    Is_RET      : out std_logic;
    Is_RTI      : out std_logic;
    RegWrite    : out std_logic;
    WBDataSel   : out std_logic;
    Out_EN      : out std_logic
  );
end entity Control_Unit;

architecture rtl of Control_Unit is
  signal o4, o3, o2, o1, o0 : std_logic;
  signal is_spare, cond_br_s, uncond_s, swp_s, sp_en_s, mw_s : std_logic;
begin
  o4 <= Opcode(4); o3 <= Opcode(3); o2 <= Opcode(2); o1 <= Opcode(1); o0 <= Opcode(0);

  is_spare  <= (o4 and o3 and (not o2) and o1 and o0) or (o4 and o3 and o2 and o1);
  cond_br_s <= o4 and o3 and (not o2) and (not (o1 and o0));
  uncond_s  <= o4 and o3 and o2 and (not o1);
  swp_s     <= (not o4) and o3 and o2 and (not o1) and (not o0);
  sp_en_s   <= (o3 and o2 and (not o1) and o0)
               or ((not o4) and o3 and o2 and o1)
               or (o4 and (not o3) and (not o2) and (not o1) and (not o0));
  mw_s      <= (o3 and o2 and (not o1) and o0) or (o4 and (not o3) and o2 and o1 and o0);

  IS_2WORD   <= o4 and (o3 or o2 or o1) and (not is_spare);
  Is_HLT     <= (not o4) and (not o3) and (not o2) and (not o1) and o0;
  Is_Cond_Br <= cond_br_s;
  Uses_Ra    <= ((not o3) and o2 and o1) or ((not o4) and o3 and (not o2)) or (o4 and (not o3) and o2)
                or ((not o4) and (not o2) and o1 and o0) or ((not o4) and o2 and (not o1) and (not o0))
                or (o4 and (not o3) and o1 and (not o0));
  Uses_Rb    <= ((not o4) and o3 and ((not o2) or (o2 and (not o1)))) or (o4 and (not o3) and o2 and o1 and o0);
  IS_SWP     <= swp_s;
  SWINT      <= o4 and (not o3) and (not o2) and (not o1) and o0;

  ALU_Op(2)  <= (o2 and o0) or (o2 and o1) or (o3 and o2) or (o4 and o0) or (o4 and (not o1));
  ALU_Op(1)  <= (o2 and o1) or (o3 and o2) or (o3 and o1 and (not o0))
                or ((not o4) and (not o3) and o0) or (o4 and (not o2) and o0);
  ALU_Op(0)  <= ((not o1) and o0) or ((not o2) and o0) or (swp_s and (not SwpStep));
  Is_INC     <= (not o4) and (not o3) and o2 and (not o1) and (not o0);
  Is_Imm     <= o4 and (not o3) and (((not o2) and o1) or (o2 and (not o1)));
  Is_Input   <= (not o4) and (not o3) and o2 and (not o1) and o0;
  EN_ZN      <= ((not o4) and o3 and (not o2)) or ((not o3) and o2 and (not o1) and (not o0))
                or ((not o4) and (not o2) and o1 and o0) or (o4 and (not o3) and o2 and (not o1))
                or (o4 and (not o3) and (not o2) and o1 and (not o0));
  EN_C       <= ((not o3) and o2 and (not o1) and (not o0)) or ((not o4) and o3 and (not o2) and (o0 or (not o1)))
                or (o4 and (not o3) and o2 and (not o1)) or (o4 and (not o3) and (not o2) and o1 and (not o0));
  SetC       <= (not o4) and (not o3) and (not o2) and o1 and (not o0);

  JMP        <= uncond_s;
  Br_JZ      <= cond_br_s and (not o1) and (not o0);
  Br_JN      <= cond_br_s and (not o1) and o0;
  Br_JC      <= cond_br_s and o1 and (not o0);
  Is_Pop     <= sp_en_s and (o1 or (not o3));

  MemRead     <= ((not o4) and o3 and o2 and o1)
                 or (o4 and (not o3) and (not o2) and (not o1) and (not o0))
                 or (o4 and (not o3) and o2 and o1 and (not o0));
  MemWrite    <= mw_s;
  Is_Stack_Op <= sp_en_s;
  MemDataSel  <= mw_s and (o4 and (not o1));
  Is_RET      <= (not o4) and o3 and o2 and o1 and o0;
  Is_RTI      <= o4 and (not o3) and (not o2) and (not o1) and (not o0);

  RegWrite   <= ((not o3) and o2 and (not o1)) or ((not o4) and o3 and (not o0))
                or ((not o4) and (not o3) and o1 and o0) or ((not o4) and o3 and (not o2) and (not o1))
                or (o4 and (not o3) and o1 and (not o0)) or (o4 and (not o3) and (not o2) and o1);
  WBDataSel  <= not (o2 and o1 and (not o0));
  Out_EN     <= (not o4) and (not o3) and o2 and o1 and (not o0);
end architecture rtl;

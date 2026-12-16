-------------------------------------------------------------------------------
-- Control_Unit
--
-- Purely combinational main instruction decoder for all 29 ISA instructions
-- and 3 reserved opcodes (0x1B, 0x1E, 0x1F).
--
-- Every output has a safe '0' default before the case statement so no latches
-- can be inferred and all unspecified/reserved cells resolve safely to '0'.
-- Reserved opcodes produce zero IS_2WORD demand and zero side effects.
-- Only SWAP (0x0C) depends on SwpStep (step 0 -> PASS_B, step 1 -> PASS_A).
--
-- Interface contract: docs/interfaces/component_interfaces.md
-- Truth table:        docs/architecture/01_isa_and_control_unit.md sec. 3 & 5
--
-- Written in portable synthesizable VHDL-93.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

use work.isa_pkg.all;

entity Control_Unit is
  port (
    Opcode      : in  opcode_t;
    SwpStep     : in  std_logic;
    -- Local IF / ID / HDU / FSM
    IS_2WORD    : out std_logic;
    Is_HLT      : out std_logic;
    Is_Cond_Br  : out std_logic;
    Uses_Ra     : out std_logic;
    Uses_Rb     : out std_logic;
    IS_SWP      : out std_logic;
    SWINT       : out std_logic;
    -- EX1 Bundle
    ALU_Op      : out alu_op_t;
    Is_INC      : out std_logic;
    Is_Imm      : out std_logic;
    Is_Input    : out std_logic;
    EN_ZN       : out std_logic;
    EN_C        : out std_logic;
    SetC        : out std_logic;
    -- EX2 Bundle
    JMP         : out std_logic;
    Br_JZ       : out std_logic;
    Br_JN       : out std_logic;
    Br_JC       : out std_logic;
    Is_Pop      : out std_logic;
    -- MEM Bundle (Is_Stack_Op also supplies EX2 SP_En)
    MemRead     : out std_logic;
    MemWrite    : out std_logic;
    Is_Stack_Op : out std_logic;
    MemDataSel  : out std_logic;
    Is_RET      : out std_logic;
    Is_RTI      : out std_logic;
    -- WB Bundle
    RegWrite    : out std_logic;
    WBDataSel   : out std_logic;
    Out_EN      : out std_logic
  );
end entity Control_Unit;

architecture rtl of Control_Unit is
begin
  decode_proc : process (Opcode, SwpStep)
  begin
    -- Safe zero defaults for all outputs (matches FLUSH bubble and spare rows)
    IS_2WORD    <= '0';
    Is_HLT      <= '0';
    Is_Cond_Br  <= '0';
    Uses_Ra     <= '0';
    Uses_Rb     <= '0';
    IS_SWP      <= '0';
    SWINT       <= '0';
    ALU_Op      <= ALU_ADD;
    Is_INC      <= '0';
    Is_Imm      <= '0';
    Is_Input    <= '0';
    EN_ZN       <= '0';
    EN_C        <= '0';
    SetC        <= '0';
    JMP         <= '0';
    Br_JZ       <= '0';
    Br_JN       <= '0';
    Br_JC       <= '0';
    Is_Pop      <= '0';
    MemRead     <= '0';
    MemWrite    <= '0';
    Is_Stack_Op <= '0';
    MemDataSel  <= '0';
    Is_RET      <= '0';
    Is_RTI      <= '0';
    RegWrite    <= '0';
    WBDataSel   <= '0';
    Out_EN      <= '0';

    case Opcode is
      when OPC_NOP =>
        -- All outputs remain at safe '0' defaults.
        null;

      when OPC_HLT =>
        Is_HLT <= '1';

      when OPC_SETC =>
        SetC <= '1';

      when OPC_NOT =>
        Uses_Ra   <= '1';
        ALU_Op    <= ALU_NOT;
        EN_ZN     <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_INC =>
        Uses_Ra   <= '1';
        ALU_Op    <= ALU_ADD;
        Is_INC    <= '1';
        EN_ZN     <= '1';
        EN_C      <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_IN =>
        ALU_Op    <= ALU_PASS_B;
        Is_Input  <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_OUT =>
        Uses_Ra <= '1';
        ALU_Op  <= ALU_PASS_A;
        Out_EN  <= '1';

      when OPC_MOV =>
        Uses_Ra   <= '1';
        ALU_Op    <= ALU_PASS_A;
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_ADD =>
        Uses_Ra   <= '1';
        Uses_Rb   <= '1';
        ALU_Op    <= ALU_ADD;
        EN_ZN     <= '1';
        EN_C      <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_SUB =>
        Uses_Ra   <= '1';
        Uses_Rb   <= '1';
        ALU_Op    <= ALU_SUB;
        EN_ZN     <= '1';
        EN_C      <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_AND =>
        Uses_Ra   <= '1';
        Uses_Rb   <= '1';
        ALU_Op    <= ALU_AND;
        EN_ZN     <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_CMP =>
        Uses_Ra <= '1';
        Uses_Rb <= '1';
        ALU_Op  <= ALU_SUB;
        EN_ZN   <= '1';
        EN_C    <= '1';

      when OPC_SWAP =>
        Uses_Ra   <= '1';
        Uses_Rb   <= '1';
        IS_SWP    <= '1';
        if SwpStep = '0' then
          ALU_Op  <= ALU_PASS_B;
        else
          ALU_Op  <= ALU_PASS_A;
        end if;
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_PUSH =>
        Uses_Rb     <= '1';
        Is_Pop      <= '0';
        MemWrite    <= '1';
        Is_Stack_Op <= '1';
        MemDataSel  <= '0';

      when OPC_POP =>
        Is_Pop      <= '1';
        MemRead     <= '1';
        Is_Stack_Op <= '1';
        RegWrite    <= '1';
        WBDataSel   <= '0';

      when OPC_RET =>
        Is_Pop      <= '1';
        MemRead     <= '1';
        Is_Stack_Op <= '1';
        Is_RET      <= '1';

      when OPC_RTI =>
        Is_Pop      <= '1';
        MemRead     <= '1';
        Is_Stack_Op <= '1';
        Is_RTI      <= '1';

      when OPC_INT =>
        SWINT <= '1';

      when OPC_IADD =>
        IS_2WORD  <= '1';
        Uses_Ra   <= '1';
        ALU_Op    <= ALU_ADD;
        Is_Imm    <= '1';
        EN_ZN     <= '1';
        EN_C      <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_LDM =>
        IS_2WORD  <= '1';
        ALU_Op    <= ALU_PASS_B;
        Is_Imm    <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_SHR =>
        IS_2WORD  <= '1';
        Uses_Ra   <= '1';
        ALU_Op    <= ALU_SHR;
        Is_Imm    <= '1';
        EN_ZN     <= '1';
        EN_C      <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_SHL =>
        IS_2WORD  <= '1';
        Uses_Ra   <= '1';
        ALU_Op    <= ALU_SHL;
        Is_Imm    <= '1';
        EN_ZN     <= '1';
        EN_C      <= '1';
        RegWrite  <= '1';
        WBDataSel <= '1';

      when OPC_LDD =>
        IS_2WORD  <= '1';
        Uses_Ra   <= '1';
        ALU_Op    <= ALU_PASS_A;
        MemRead   <= '1';
        RegWrite  <= '1';
        WBDataSel <= '0';

      when OPC_STD =>
        IS_2WORD   <= '1';
        Uses_Ra    <= '1';
        Uses_Rb    <= '1';
        ALU_Op     <= ALU_PASS_A;
        MemWrite   <= '1';
        MemDataSel <= '0';

      when OPC_JZ =>
        IS_2WORD   <= '1';
        Is_Cond_Br <= '1';
        Br_JZ      <= '1';

      when OPC_JN =>
        IS_2WORD   <= '1';
        Is_Cond_Br <= '1';
        Br_JN      <= '1';

      when OPC_JC =>
        IS_2WORD   <= '1';
        Is_Cond_Br <= '1';
        Br_JC      <= '1';

      when OPC_JMP =>
        IS_2WORD <= '1';
        JMP      <= '1';

      when OPC_CALL =>
        IS_2WORD    <= '1';
        JMP         <= '1';
        Is_Pop      <= '0';
        MemWrite    <= '1';
        Is_Stack_Op <= '1';
        MemDataSel  <= '1';

      when OPC_RSVD_1B | OPC_RSVD_1E | OPC_RSVD_1F =>
        -- Reserved/spare opcodes: no second-word demand and no side effects.
        null;

      when others =>
        null;
    end case;
  end process decode_proc;
end architecture rtl;

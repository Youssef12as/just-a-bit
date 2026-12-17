"""Named deltas to the production sources. Used by compare.py only.

A delta is a list of (file, old text, new text) edits or (file, None, path of a
replacement file). Every old text must occur exactly once, otherwise staging
stops. Names joined with "+" are applied from left to right.
"""
TOP = "rtl/top/processor.vhd"
ALU = "rtl/execute/execute_alu.vhd"
RF = "rtl/decode/register_file.vhd"
BACKEND = "rtl/pipeline/backend/cpu_backend.vhd"


def ramstyle(value):
    return (RF, "  signal regs : reg_array_t;\n",
            "  signal regs : reg_array_t;\n"
            "  attribute ramstyle : string;\n"
            f'  attribute ramstyle of regs : signal is "{value}";\n')


VARIANTS = {
    "logic": [],   # production, no edit

    # Existing execute candidates: the shifter becomes a DSP multiplication.
    "dsp_mult": [(ALU, None, "experiments/execute/candidates/execute_alu_dsp_mult.vhd")],
    "dsp_rotate": [(ALU, None, "experiments/execute/candidates/execute_alu_dsp_rotate.vhd")],

    # Register file. Only the hint on the unchanged array.
    "rf_hint": [ramstyle("no_rw_check")],

    # Asynchronous MLAB. NOT SAFE: the MLAB writes after the edge, so a read in
    # the next cycle collides, and nothing in the RTL covers that cycle.
    "rf_mlab": [ramstyle("MLAB, no_rw_check")],

    # The same MLAB with the last write held for one cycle, which covers it.
    "rf_mlab_hold": [
        ramstyle("MLAB, no_rw_check"),
        (RF, "  signal regs : reg_array_t;\n",
         "  signal regs : reg_array_t;\n"
         "  signal last_we   : std_logic;\n"
         "  signal last_addr : reg_idx_t;\n"
         "  signal last_data : word_t;\n"),
        (RF, "    if rising_edge(clk) then\n",
         "    if rising_edge(clk) then\n"
         "      last_we   <= we;\n"
         "      last_addr <= waddr;\n"
         "      last_data <= wdata;\n"),
        (RF, "waddr = ra) else\n",
         "waddr = ra) else\n        last_data when (last_we = '1' and last_addr = ra) else\n"),
        (RF, "waddr = rb) else\n",
         "waddr = rb) else\n        last_data when (last_we = '1' and last_addr = rb) else\n"),
    ],

    # Read the array at the ID to EX1 edge. The RAM output register replaces the
    # operand register, so stages and timing stay the same. A WB write to the
    # register being read is taken from ex1_a/ex1_b, not from the array.
    "rf_sync": [
        (RF, "    qb    : out word_t\n",
         "    qb    : out word_t;\n"
         "    -- The stored values without the bypass\n"
         "    cell_a : out word_t;\n"
         "    cell_b : out word_t\n"),
        (RF, "  -- Independent combinational reads",
         "  cell_a <= regs(to_integer(unsigned(ra)));\n"
         "  cell_b <= regs(to_integer(unsigned(rb)));\n\n"
         "  -- Independent combinational reads"),
        (BACKEND, "qa => qa, qb => qb);",
         "qa => open, qb => open, cell_a => cell_a, cell_b => cell_b);\n\n"
         "  -- ex1_a and ex1_b catch what the array read misses: the WB write of this\n"
         "  -- cycle and, on the B side, an immediate or the CALL return address.\n"
         "  qa     <= wb_data;\n"
         "  qb     <= wb_data;\n"
         "  keep_a <= '1' when rf_we = '1' and wb_rd = ra else '0';\n"
         "  keep_b <= '1' when (rf_we = '1' and wb_rd = rb) or id_is_imm = '1' or id_is_call = '1'\n"
         "            else '0';"),
        (BACKEND, "  -- EX1\n  signal ex1_ctrl ",
         "  signal cell_a, cell_b                   : word_t;\n"
         "  signal keep_a, keep_b                   : std_logic;\n\n"
         "  -- EX1\n"
         "  signal ex1_cell_a, ex1_cell_b           : word_t;\n"
         "  signal ex1_keep_a, ex1_keep_b           : std_logic;\n"
         "  signal seed_a, seed_b                   : word_t;\n"
         "  signal ex1_ctrl "),
        (BACKEND, "      ex1_rd       <= id_dst;\n",
         "      ex1_rd       <= id_dst;\n"
         "      ex1_cell_a   <= cell_a;\n"
         "      ex1_cell_b   <= cell_b;\n"
         "      ex1_keep_a   <= keep_a;\n"
         "      ex1_keep_b   <= keep_b;\n"),
        (BACKEND, "  u_select : entity",
         "  seed_a <= ex1_a when ex1_keep_a = '1' else ex1_cell_a;\n"
         "  seed_b <= ex1_b when ex1_keep_b = '1' else ex1_cell_b;\n\n"
         "  u_select : entity"),
        (BACKEND, "a_seed => ex1_a, b_seed => ex1_b,", "a_seed => seed_a, b_seed => seed_b,"),
    ],

    # Forwarding: take the EX2 result into the operand register at the end of ID
    # instead of selecting it from MEM one cycle later. EX1 muxes go from 4:1 to 3:1.
    "fwd_early": [
        (BACKEND, "      ex1_rd       <= id_dst;\n",
         "      ex1_rd       <= id_dst;\n"
         "      if fa_next = \"10\" then\n"
         "        ex1_a  <= ex2_y;\n"
         "        ex1_fa <= \"00\";\n"
         "      end if;\n"
         "      if fb_next = \"10\" then\n"
         "        ex1_b  <= ex2_y;\n"
         "        ex1_fb <= \"00\";\n"
         "      end if;\n"),
        (BACKEND, "mem_alu => mem_y,", "mem_alu => wb_data,"),
    ],
}

# The same idea on top of rf_sync: the kept operand also serves select 10, so
# EX1 keeps four sources instead of five. Apply after rf_sync.
VARIANTS["early4"] = [
    (BACKEND, "  qa     <= wb_data;\n  qb     <= wb_data;\n",
     "  qa     <= ex2_y when fa_next = \"10\" else wb_data;\n"
     "  qb     <= ex2_y when fb_next = \"10\" else wb_data;\n"),
    (BACKEND, "      ex1_keep_a   <= keep_a;\n      ex1_keep_b   <= keep_b;\n",
     "      if fa_next = \"00\" and keep_a = '1' then ex1_fa <= \"10\"; end if;\n"
     "      if fb_next = \"00\" and keep_b = '1' then ex1_fb <= \"10\"; end if;\n"),
    (BACKEND, "  signal ex1_keep_a, ex1_keep_b           : std_logic;\n"
              "  signal seed_a, seed_b                   : word_t;\n", ""),
    (BACKEND, "  seed_a <= ex1_a when ex1_keep_a = '1' else ex1_cell_a;\n"
              "  seed_b <= ex1_b when ex1_keep_b = '1' else ex1_cell_b;\n\n", ""),
    (BACKEND, "  u_select : entity work.operand_select\n"
              "    port map (a_seed => seed_a, b_seed => seed_b, fa => ex1_fa, fb => ex1_fb,\n"
              "              ex2_alu => ex2_y, mem_alu => mem_y, wb_data => wb_data,\n"
              "              a_fwd => a_fwd, b_fwd => b_fwd);\n",
     "  with ex1_fa select a_fwd <=\n"
     "    ex1_cell_a when \"00\",\n"
     "    ex2_y      when \"01\",\n"
     "    ex1_a      when \"10\",\n"
     "    wb_data    when others;\n\n"
     "  with ex1_fb select b_fwd <=\n"
     "    ex1_cell_b when \"00\",\n"
     "    ex2_y      when \"01\",\n"
     "    ex1_b      when \"10\",\n"
     "    wb_data    when others;\n"),
    # operand_select is no longer used, so both source lists drop it.
    ("quartus/static/sources.txt", "rtl/execute/operand_select.vhd\n", ""),
    ("verification/integration/system_smoke/tests.tcl", "    rtl/execute/operand_select.vhd\n", ""),
]

# Simulation only. The array returns X wherever the device documentation leaves
# a read during a write undefined, so a design that uses such a value must fail.
_X_AFTER_WRITE = [   # MLAB: the cycle after the write edge
    (RF, "        regs(to_integer(unsigned(ra)));\n\n  qb",
     "        (others => 'X') when (x_we = '1' and x_addr = ra) else\n"
     "        regs(to_integer(unsigned(ra)));\n\n  qb"),
    (RF, "        regs(to_integer(unsigned(rb)));\nend",
     "        (others => 'X') when (x_we = '1' and x_addr = rb) else\n"
     "        regs(to_integer(unsigned(rb)));\nend"),
    (RF, "begin\n  write_proc",
     "  signal x_we   : std_logic;\n  signal x_addr : reg_idx_t;\nbegin\n"
     "  x_we   <= we when rising_edge(clk);\n  x_addr <= waddr when rising_edge(clk);\n\n  write_proc"),
]
_X_AT_WRITE = [      # synchronous read: the edge that also writes the register
    (RF, f"  cell_{p} <= regs(", f"  cell_{p} <= (others => 'X') when (we = '1' and waddr = r{p}) else regs(")
    for p in "ab"
]

# name: (variant, extra edits, tests, text of the first failed check or None for a pass)
FAULTS = {
    "raw_out_exposed": ("logic", [   # unknown bits read as 0, so that only real data can fail
        (TOP, "      if rst='1' then\n        out_port <= (others => '0');\n      elsif out_we='1' then\n"
              "        out_port <= raw_out;\n      end if;\n    end if;\n  end process;\n",
         "    end if;\n  end process;\n  out_port <= to_stdlogicvector(to_bitvector(raw_out));\n"),
    ], "tb_sys_store_hold", "OUT.PORT of cpu_system"),
    "ram_reply_late": ("logic", [
        (TOP, "    in_port => in_port,\n    ram_q => ram_q,", "    in_port => in_port,\n    ram_q => ram_q_late,"),
        (TOP, "  signal halted : std_logic;", "  signal halted : std_logic;\n  signal ram_q_late : word_t;"),
        (TOP, "  process(clk)\n", "  ram_q_late <= ram_q when rising_edge(clk);\n  process(clk)\n"),
    ], "tb_sys_j5", "ev_out"),
    "store_high_bits_lost": ("logic", [
        (TOP, "else ram_wdata;", "else x\"00000\" & ram_wdata(11 downto 0);"),
    ], "tb_sys_store_hold", "ev_out"),
    # Without its cover each register file must read the undefined value, with it never.
    "collision_rf_mlab": ("rf_mlab", _X_AFTER_WRITE, "tb_be_directed", "CHECK FAILED"),
    "collision_rf_mlab_hold": ("rf_mlab_hold", _X_AFTER_WRITE, "tb_be_* tb_sys_*", None),
    "collision_rf_sync_bare": ("rf_sync", _X_AT_WRITE + [
        (BACKEND, "keep_a <= '1' when rf_we = '1' and wb_rd = ra else '0';", "keep_a <= '0';"),
    ], "tb_be_directed", "CHECK FAILED"),
    "collision_rf_sync": ("rf_sync", _X_AT_WRITE, "tb_be_* tb_sys_*", None),
    "collision_rf_sync_early4": ("rf_sync+early4", _X_AT_WRITE, "tb_be_* tb_sys_*", None),
}


def edits(name):
    found = []
    for part in name.split("+"):
        if part not in VARIANTS:
            raise SystemExit(f"unknown variant {part!r}: use " + ", ".join(VARIANTS))
        found += VARIANTS[part]
    return found


def apply(root, tree, changes, name):
    """Apply edits to the copy in tree. root holds the replacement files."""
    for file, old, new in changes:
        target = tree / file
        if old is None:
            target.write_bytes((root / new).read_bytes())
            continue
        text = target.read_bytes().decode().replace("\r\n", "\n")
        if text.count(old) != 1:
            raise SystemExit(f"{name}: {file} holds this text {text.count(old)} times, expected 1:\n{old}")
        target.write_bytes(text.replace(old, new).encode())

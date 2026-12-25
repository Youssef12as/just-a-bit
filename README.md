<p align="center">
  <img src="assets/header.gif" alt="Just a Bit — A 32-bit, six-stage pipelined CPU with subtly waving chip mascot" width="840">
</p>

<p align="center">A 32-bit CPU built in VHDL, with a Python assembler and an interactive guide to all 29 instructions.</p>

<p align="center"><a href="assets/colored-datapath.png"><img src="assets/nav-schematic.png" alt="View schematic" width="18%"></a> <a href="https://drive.google.com/file/d/1ztcgbs6lY_5oXnf5aPQ5uv2fKxp9df1N/view?usp=sharing"><img src="assets/nav-report.png" alt="Read the report" width="26%"></a> <a href="https://youssef12as.github.io/just-a-bit/"><img src="assets/nav-trace.png" alt="Trace a cycle" width="26%"></a> <a href="https://github.com/Youssef12as/just-a-bit/archive/refs/heads/main.zip"><img src="assets/nav-download.png" alt="Download main branch source ZIP" width="18%"></a></p>

<img align="right" src="assets/mascot-point.png" alt="Chip mascot pointing toward the forwarding trace" width="102">

<p><img src="assets/h-follow-12.png" alt="Follow the 12" width="156" height="30"></p>

<code>ADD</code> makes 12. The next <code>SUB</code> needs it before it reaches the register file. Watch the red path carry 12 straight to the ALU.

<br clear="right">

<p align="center">
  <a href="https://youssef12as.github.io/just-a-bit/?example=0&amp;cycle=4">
    <img src="assets/forwarding-loop.gif" alt="Looping close-up of Cycles 4 and 5: ADD produces 7 + 5 = 12, forwarding sets FA = 01 to route 12 to A/mux, and SUB computes 12 - 2 = 10 with zero stalls" width="840">
  </a>
</p>

<p align="center"><a href="https://youssef12as.github.io/just-a-bit/?example=0&amp;cycle=4"><img src="assets/nav-trace.png" alt="Try the interactive trace" width="206"><br><strong>Try the interactive trace ↗</strong></a></p>

<p align="center">Start at cycle 5 or pick another worked example from the menu.</p>

<p><img src="assets/h-whole-thing.png" alt="The whole thing" width="191" height="30"></p>

<p align="center">
  <a href="assets/colored-datapath.png">
    <img src="assets/colored-datapath.png" alt="Original six-stage datapath schematic of the pipelined CPU" width="840">
  </a>
</p>

<p align="center"><em>Our original pipeline sketch. Click to zoom in.</em></p>

<p align="center"><a href="https://drive.google.com/file/d/1ztcgbs6lY_5oXnf5aPQ5uv2fKxp9df1N/view?usp=sharing"><img src="assets/nav-report.png" alt="Read the Phase 1 design report" width="206"><br><strong>Read the Phase 1 design report ↗</strong></a></p>

<details>
<summary>Inside the architecture notebook · 6 chapters</summary>

<p>Follow one instruction from decode to write-back.</p>
<ol>
<li><a href="docs/architecture/00_decisions_and_spec_lock.md">Original design decisions</a></li>
<li><a href="docs/architecture/01_isa_and_control_unit.md">Instructions and control signals</a></li>
<li><a href="docs/architecture/02_datapath_and_pipeline_registers.md">Datapath and pipeline registers</a></li>
<li><a href="docs/architecture/03_hazards_forwarding_and_branch.md">Hazards, forwarding and branches</a></li>
<li><a href="docs/architecture/04_memory_arbiter_and_interrupts.md">Memory and interrupts</a></li>
<li><a href="docs/architecture/05_verification_and_alm.md">Testing and ALM usage</a></li>
</ol>

<p><a href="docs/decisions/architecture_updates.md">What changed during implementation</a></p>

</details>

<br>

<p><img src="assets/h-five-ways.png" alt="Five ways to add and shift" width="300" height="30"></p>

<p>We tried five ways to connect the shifter and adder. Putting them in series took about 9% less FPGA logic than running them side by side in our execute-stage tests.</p>

<details>
<summary>See the five ALU designs and their ALM counts</summary>

<p align="center">
  <img src="assets/alu-five-lines.png" alt="Execution-path measurements in median ALMs: Logic group Parallel 300, Bit reversal 288, Series 274 selected; DSP experiments Rotate 241, Multiply 221" width="600">
</p>

<p align="center"><a href="experiments/execute/README.md">Compare the five designs</a> · Median of five runs per design, execute path only.</p>

</details>

<br>

<p><img src="assets/h-workflow.png" alt="From assembly to a waveform" width="330" height="30"></p>

<p>The Python assembler turns a program into memory words. In ModelSim, you can watch the registers change one clock at a time.</p>

<p align="center">
  <img src="assets/workflow-strip.png" alt="Simulation flow from .asm to assembler to .mem to ModelSim to waveform" width="760">
</p>

<p><strong>What’s happening inside the CPU?</strong> Follow a load instruction through the three parts connected in <a href="rtl/top/processor.vhd"><code>processor.vhd</code></a>.</p>

<ol>
<li><a href="rtl/fetch/frontend/cpu_frontend.vhd">Front end</a> — fetches the instruction at the program counter.</li>
<li><a href="rtl/pipeline/backend/cpu_backend.vhd">Back end</a> — decodes the load and adds the offset to the base register.</li>
<li><a href="rtl/memory/unified_ram.vhd">Shared RAM</a> — returns the word at that address. The back end writes it to the destination register.</li>
</ol>

<p align="center">On <code>sort8</code>, switching from static prediction to a two-bit predictor cut the run from <strong>877 to 844 cycles</strong>.</p>



<br>

<img align="right" src="assets/mascot-magnifier.png" width="16%" alt="">
<img src="assets/verification.svg" width="78%" alt="How do we know it works? 2,097,152 dependency checks, 200,000 random ALU inputs, 180,000 cycles compared in lockstep, 14 of 14 injected faults caught.">
<br clear="right">
<p>Would the tests catch a broken CPU? We introduced 14 faults, one at a time. The test suite caught all 14.</p>
<details>
<summary>Explore the verification results</summary>
<p>Unit tests · <a href="verification/unit/hazards/tb_ex_dependency_id.vhd">Dependencies</a> · <a href="verification/unit/execute/tb_ex_execute_alu.vhd">ALU</a></p>
<p>Design experiments · <a href="docs/reports/02C-system.md">Cycle-by-cycle comparison with the reference RTL</a></p>
<p>Phase 2D · <a href="docs/reports/02D-audit.md">Fault injection audit</a></p>
</details>

<br>

<p align="center">
  <sub>Built by</sub><br>
  <strong>Youssef Sayed</strong> &nbsp;·&nbsp; <strong>Yousuf Gabr</strong><br>
  <strong>Mohamed Ahmed</strong> &nbsp;·&nbsp; <strong>Karen Adel</strong>
</p>

<p align="center">
  <img src="assets/hlt-sleep.gif" alt="Sleeping chip mascot gently breathing with floating Zzz and HLT" width="235">
</p>

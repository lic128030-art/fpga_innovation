# RV32 CPU competition-oriented enhancement notes

## Implemented in this revision

- Five-stage IF/ID/EX/MEM/WB pipeline retained.
- EX/MEM and MEM/WB forwarding plus source-aware load-use interlock.
- RV32I integer, branch, jump, byte/halfword/word load/store instructions.
- Existing optional RV32M multiply subset retained (`MUL/MULH/MULHSU/MULHU`).
- 32-entry BTB and 2-bit saturating direction predictor. The pipeline is
  redirected and flushed only on a misprediction.
- Machine-mode CSR block: `mstatus`, `mie`, `mtvec`, `mscratch`, `mepc`,
  `mcause`, `mtval`, `mip`, `mcycle`, and `minstret`.
- CSR read/modify/write instructions, `ECALL`, `EBREAK`, and `MRET`.
- Machine software, timer, and external interrupt inputs.
- Illegal-instruction, instruction-address-misaligned, load-address-misaligned,
  and store-address-misaligned exceptions.
- Parameterized blocking two-way set-associative write-back/write-allocate
  cache with LRU replacement and a whole-line refill/writeback interface.

## Cache integration boundary

`cache_2way.v` is the reusable I/D cache controller. Its line interface is
deliberately independent of Xilinx or Pango primitives. `mem_req_addr` is line
aligned and `mem_req_wline`/`mem_rsp_rline` carry an entire line, so the board
wrapper can translate one cache transaction into an AXI burst. The current
legacy test top still uses its directly initialized Harvard BRAM arrays because
the supplied testbench writes them hierarchically. When the final board memory
map and bus are chosen, instantiate one read-only copy for I-cache and one
read/write copy for D-cache and OR their `req_ready` deassertions into the
pipeline stall signal.

## Top-level additions

`rv32i_cpu_top` adds active-high `irq_software`, `irq_timer`, and
`irq_external`. Tie unused inputs low. The existing MMIO addresses remain:

- `0x1000_0000`: cycle/timer read
- `0x1000_0004`: character output
- `0x1000_0008`: simulation exit

## Required verification before a submission bitstream

1. Run the existing `cpu_tb` regression.
2. Add directed tests for each CSR operation, trap cause, `MRET`, and interrupt
   priority.
3. Run the official `riscv-tests` RV32UI suite.
4. Run CoreMark for at least 10 seconds and report CoreMark/MHz and
   CoreMark/LUT.
5. After connecting caches to the selected memory bus, test dirty eviction,
   both-way conflicts, byte strobes, and refill back-pressure.
6. Capture branch-heavy and memory-heavy CoreMark regions with ILA; report
   retired instructions, cycles, load stalls, branch count, and mispredicts.

## Tool note

The local Vivado 2023.1 launcher was found, but new batch processes remained
stuck while another Vivado process was active. XML and structural RTL checks
were completed; rerun RTL elaboration and simulation after closing/restarting
the existing Vivado GUI session.

sailtest: RV_NoPipeline (Variant A) against the Sail RISC-V model
================================================================

Purpose: an independent reference for the CPU (todo_next.txt, method 2).
The expected values come from the RISC-V Sail model, not from our own ISS.
Every test writes a signature (memory area); DUT and Sail must produce the
same signature word by word.

Contents
--------
sail/                   Sail model, prebuilt release 2026-11-16-a2ad4b5
                        (sail_riscv_sim 0.16, bin/ + share/, LICENCE,
                        VERSION.txt); third-party licences in share/doc
riscv-arch-test/        riscv-arch-test 3.10.0, subset: riscv-test-suite/env,
                        rv64i_m/I, rv64i_m/privilege (COPYING*, VERSION.txt)
tests/                  own tests in the same format (see below)
env/model_test.h        target macros: halt = store to tohost, interrupt
                        macros for DUT (ICU0) and Sail (interrupt generator)
env/link.ld             code from 0x0 (I-Mem), data from 0x200000 (D-Mem)
run_sailtest.py         compile, simulate (xsim), run Sail, compare
make_sail_config.py     Sail configuration of the DUT (see below)
sigdiff.py              differing 64-bit signature entries of one test
riscvdv/                riscv-dv random programs, trace compare against
                        Sail (riscvdv/README.txt)
../tb/tb_rv64i_sailtest.sv
                        testbench: D-Mem preload, halt on tohost, signature
                        dump, +TRACE prints every executed instruction

Run
---
  source /tools/Xilinx/Vivado/2024.2/settings64.sh
  python3 run_sailtest.py --out <work dir>  [--tests add-01,irq-01] [--jobs N]

For every test:
  1. compile twice (env/): for the DUT and with -DSAILTEST_SAIL for Sail.
     Only the interrupt macros differ; they are padded to a fixed size, the
     script checks that both ELF files have the same symbols,
  2. simulate on the DUT (xsim, built once with ARCHTEST_MEM),
  3. run Sail with the DUT configuration (<work dir>/sail.json, checked with
     sail_riscv_sim --validate-config),
  4. compare the signatures.
In the regression: target sim_sailtest of ../CMakeLists.txt (part of
"regression" and "collect_errors" with SIMULATOR=xsim; -DSAILTEST=OFF leaves
it out). It runs this script with --report, the lines "sailtest <test>" go
to regression.txt; log: build/sailtest/sailtest.log.
Result: <work dir>/summary.txt, one line per test: PASS, FAIL (first
differing word), KNOWN-DEVIATION, TIMEOUT, NO-SIGNATURE, COMPILE, SAIL-ERROR.
Debug:
  python3 sigdiff.py <work dir> <test>
  xsim in <work dir>/<test> with --testplusarg TRACE=1, against
  sail/bin/sail_riscv_sim --config <work dir>/sail.json --trace-instr
      <work dir>/<test>/<test>_sail.elf
Options: --suite / --sail point to other copies; --ref <dir> compares with
reference signatures from elsewhere (<dir>/<test>.signature, e.g. Spike).

Simulation configuration ARCHTEST_MEM
-------------------------------------
The tests are larger than the chip memories (jal-01 1.2 MB code, up to
12 KB data). The DUT is therefore built with the simulation define
ARCHTEST_MEM (src/as_pack.sv): I-Mem 2 MiB, D-Mem window 4 MiB. Only memory
depth and the D-Mem decode window change; the CPU is the same RTL.

Tests
-----
riscv-arch-test rv64i_m/I (51) and rv64i_m/privilege (18): a test runs when
the checks of one of its RVTEST_CASE lines hold for ISA RV64IZicsr and
hw_data_misaligned_support=False. Not run: Zifencei (the CPU cannot write the
I-Mem, Harvard), C/M/A/F/D.

Own tests (tests/):
  csr-01          all CSR instruction forms on mscratch; WARL/WLRL fields of
                  mtvec, mepc, mcause, mie, mip, mstatus; misa and ID CSRs;
                  minstret/instret counting and write priority; mcycle runs;
                  mhpmcounter/mhpmevent read-only zero; mcountinhibit stops
                  mcycle/minstret
  csr-illegal-01  writes to read-only CSRs, legal reads of read-only CSRs,
                  CSRs that must not exist (S-mode, delegation, mcounteren,
                  menvcfg, custom, hpmcounter, PMP with 0 entries), reserved
                  SYSTEM encodings (funct3 = 100, unknown funct3 = 000 forms)
  csr-impl-01     known deviation (time), see below
  wfi-01          WFI with an enabled pending interrupt and MIE = 0 (no
                  trap, continues); WFI woken by an interrupt that arrives
                  during WFI with MIE = 1 (trap after WFI, mret)
  irq-01          machine external interrupt: pending without trap, trap on
                  csrsi mstatus.MIE, masking by mie, enabling by mret (trap
                  at the mret target), vectored mtvec (entry 11 vs 0),
                  ecall while an interrupt is pending but disabled
Helpers: tests/sailtest.h (SIGD(reg) appends a 64-bit value to the
signature; trap records of the arch_test.h handler follow). After an
instruction that traps, put one nop: the handler resumes at mepc + 8.

Interrupts
----------
No CLINT in Variant A, so only the machine external interrupt is tested.
  DUT : RVMODEL_SET/CLR_MEXT_INT write ICU0 ISR / ICR (and the UART ICR);
        RVMODEL_BOOT sets ICU0 IMSC[0] and GIE.
  Sail: simple interrupt generator at 0x500000 (register "platform").
Both wait until mip.MEIP shows the new state (on the DUT the interrupt
passes the ICU and a 2-FF synchronizer). Raise it only while it cannot be
taken (mstatus.MIE = 0 or mie.MEIE = 0), so the trap PC does not depend on
that latency.
SAILTEST_WFI_IRQ (WFI wake-up): on the DUT UART0 sends two bytes, the TX
FIFO runs empty while the CPU waits in WFI and tx_ready raises the
interrupt. Sail cannot model a delayed source: there the interrupt is raised
first and taken after "csrsi mstatus, 8", which sits at the address of the
DUT's wfi. Both trap with the same mepc.

DUT parameters in the Sail configuration (make_sail_config.py)
-------------------------------------------------------------
- RV64I + Zicsr + Zicntr, M-mode only, no PMP entries
- writable_hpm_counters = 0: mhpmcounter3..31 read-only zero, as on the DUT
- misaligned load/store/fetch: exception (AlignmentException)
- EBREAK writes mtval = 0 (xtval_nonzero.software_breakpoint = false), as the
  spec's trap cause table says; the privileged spec allows 0 or the PC
- machine software/timer interrupts "supported": cc_trap_csr (shared with
  Variant C, which has a CLINT) implements mie.MSIE/MTIE; in Variant A the
  inputs are tied 0
- CLINT at 0x600000 (needed by Sail for Zicntr's time CSR, never used by the
  tests; the Sail boot block sets mtimecmp = all ones so MTIP stays 0)
- RAM 0x0..0x400000, Sail boot ROM moved to 0x400000

Known deviation (KNOWN_DEVIATIONS in run_sailtest.py, tests/csr-impl-01.S)
--------------------------------------------------------------------------
- time (0xC01): Zicntr requires it, Variant A has no CLINT -> the DUT
  traps (Sail reads mtime). Documented in the spec (CSR table, open items):
  Zicntr is only partially implemented.
Fixed 2026-12-04 (found by these tests): mhpmcounter3..31 / mhpmevent3..31
trapped; now read-only zero (cc_trap_csr, all variants). mcountinhibit (CY,
IR) added. Sail is configured with writable_hpm_counters = 0 to match.
Accepted WARL differences (not compared): mtvec with reserved MODE 2/3
(Sail keeps the old value, the DUT clears MODE[1]); mcountinhibit bits 31..3
(Sail writable, DUT zero); reset value of mstatus.MPP (Sail 0, not legal for
an M-only hart; DUT 3).

Harvard notes
-------------
- The code image is loaded into the D-Mem as well, at its own addresses:
  the trap handler of arch_test.h reads jump tables from .text with ld,
  which on this CPU go to the D-Mem. Firmware for the chip must not keep
  constant tables in .text.
- Zifencei is not tested: the CPU cannot write the I-Mem.

Tools
-----
- riscv64-unknown-elf-gcc: Vitis 2024.2 (on PATH with the Vivado settings)
- Sail and riscv-arch-test: in this directory (see Contents). Update: Sail
  release tarball sail-riscv-Linux-x86_64.tar.gz of github.com/riscv/
  sail-riscv; riscv-arch-test git clone --branch <tag>
  https://github.com/riscv-non-isa/riscv-arch-test

Result 2026-12-04
-----------------
74 tests: 73 PASS, 1 KNOWN-DEVIATION (csr-impl-01), 0 FAIL
(riscv-arch-test 3.10.0: 69 of 69; own tests: csr-01, csr-illegal-01,
wfi-01, irq-01 PASS).

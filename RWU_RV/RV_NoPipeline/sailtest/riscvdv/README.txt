riscvdv: riscv-dv random programs on RV_NoPipeline against Sail
===============================================================

Purpose: random instruction streams instead of hand-written tests; the
reference is again the Sail model (../sail). Signatures would only show the
final state, so the instruction traces are compared step by step:
PC, instruction word and the register written (number and value).

Contents
--------
riscv-dv/               riscv-dv (chipsalliance), subset: pygen/ (Python
                        generator), yaml/base_testlist.yaml, user_extension/,
                        LICENSE.txt, VERSION.txt
pygen_ext/pygen_src/target/rv64i_nopipe/riscv_core_setting.py
                        target: RV64I + Zicsr, M-mode only, aligned
                        accesses only, implemented CSRs
target_sv/rv64i_nopipe/riscv_core_setting.sv, testlist.yaml
                        the same target for the SystemVerilog generator
                        (lab, Xcelium)
link.ld                 code 0x0 (I-Mem), all data sections from 0x200000
run_riscvdv.py          generate, compile, simulate, run Sail, compare

Setup (once): pygen needs pyvsc and pyboolector
  python3 -m venv ~/venvs/riscvdv
  ~/venvs/riscvdv/bin/pip install pyyaml bitstring tabulate pandas \
      pyvsc==1.1.0 pyucis pyboolector
(riscv-dv pins pyvsc 0.9.1, which needs a pyboolector version that does not
exist for Python 3.14; pyvsc 1.1.0 works.)

Run
---
  source /tools/Xilinx/Vivado/2024.2/settings64.sh
  python3 run_riscvdv.py --out <work dir> --python ~/venvs/riscvdv/bin/python
                         [--tests riscv_rand_instr_test,...]
                         [--iterations N] [--seed S] [--instr_cnt N]

Per program (<work dir>/<test>_<n>/):
  1. pygen writes prog_0.S (seed = --seed + 1000 * test index + n, in
     summary.txt, so every program can be generated again),
  2. gcc with link.ld -> prog.elf, I-Mem and D-Mem images,
  3. xsim (tb_rv64i_sailtest.sv, +TRACE: TRACE lines per instruction,
     TRACEW per register write) -> sim.log,
  4. Sail --trace-instr --trace-gpr -> sail.trace,
  5. both traces up to the first instruction at write_tohost are compared;
     the first difference goes to diff.txt (10 steps before it).
Result: <work dir>/summary.txt, one line per program: PASS (n instructions),
FAIL (step), GENERATE, COMPILE, TIMEOUT, SAIL-ERROR.

Tests
-----
From riscv-dv/yaml/base_testlist.yaml: riscv_arithmetic_basic_test,
riscv_rand_instr_test, riscv_jump_stress_test, riscv_rand_jump_test,
riscv_mmu_stress_test, riscv_no_fence_test, riscv_illegal_instr_test.
Left out because this CPU lacks the feature: debug mode, interrupts from
riscv-dv (no interrupt source the generator knows), misaligned accesses.
Left out because of gaps in pygen (the Python port; the SystemVerilog
generator needs a commercial simulator - in the lab Xcelium could run it):
riscv_loop_test (stream riscv_loop_instr fails to randomize), riscv_ebreak_test
(EBREAK missing in pygen's templates), streams riscv_hazard_instr_stream,
riscv_multi_page_load_store_instr_stream, riscv_mem_region_stress_test (not
ported), sub-programs (pygen's gen_callstack uses an attribute that is never
set; run with num_of_sub_program = 0). run_riscvdv.py removes these streams
and options from the test options.

Assessment of pygen (2026-12-04)
--------------------------------
pygen is an incomplete port: besides the gaps above it emits misaligned
loads/stores although the target forbids them (riscv_load_store_rand_instr_
stream, base register not aligned). The riscv-dv trap handler ends the test
on such an exception, so the pygen programs run only some 200 instructions
(jump_stress about 1100) before test_done. DUT and Sail trap at the same
place, so the comparison is valid, but short. Further generator errors:
riscv_mmu_stress_test produces "la zero, ..." (does not assemble),
riscv_no_fence_test / riscv_illegal_instr_test stop with IndexError in some
seeds.
=> The full-quality random programs need the SystemVerilog generator:

Lab path (SystemVerilog generator, Xcelium)
-------------------------------------------
  git clone https://github.com/chipsalliance/riscv-dv
  cd riscv-dv
  python3 run.py --simulator xlm --steps gen \
      --custom_target <repo>/RWU_RV/RV_NoPipeline/sailtest/riscvdv/target_sv/rv64i_nopipe \
      --isa rv64i --mabi lp64 --iterations 5 -o out
  (copy out/asm_test/*.S home), then here:
  python3 run_riscvdv.py --out <work dir> --asm <dir with the .S files>
--asm skips the generation; compile, simulation, Sail run and trace compare
are the same.

Notes
-----
- pygen generates in a multiprocessing pool; a worker that fails with
  sys.exit leaves the pool waiting forever, and Python 3.14 cannot start it
  (forkserver). run_riscvdv.py replaces the pool by a serial stand-in
  (GEN_WRAPPER) and adds a timeout.
- The programs write misa, mstatus (0x1c00), mtvec (vectored) and mie;
  CSR values read by the program are part of the compared trace.

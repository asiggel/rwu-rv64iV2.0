#!/usr/bin/env python3
"""riscv-dv random programs on RV_NoPipeline (xsim) against Sail.

  run_riscvdv.py --out <dir> --asm <dir or .S files>   (pre-generated)
  run_riscvdv.py --out <dir> [--tests riscv_rand_instr_test,...]
                 [--iterations N] [--seed S] [--instr_cnt N] [--jobs N]
                 [--python <python with pyvsc>]

For every test of riscv-dv/yaml/base_testlist.yaml that fits this CPU
(TESTS below) and every iteration:
  1. generate a random program with the riscv-dv Python generator (pygen,
     target pygen_ext/pygen_src/target/rv64i_nopipe),
  2. compile it with link.ld (code 0x0, data 0x200000),
  3. run it on the DUT (tb_rv64i_sailtest.sv, +TRACE) and on Sail
     (--trace-instr --trace-gpr), each until the store to tohost,
  4. compare the instruction traces step by step: PC, instruction word and
     the register written (number and value).
The first difference is reported with the preceding instructions.
pygen needs pyvsc and pyboolector (README.txt); --python selects the
interpreter that has them. pygen is an incomplete port (README.txt); with
--asm the steps 2-4 run on programs from the SystemVerilog generator of
riscv-dv (e.g. generated in the lab with Xcelium, target rv64i_nopipe).
"""
import argparse
import concurrent.futures
import glob
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SAILTEST = os.path.dirname(HERE)
sys.path.insert(0, SAILTEST)
import run_sailtest as st  # noqa: E402

DV = os.path.join(HERE, "riscv-dv")
TARGET = "rv64i_nopipe"
GEN_TIMEOUT = 900   # s per program
# riscv-dv tests that need nothing this CPU lacks (no debug mode, no
# interrupt source for riscv-dv, no misaligned access support)
# Left out because of gaps in pygen (the Python port of riscv-dv):
#   riscv_loop_test, stream riscv_loop_instr: draws any instruction type for
#     the loop counter init and fails when it has no rd (TODO in pygen)
#   riscv_ebreak_test: EBREAK is missing in pygen's instruction templates
#   streams riscv_hazard_instr_stream, riscv_multi_page_load_store_instr_-
#     stream, riscv_mem_region_stress_test: not ported to pygen
#   sub-programs (num_of_sub_program > 0): gen_callstack in pygen uses
#     self.callstack_gen, which is never set -> always 0 sub-programs
TESTS = ["riscv_arithmetic_basic_test", "riscv_rand_instr_test",
         "riscv_jump_stress_test", "riscv_rand_jump_test",
         "riscv_mmu_stress_test", "riscv_no_fence_test",
         "riscv_illegal_instr_test"]
PYGEN_STREAMS = {"riscv_int_numeric_corner_stream", "riscv_jal_instr",
                 "riscv_load_store_rand_instr_stream",
                 "riscv_load_store_hazard_instr_stream",
                 "riscv_single_load_store_instr_stream",
                 "riscv_load_store_stress_instr_stream",
                 "riscv_load_store_shared_mem_stream"}
# pygen generates in a multiprocessing pool; a worker that calls sys.exit
# (riscv_loop_instr.py) leaves the pool waiting forever, and Python 3.14
# (forkserver default) cannot even start it. One program per call, so a
# serial stand-in for the pool is enough and lets errors end the process.
# pygen_src is a namespace package, pygen_ext adds our target to it.
GEN_WRAPPER = """
import multiprocessing, runpy, sys
class SerialPool:
    def __init__(self, *args, **kwargs):
        pass
    def __enter__(self):
        return self
    def __exit__(self, *args):
        return False
    def map(self, func, items):
        return [func(i) for i in items]
multiprocessing.Pool = SerialPool
sys.path[:0] = [sys.argv[1], sys.argv[2]]
sys.argv = sys.argv[3:]
runpy.run_path(sys.argv[0], run_name="__main__")
"""


def testlist():
    import yaml
    tl = yaml.safe_load(open(os.path.join(DV, "yaml", "base_testlist.yaml")))
    return {t["test"]: t for t in tl if t.get("test") in TESTS}


def generate(py, test, entry, it, seed, instr_cnt, out):
    tdir = os.path.join(out, "%s_%d" % (test, it))
    os.makedirs(tdir, exist_ok=True)
    opts = []
    for o in re.sub(r"\+", "--", entry.get("gen_opts", "")).split():
        m = re.match(r"--directed_instr_\d+=(\w+),", o)
        if m and m.group(1) not in PYGEN_STREAMS:
            continue
        if o.startswith("--num_of_sub_program="):
            continue
        opts.append(o)
    opts.append("--num_of_sub_program=0")
    if instr_cnt:
        opts = [o for o in opts if not o.startswith("--instr_cnt=")]
        opts.append("--instr_cnt=%d" % instr_cnt)
    gen = entry["gen_test"]
    cmd = [py, "-c", GEN_WRAPPER, os.path.join(DV, "pygen"),
           os.path.join(HERE, "pygen_ext"),
           os.path.join(DV, "pygen", "pygen_src", "test", gen + ".py"),
           "--num_of_tests=1", "--start_idx=0",
           "--asm_file_name=" + os.path.join(tdir, "prog"),
           "--log_file_name=" + os.path.join(tdir, "gen.log"),
           "--target=" + TARGET, "--gen_test=" + gen,
           "--seed=%d" % seed] + opts
    # A failing pygen worker leaves its multiprocessing pool waiting forever.
    try:
        r = subprocess.run(cmd, cwd=DV, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True,
                           timeout=GEN_TIMEOUT)
    except subprocess.TimeoutExpired:
        return None, "GENERATE (timeout, see gen.log)"
    open(os.path.join(tdir, "gen_out.log"), "w").write(r.stdout)
    asm = os.path.join(tdir, "prog_0.S")
    if r.returncode or not os.path.exists(asm):
        return None, "GENERATE (see gen.log)"
    return tdir, None


def compile_test(tdir):
    elf = os.path.join(tdir, "prog.elf")
    r = st.run([st.PREFIX + "gcc", "-march=" + st.MARCH, "-mabi=lp64",
                "-static", "-mcmodel=medany", "-nostdlib", "-nostartfiles",
                "-T", os.path.join(HERE, "link.ld"),
                "-I", os.path.join(DV, "user_extension"),
                "-o", elf, os.path.join(tdir, "prog_0.S")],
               log=os.path.join(tdir, "compile.log"))
    if r.returncode:
        return "COMPILE"
    st.write_images(elf, tdir)
    return None


def simulate(tdir, sim, max_cycles):
    sym = st.symbols(os.path.join(tdir, "prog.elf"))
    snap = os.path.join(tdir, "xsim.dir")
    shutil.rmtree(snap, ignore_errors=True)
    shutil.copytree(os.path.join(sim, "xsim.dir"), snap)
    args = ["xsim", "tb_rv64i_snapshot", "-R",
            "--testplusarg", "DMEM_FILE=" + os.path.join(tdir, "dmem.mem"),
            "--testplusarg", "SIG_FILE=" + os.path.join(tdir, "DUT.signature"),
            "--testplusarg", "TOHOST=%x" % sym["tohost"],
            "--testplusarg", "SIG_BEGIN=%x" % sym["tohost"],
            "--testplusarg", "SIG_END=%x" % sym["tohost"],
            "--testplusarg", "MAX_CYCLES=%d" % max_cycles,
            "--testplusarg", "TRACE=1"]
    r = st.run(args, cwd=tdir, log=os.path.join(tdir, "sim.log"))
    shutil.rmtree(snap, ignore_errors=True)
    return "TIMEOUT" if "TIMEOUT" in r.stdout else None


def sail_run(tdir, sail, cfg):
    r = st.run([os.path.join(sail, "bin", "sail_riscv_sim"), "--config", cfg,
                "--trace-instr", "--trace-gpr",
                "--trace-output", os.path.join(tdir, "sail.trace"),
                "--inst-limit", "2000000",
                os.path.join(tdir, "prog.elf")],
               log=os.path.join(tdir, "sail.log"))
    return None if r.returncode == 0 else "SAIL-ERROR"


def dut_trace(tdir):
    steps = []
    for line in open(os.path.join(tdir, "sim.log")):
        m = re.match(r"TRACE \d+: ([0-9a-f]+)\s+([0-9a-f]+)", line)
        if m:
            steps.append([int(m.group(1), 16), int(m.group(2), 16), None])
            continue
        m = re.match(r"TRACEW x(\d+) ([0-9a-fxz]+)", line)
        if m and steps:
            steps[-1][2] = (int(m.group(1)), m.group(2))
    return steps


def sail_trace(tdir):
    steps = []
    for line in open(os.path.join(tdir, "sail.trace")):
        m = re.match(r"\[\d+\] \[M\]: 0x([0-9A-F]+) \(0x([0-9A-F]+)\)", line)
        if m:
            steps.append([int(m.group(1), 16), int(m.group(2), 16), None])
            continue
        m = re.match(r"x(\d+) <- 0x([0-9A-F]+)", line)
        if m and steps and m.group(1) != "0":
            steps[-1][2] = (int(m.group(1)), m.group(2).lower())
    return steps


def until_tohost(steps, end_pc):
    """Steps up to and including the first instruction at write_tohost:
    both models run a few loop iterations more before they stop (the
    testbench after its settle cycles, Sail after its HTIF delay)."""
    for i, st_ in enumerate(steps):
        if st_[0] == end_pc:
            return steps[:i + 1]
    return steps


def compare(tdir):
    end_pc = st.symbols(os.path.join(tdir, "prog.elf"))["write_tohost"]
    d = until_tohost(dut_trace(tdir), end_pc)
    s = until_tohost(sail_trace(tdir), end_pc)
    if s[-1][0] != end_pc:
        return "SAIL-NO-END"
    n = len(s)
    for i in range(max(n, len(d))):
        if i >= len(d) or i >= n or d[i] != s[i]:
            with open(os.path.join(tdir, "diff.txt"), "w") as f:
                f.write("step  DUT                                  Sail\n")
                for k in range(max(0, i - 10), min(max(n, len(d)), i + 3)):
                    dd = fmt(d[k]) if k < len(d) else "-"
                    ss = fmt(s[k]) if k < n else "-"
                    f.write("%5d %s %-36s %s\n" % (
                        k, ">" if k == i else " ", dd, ss))
            return "FAIL (step %d of %d, see diff.txt)" % (i, n)
    return "PASS (%d instructions)" % n


def fmt(step):
    pc, insn, w = step
    return "%08x %08x %s" % (pc, insn, "x%d=%s" % w if w else "")


def one_asm(asm, a, sim, cfg):
    tdir = os.path.join(a.out, os.path.basename(asm)[:-2])
    os.makedirs(tdir, exist_ok=True)
    shutil.copy(asm, os.path.join(tdir, "prog_0.S"))
    err = (compile_test(tdir) or simulate(tdir, sim, a.max_cycles) or
           sail_run(tdir, a.sail, cfg))
    return err or compare(tdir)


def one(py, test, entry, it, seed, a, sim, cfg):
    tdir, err = generate(py, test, entry, it, seed, a.instr_cnt, a.out)
    if err:
        return err
    err = (compile_test(tdir) or simulate(tdir, sim, a.max_cycles) or
           sail_run(tdir, a.sail, cfg))
    return err or compare(tdir)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--tests", default=",".join(TESTS))
    ap.add_argument("--iterations", type=int, default=2)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--instr_cnt", type=int, default=0)
    ap.add_argument("--max_cycles", type=int, default=2000000)
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--sail", default=st.DEF_SAIL)
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--asm", nargs="*", default=[])
    a = ap.parse_args()
    a.out = os.path.abspath(a.out)
    os.makedirs(a.out, exist_ok=True)
    tl = testlist()
    tests = [] if a.asm else a.tests.split(",")
    for t in tests:
        if t not in tl:
            sys.exit("unknown test %s (choose from %s)" % (t, ", ".join(TESTS)))
    asms = []
    for x in a.asm:
        asms += (sorted(glob.glob(os.path.join(x, "*.S")))
                 if os.path.isdir(x) else [x])
    sim = st.build_sim(a.out)
    cfg = st.sail_config(a.sail, a.out)
    jobs = {}
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as ex:
        for f in asms:
            jobs[(os.path.basename(f)[:-2], 0, 0)] = ex.submit(
                one_asm, os.path.abspath(f), a, sim, cfg)
        for t in tests:
            for it in range(a.iterations):
                seed = a.seed + 1000 * tests.index(t) + it
                jobs[(t, it, seed)] = ex.submit(one, a.python, t, tl[t], it,
                                                seed, a, sim, cfg)
        result = {k: f.result() for k, f in jobs.items()}
    with open(os.path.join(a.out, "summary.txt"), "w") as f:
        for (t, it, seed), r in sorted(result.items()):
            name = t if a.asm else "%s_%d" % (t, it)
            f.write("%-32s seed %-6d %s\n" % (name, seed, r))
    print(open(os.path.join(a.out, "summary.txt")).read())
    npass = sum(1 for r in result.values() if r.startswith("PASS"))
    print("RISCVDV: %d programs, %d pass" % (len(result), npass))


if __name__ == "__main__":
    main()

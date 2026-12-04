#!/usr/bin/env python3
"""RV_NoPipeline (xsim) against the Sail RISC-V model, signature by signature.

  run_sailtest.py --out <dir> [--tests add-01,csr-01] [--jobs N]
                  [--suite <riscv-test-suite>] [--sail <sail dir>] [--ref <dir>]

Tests: riscv-arch-test (riscv-arch-test/riscv-test-suite, rv64i_m/I and
rv64i_m/privilege) and our own tests (tests/*.S, same format), each run if
the checks of one of its RVTEST_CASE lines hold for ISA RV64IZicsr.
For every test:
  1. compile twice with env/ (model_test.h, link.ld): for the DUT and with
     -DSAILTEST_SAIL for Sail (only the interrupt macros differ, padded to
     the same length; the script checks that the symbols match),
  2. I-Mem image (code from 0x0) and D-Mem image (code at 0x0 and data
     from 0x200000),
  3. run tb/tb_rv64i_sailtest.sv (built once with ARCHTEST_MEM),
  4. run the Sail ELF on sail/bin/sail_riscv_sim with the DUT configuration
     (make_sail_config.py), reference signature <out>/ref/<test>.signature,
  5. compare <out>/<test>/DUT.signature with it word by word.
--ref <dir> instead of Sail: reference signatures from elsewhere.
--sail "" : DUT only.
"""
import argparse
import concurrent.futures
import glob
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.dirname(HERE)
IP_ROOT = os.path.abspath(os.path.join(PROJECT_ROOT, "..", ".."))
ISA = "RV64IZicsr"
MARCH = "rv64i_zicsr"
PREFIX = "riscv64-unknown-elf-"
DMEM_BASE = 0x200000
SUITES = ["I", "privilege"]
DEF_SUITE = os.path.join(HERE, "riscv-arch-test", "riscv-test-suite")
DEF_SAIL = os.path.join(HERE, "sail")
OWN_TESTS = os.path.join(HERE, "tests")
# Platform parameters checked by RVTEST_CASE (riscof: platform yaml)
DUT_PARAMS = {"hw_data_misaligned_support": "False"}   # misaligned -> trap
# Tests that fail because of a documented difference between DUT and Sail;
# reported as KNOWN-DEVIATION instead of FAIL while they differ.
KNOWN_DEVIATIONS = {
    "csr-impl-01": "time traps on the DUT, no CLINT (tests/csr-impl-01.S)",
}


def run(cmd, cwd=None, log=None):
    r = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True)
    if log:
        with open(log, "w") as f:
            f.write(r.stdout)
    return r


def test_defines(src):
    """-D options of the first RVTEST_CASE whose checks hold for this DUT;
    None if no case applies."""
    text = open(src).read()
    for case in re.findall(r'RVTEST_CASE\(\s*\d+\s*,\s*"([^"]*)"', text):
        defs, ok = [], True
        for item in case.split(";"):
            item = item.strip().lstrip("/").strip()
            m = re.match(r"check\s+ISA:=regex\((.*)\)$", item)
            if m:
                ok &= re.match(m.group(1), ISA) is not None
                continue
            m = re.match(r"check\s+(\w+):=(\w+)$", item)
            if m:
                ok &= DUT_PARAMS.get(m.group(1)) == m.group(2)
                continue
            m = re.match(r"def\s+(\S+)$", item)
            if m:
                defs.append("-D" + m.group(1))
        if ok:
            return defs
    return None


def symbols(elf):
    out = run([PREFIX + "nm", elf]).stdout
    return {l.split()[2]: int(l.split()[0], 16)
            for l in out.splitlines() if len(l.split()) == 3}


def write_images(elf, tdir):
    run([PREFIX + "objcopy", "-O", "binary", "-j", ".text.init", "-j",
         ".text", elf, os.path.join(tdir, "imem.bin")])
    run([PREFIX + "objcopy", "-O", "binary", "-j", ".tohost", "-j",
         ".data", elf, os.path.join(tdir, "dmem.bin")])
    code = open(os.path.join(tdir, "imem.bin"), "rb").read()
    code += b"\0" * (-len(code) % 4)
    with open(os.path.join(tdir, "riscvtest.mem"), "w") as f:
        for i in range(0, len(code), 4):
            f.write("%08x\n" % int.from_bytes(code[i:i+4], "little"))
    data = open(os.path.join(tdir, "dmem.bin"), "rb").read()
    data += b"\0" * (-len(data) % 8)
    code += b"\0" * (-len(code) % 8)
    # The code is also loaded into the D-Mem at its own addresses: the trap
    # handler of arch_test.h reads jump tables from .text with ld, which on
    # this Harvard CPU go to the D-Mem.
    with open(os.path.join(tdir, "dmem.mem"), "w") as f:
        for base, img in ((0, code), (DMEM_BASE, data)):
            f.write("@%x\n" % (base // 8))
            for i in range(0, len(img), 8):
                f.write("%016x\n" % int.from_bytes(img[i:i+8], "little"))


def build_sim(out, cov_report=""):
    sim = os.path.join(out, "sim")
    os.makedirs(sim, exist_ok=True)
    dummy = os.path.join(sim, "dummy.mem")
    open(dummy, "w").write("00000013\n")
    r = run(["cmake", "-S", os.path.join(PROJECT_ROOT, "sim"), "-B", sim,
             "-DPROJECT_ROOT=" + PROJECT_ROOT, "-DIP_ROOT=" + IP_ROOT,
             "-DRV64_MEM=" + dummy,
             "-DTB_FILE=" + os.path.join(PROJECT_ROOT, "tb",
                                         "tb_rv64i_sailtest.sv"),
             "-DSIMULATOR=xsim", "-DSIM_DEFINES=ARCHTEST_MEM"] +
            # Relative cc_dir: every test writes its coverage data into its
            # own run directory (xsim has no run-time cc_db option).
            (["-DCOVERAGE=ON", "-DCOV_DIR=cov", "-DCOV_NAME=sail"]
             if cov_report else ["-DCOVERAGE=OFF"]))
    if r.returncode:
        sys.exit(r.stdout)
    r = run(["cmake", "--build", sim, "--target", "elaborate"],
            log=os.path.join(out, "build.log"))
    if r.returncode:
        sys.exit("elaboration failed, see " + os.path.join(out, "build.log"))
    return sim


def compile_elf(src, elf, env_dirs, defs, log):
    return run([PREFIX + "gcc", "-march=" + MARCH, "-mabi=lp64", "-static",
                "-mcmodel=medany", "-nostdlib", "-nostartfiles",
                "-T", os.path.join(HERE, "env", "link.ld")] +
               ["-I" + d for d in env_dirs] +
               ["-DXLEN=64"] + defs + ["-o", elf, src], log=log).returncode


def prepare(name, src, out, env_dirs):
    tdir = os.path.join(out, name)
    os.makedirs(tdir, exist_ok=True)
    defs = test_defines(src)
    elf = os.path.join(tdir, name + ".elf")
    elf_sail = os.path.join(tdir, name + "_sail.elf")
    if (compile_elf(src, elf, env_dirs, defs,
                    os.path.join(tdir, "compile.log")) or
            compile_elf(src, elf_sail, env_dirs, defs + ["-DSAILTEST_SAIL"],
                        os.path.join(tdir, "compile_sail.log"))):
        return "COMPILE"
    if symbols(elf) != symbols(elf_sail):
        return "COMPILE (DUT and Sail ELF differ in their symbols)"
    write_images(elf, tdir)
    return None


def simulate(name, out, sim, cov_report=""):
    tdir = os.path.join(out, name)
    elf = os.path.join(tdir, name + ".elf")
    sym = symbols(elf)
    # Run in the test directory: as_imem reads riscvtest.mem from the cwd.
    # Own copy of the snapshot (1.5 MB): xsim keeps the plusargs of a run in
    # xsim.dir, parallel runs on one snapshot overwrite each other's.
    snap = os.path.join(tdir, "xsim.dir")
    shutil.rmtree(snap, ignore_errors=True)
    shutil.copytree(os.path.join(sim, "xsim.dir"), snap)
    cov = os.path.join(tdir, "cov")
    if cov_report:
        shutil.rmtree(cov, ignore_errors=True)
        shutil.copytree(os.path.join(sim, "cov"), cov)
    args = ["xsim", "tb_rv64i_snapshot", "-R",
            "--testplusarg", "DMEM_FILE=" + os.path.join(tdir, "dmem.mem"),
            "--testplusarg", "SIG_FILE=" + os.path.join(tdir, "DUT.signature"),
            "--testplusarg", "TOHOST=%x" % sym["tohost"],
            "--testplusarg", "SIG_BEGIN=%x" % sym["begin_signature"],
            "--testplusarg", "SIG_END=%x" % sym["end_signature"]]
    r = run(args, cwd=tdir, log=os.path.join(tdir, "sim.log"))
    if cov_report:
        rep = os.path.join(cov_report, "sail_" + name)
        os.makedirs(rep, exist_ok=True)
        run(["xcrg", "-cc_dir", cov, "-cc_db", "sail", "-cc_report", rep,
             "-log", os.path.join(tdir, "xcrg.log")], cwd=tdir)
    if "TIMEOUT" in r.stdout:
        return "TIMEOUT"
    if not os.path.exists(os.path.join(tdir, "DUT.signature")):
        return "NO-SIGNATURE"
    return None


def sail_config(sail, out):
    import make_sail_config
    cfg = os.path.join(out, "sail.json")
    default = os.path.join(sail, "share", "sail-riscv", "config",
                           "rv64d_v128_e64.json")
    sys.argv = ["make_sail_config.py", default, cfg]
    make_sail_config.main()
    r = run([os.path.join(sail, "bin", "sail_riscv_sim"), "--config", cfg,
             "--validate-config"])
    if "is valid" not in r.stdout:
        sys.exit("Sail configuration invalid:\n" + r.stdout)
    return cfg


def sail_run(name, out, sail, cfg):
    tdir = os.path.join(out, name)
    os.makedirs(os.path.join(out, "ref"), exist_ok=True)
    r = run([os.path.join(sail, "bin", "sail_riscv_sim"), "--config", cfg,
             "--test-signature", os.path.join(out, "ref", name + ".signature"),
             "--signature-granularity", "4",
             os.path.join(tdir, name + "_sail.elf")],
            log=os.path.join(tdir, "sail.log"))
    return None if r.returncode == 0 else "SAIL-ERROR"


def compare(name, out, ref):
    if not ref:
        return "RAN"
    rfile = os.path.join(ref, name + ".signature")
    if not os.path.exists(rfile):
        return "NO-REF"
    dut = open(os.path.join(out, name, "DUT.signature")).read().split()
    exp = open(rfile).read().split()
    if dut == exp:
        return "PASS"
    bad = [i for i in range(max(len(dut), len(exp)))
           if i >= len(dut) or i >= len(exp) or dut[i] != exp[i]]
    return "FAIL (%d of %d words differ, first at word %d)" % (
        len(bad), len(exp), bad[0])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--suite", default=DEF_SUITE)
    ap.add_argument("--out", required=True)
    ap.add_argument("--tests", default="")
    ap.add_argument("--ref", default="")
    ap.add_argument("--sail", default=DEF_SAIL)
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--cov-report", default="",
                    help="collect xsim code coverage; one xcrg report per "
                         "test into this directory (for scripts/cov_merge.py)")
    ap.add_argument("--report", default="",
                    help="also write one line per test in the format of the "
                         "CMake regression (error.txt)")
    a = ap.parse_args()
    out = os.path.abspath(a.out)
    env_dirs = [os.path.join(HERE, "env"), os.path.join(a.suite, "env")]
    srcs = {}
    for s in SUITES:
        for f in sorted(glob.glob(os.path.join(a.suite, "rv64i_m", s,
                                               "src", "*.S"))):
            srcs[os.path.basename(f)[:-2]] = f
    for f in sorted(glob.glob(os.path.join(OWN_TESTS, "*.S"))):
        srcs[os.path.basename(f)[:-2]] = f
    if a.tests:
        srcs = {n: srcs[n] for n in a.tests.split(",")}
    skipped = [n for n, f in srcs.items() if test_defines(f) is None]
    for n in skipped:
        del srcs[n]

    cov_report = os.path.abspath(a.cov_report) if a.cov_report else ""
    if cov_report:
        shutil.rmtree(cov_report, ignore_errors=True)
    sim = build_sim(out, cov_report)
    ref = a.ref
    if a.ref:
        a.sail = ""
    if a.sail:
        cfg = sail_config(os.path.abspath(a.sail), out)
        ref = os.path.join(out, "ref")
    result = {}
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as ex:
        prep = {n: ex.submit(prepare, n, f, out, env_dirs)
                for n, f in srcs.items()}
        sims, sails = {}, {}
        for n, fut in prep.items():
            err = fut.result()
            if err:
                result[n] = err
            else:
                sims[n] = ex.submit(simulate, n, out, sim, cov_report)
                if a.sail:
                    sails[n] = ex.submit(sail_run, n, out,
                                         os.path.abspath(a.sail), cfg)
        for n, fut in sims.items():
            err = fut.result() or (sails[n].result() if n in sails else None)
            result[n] = err or compare(n, out, ref)
            if result[n].startswith("FAIL") and n in KNOWN_DEVIATIONS:
                result[n] = "KNOWN-DEVIATION (%s)" % KNOWN_DEVIATIONS[n]

    with open(os.path.join(out, "summary.txt"), "w") as f:
        for n in sorted(result):
            f.write("%-24s %s\n" % (n, result[n]))
        for n in skipped:
            f.write("%-24s SKIPPED (ISA %s)\n" % (n, ISA))
    print(open(os.path.join(out, "summary.txt")).read())
    if a.report:
        write_report(a.report, result)
    npass = sum(1 for v in result.values() if v == "PASS")
    nknown = sum(1 for v in result.values() if v.startswith("KNOWN"))
    print("SAILTEST: %d tests, %d pass, %d known deviations, %d fail, "
          "%d skipped" % (len(result), npass, nknown,
                          len(result) - npass - nknown, len(skipped)))


def write_report(path, result):
    """Lines as the directed tests write them, for collect_errors.cmake."""
    date = time.strftime("%m/%d/%y")
    with open(path, "w") as f:
        for n in sorted(result):
            v = result[n]
            ok = v == "PASS" or v.startswith("KNOWN")
            f.write("%s - sailtest %s (%s):   %s\n"
                    % (date, n, v, "Test ok" if ok else "Test FAIL"))


if __name__ == "__main__":
    main()

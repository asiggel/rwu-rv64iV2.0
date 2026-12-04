#!/usr/bin/env python3
"""Sail configuration for RV_NoPipeline from a Sail default configuration.

  make_sail_config.py sailtest/sail/share/sail-riscv/config/rv64d_v128_e64.json \\
                      <out>/sail.json

The DUT: RV64I + Zicsr + Zifencei, machine mode only, no CLINT, no PMP, misaligned
loads/stores/fetches trap. Memory as in sailtest/env/link.ld: RAM 0x0 to
0x400000 (I-Mem from 0x0, D-Mem data from 0x200000). Sail boots from its
ROM at dtb_address, which jumps to the ELF entry 0x0; the ROM is moved to
0x400000, out of the RAM. The simple interrupt generator (IO region at
0x500000) raises the machine external interrupt, as ICU0 does on the DUT
(env/model_test.h).
"""
import copy
import json
import re
import sys

# Zicntr: the DUT has cycle/instret (not time, see csr-illegal-01); Sail
# needs a CLINT for it, which the tests never use (Sail boot sets mtimecmp
# to all ones, so MTIP stays 0 as on the DUT, whose MTIP input is tied 0).
# Zifencei: FENCE.I is a no-op on the DUT (the CPU cannot write the I-Mem).
KEEP = {"Zicsr", "Zicntr", "Zifencei"}
ROM_BASE = 0x400000
RAM_BASE = 0x0
RAM_SIZE = 0x400000
SIG_BASE = 0x500000    # simple interrupt generator, env/model_test.h
CLINT_BASE = 0x600000  # unused CLINT, env/model_test.h


def load_jsonc(path):
    text = open(path).read()
    text = re.sub(r"^\s*//.*$", "", text, flags=re.M)
    text = re.sub(r",(\s*[}\]])", r"\1", text)
    return json.loads(text)


def hexval(v):
    return {"len": 64, "value": "0x%x" % v}


def main():
    c = load_jsonc(sys.argv[1])

    for name, ext in c["extensions"].items():
        if not isinstance(ext, dict):
            continue
        if "supported" in ext:
            ext["supported"] = name in KEEP
        for sub in ext.values():       # e.g. Stateen.Smstateen
            if isinstance(sub, dict) and "supported" in sub:
                sub["supported"] = False
    c["extensions"]["V"]["support_level"] = "Disabled"

    # EBREAK writes mtval = 0 (spec, trap cause table; allowed by the
    # privileged spec)
    c["base"]["xtval_nonzero"]["software_breakpoint"] = False
    # mhpmcounter3..31 / mhpmevent3..31 are read-only zero on the DUT
    c["base"]["writable_hpm_counters"]["value"] = "0x0"

    # no F/V: mstatus.FS/VS read-only zero
    c["base"]["mstatus"] = {"fs_legal_states": "ExtContext_Off",
                            "vs_legal_states": "ExtContext_Off"}

    mem = c["memory"]
    mem["pmp"].update({"count": 0, "usable_count": 0})
    mem["misaligned"]["exceptions"]["load_store"] = {"Some": "AlignmentException"}
    rom, io, ram = (copy.deepcopy(mem["regions"][i]) for i in (0, 1, -1))
    rom["base"] = hexval(ROM_BASE)
    ram["base"] = hexval(RAM_BASE)
    ram["size"] = hexval(RAM_SIZE)
    io["base"] = hexval(SIG_BASE)
    io["size"] = hexval(CLINT_BASE + 0xC000 - SIG_BASE)   # generator, CLINT
    mem["regions"] = [ram, rom, io]
    mem["dtb_address"] = hexval(ROM_BASE)

    plat = c["platform"]
    plat["clint"] = {"supported": True, "base": CLINT_BASE, "size": 0xC000}
    plat["simple_interrupt_generator"] = {"supported": True,
                                          "base": SIG_BASE}
    # cc_trap_csr (shared with Variant C, which has a CLINT) implements
    # mie.MSIE/MTIE and mip.MSIP/MTIP; in Variant A the inputs are tied 0.
    plat["interrupts"]["machine"]["software"]["supported"] = True
    plat["interrupts"]["machine"]["timer"]["supported"] = True

    json.dump(c, open(sys.argv[2], "w"), indent=2)
    print("written", sys.argv[2])


if __name__ == "__main__":
    main()

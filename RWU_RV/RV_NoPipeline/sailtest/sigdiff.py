#!/usr/bin/env python3
"""Show the differing 64-bit signature entries of one test.

  sigdiff.py <out> <test>

Signatures are 32-bit words (low word first); entry n is the n-th dword
from begin_signature (dword 0/1 = canary, own tests: sig_res from 2).
"""
import os
import sys

out, name = sys.argv[1], sys.argv[2]
dut = open(os.path.join(out, name, "DUT.signature")).read().split()
ref = open(os.path.join(out, "ref", name + ".signature")).read().split()


def dwords(w):
    return [w[i + 1] + w[i] if i + 1 < len(w) else w[i]
            for i in range(0, len(w), 2)]


d, r = dwords(dut), dwords(ref)
print("%5s  %-16s  %-16s" % ("dword", "DUT", "Sail"))
for i in range(max(len(d), len(r))):
    a = d[i] if i < len(d) else "-"
    b = r[i] if i < len(r) else "-"
    if a != b:
        print("%5d  %16s  %16s" % (i, a, b))

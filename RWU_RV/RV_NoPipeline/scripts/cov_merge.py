#!/usr/bin/env python3
"""Merge xsim statement coverage of several tests.

xcrg (Vivado 2024.2) segfaults when it merges more than one code-coverage
database, so every test gets its own xcrg HTML report and this script sums
the per-line hit counts of those reports.

Usage: cov_merge.py <report_root> <out_file> [src_filter ...]
  report_root : directory with one xcrg report per test
                (<report_root>/<test>/codeCoverageReport/file*.html)
  out_file    : text summary: per source file the statement score and
                the lines that no test executed
  src_filter  : only source paths containing one of these strings
"""
import glob
import html
import os
import re
import sys
from collections import defaultdict

ROW_RE = re.compile(
    r"<td class='lineTable'>(\d+)</td>\s*"
    r"<td class='lineTable'> <pre class='code(green|red|grey)'>([^<]*)</pre> </td>\s*"
    r"<td class='lineTable'>\s*(\d*)\s*</td>",
    re.S)
PATH_RE = re.compile(r"File Summary of (\S+)")


def main():
    root, out_file = sys.argv[1], sys.argv[2]
    filters = sys.argv[3:]
    hits = defaultdict(lambda: defaultdict(int))   # path -> line -> hits
    text = defaultdict(dict)                       # path -> line -> source
    tests = defaultdict(lambda: defaultdict(set))  # path -> line -> tests
    reports = sorted(glob.glob(os.path.join(root, "*", "codeCoverageReport")))
    for rep in reports:
        test = os.path.basename(os.path.dirname(rep))
        for fn in glob.glob(os.path.join(rep, "file*.html")):
            s = open(fn, encoding="utf-8", errors="replace").read()
            m = PATH_RE.search(s)
            if not m:
                continue
            path = m.group(1)
            if filters and not any(f in path for f in filters):
                continue
            for line, colour, src, cnt in ROW_RE.findall(s):
                if colour == "grey":
                    continue
                ln = int(line)
                n = int(cnt) if cnt else 0
                hits[path][ln] += n
                text[path][ln] = html.unescape(src).replace("&lt", "<")
                if n:
                    tests[path][ln].add(test)

    with open(out_file, "w") as f:
        f.write(f"Merged statement coverage of {len(reports)} tests\n\n")
        f.write(f"{'score':>6}  {'stmts':>5}  {'miss':>4}  file\n")
        rows = []
        for path in sorted(hits):
            total = len(hits[path])
            miss = sum(1 for n in hits[path].values() if n == 0)
            rows.append((path, total, miss))
            f.write(f"{100.0*(total-miss)/total:6.1f}  {total:5}  {miss:4}  {path}\n")
        for path, total, miss in rows:
            if not miss:
                continue
            f.write(f"\n=== {path}: {miss} of {total} statements never executed\n")
            for ln in sorted(hits[path]):
                if hits[path][ln] == 0:
                    f.write(f"  {ln:5}: {text[path][ln].strip()}\n")
    print(f"cov_merge: {len(reports)} reports -> {out_file}")


if __name__ == "__main__":
    main()

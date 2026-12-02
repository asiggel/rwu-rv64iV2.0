#!/bin/bash
#===============================================================================
# tapeout.sh -- tape-out data of RV_NoPipeline (cc_chip_top, X-FAB XH018):
#               GDS with seal ring and logo, its DRC, LVS/ERC of the die,
#               and everything that goes to X-FAB in one directory
#
# Usage:
#   ./scripts/tapeout/tapeout.sh [options]
#
# Options:
#   -n, --no-pv     no new DRC/LVS run: package the results of the last run
#                   (build_tapeout/pv, build_pv)
#   -j, --cpus N    CPUs per PV run (default 4)
#   -h, --help      show this help
#
# Steps:
#   1. ../08_rv64_tapeout.tcl (tclsh): tape-out top cell = cc_chip_top +
#      seal ring of the PDK + logo -> build_tapeout/<top>.gds, pad list
#   2. DRC on the tape-out GDS: ../pv/pv.sh -m drc -g <gds> -p <top>
#      (build_tapeout/pv, reports in syn/report_tapeout_drc)
#   3. LVS + ERC of the die: ../pv/pv.sh -m lvs (build_pv). The seal ring
#      and the logo hold no devices, LVS compares cc_chip_top
#   4. syn/x-fab-files/: GDS + checksums, LVS netlist, pad labels, pad list,
#      DRC/LVS/ERC reports, tapeout.rpt, README.txt
#
# syn/ is in .gitignore: everything here holds X-FAB layout and names (NDA).
#
# Before running:
#   ./scripts/innovus/innovus_post.sh -b (stage gds): cc_chip_top.gds,
#   cc_chip_top_lvs.v, cc_chip_top_labels.txt, and the logo box from
#   02a_rv64_power.tcl (cc_chip_top_tapeout_geom.txt)
#   XFAB_PATHS = local X-FAB path file (NDA): SEALRING_GDS, SEALRING_CELL,
#                SEALRING_ORIGIN, optional TAPEOUT_TOP, LOGO_* (see
#                xh018_paths_template.tcl), and all PV variables
#
# Exit code: 0 = DRC clean and LVS correct, 1 = the files are written but
#            the data is not clean (or a tool error), 2 = usage / environment
#===============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TCL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$PROJECT_ROOT/build_tapeout}"
INNOVUS_ROOT="${INNOVUS_ROOT:-$PROJECT_ROOT/build_innovus}"
PV_ROOT="${PV_ROOT:-$PROJECT_ROOT/build_pv}"
DELIVERY="${DELIVERY:-$PROJECT_ROOT/syn/x-fab-files}"
DESIGN_TOP=cc_chip_top

RUN_PV=1
CPUS=4

usage() { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--no-pv) RUN_PV=0 ;;
    -j|--cpus)  shift; CPUS="${1:?--cpus needs a number}" ;;
    -h|--help)  usage; exit 0 ;;
    *)          echo "ERROR: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [ -z "${XFAB_PATHS:-}" ] || [ ! -r "$XFAB_PATHS" ]; then
  echo "ERROR: XFAB_PATHS must point to the local X-FAB path file" >&2
  echo "       (template: $TCL_DIR/xh018_paths_template.tcl)" >&2
  exit 2
fi
for t in tclsh sha256sum md5sum; do
  command -v "$t" >/dev/null 2>&1 || { echo "ERROR: $t not found" >&2; exit 2; }
done

GDS="$INNOVUS_ROOT/${DESIGN_TOP}.gds"
for f in "$GDS" "$INNOVUS_ROOT/${DESIGN_TOP}_lvs.v" "$INNOVUS_ROOT/${DESIGN_TOP}_labels.txt" \
         "$INNOVUS_ROOT/${DESIGN_TOP}_tapeout_geom.txt"; do
  if [ ! -s "$f" ]; then
    echo "ERROR: $f not found -- run ./scripts/innovus/innovus_pnr.sh -b and" >&2
    echo "       ./scripts/innovus/innovus_post.sh -b (stage gds) first" >&2
    exit 2
  fi
done
if ! grep -q 'missing: 0' "$INNOVUS_ROOT/${DESIGN_TOP}_gds.rpt" 2>/dev/null; then
  echo "ERROR: $INNOVUS_ROOT/${DESIGN_TOP}_gds.rpt does not report 'missing: 0'" >&2
  exit 2
fi

TOP="$(printf 'source {%s}\nif {[info exists TAPEOUT_TOP]} {puts $TAPEOUT_TOP} else {puts %s_tapeout}\n' \
       "$XFAB_PATHS" "$DESIGN_TOP" | tclsh)"
[ -n "$TOP" ] || { echo "ERROR: could not read TAPEOUT_TOP from \$XFAB_PATHS" >&2; exit 2; }

mkdir -p "$BUILD_ROOT"
cd "$BUILD_ROOT" || exit 2
RC=0

# ------------------------------------------------------------------------
# 1. Tape-out GDS
# ------------------------------------------------------------------------
echo "=== [tapeout] 1/4 $TOP.gds: $DESIGN_TOP + seal ring + logo"
rm -f "$TOP.gds" tapeout.rpt "${DESIGN_TOP}_pins.txt"
tclsh "$TCL_DIR/08_rv64_tapeout.tcl" "$GDS" "$INNOVUS_ROOT/${DESIGN_TOP}_tapeout_geom.txt" \
      "$INNOVUS_ROOT/${DESIGN_TOP}_labels.txt"; trc=$?
if [ ! -s "$TOP.gds" ]; then
  echo "ERROR: $TOP.gds not written" >&2; exit 1
fi
[ $trc -ne 0 ] && RC=1
sed 's/^/    /' tapeout.rpt

# ------------------------------------------------------------------------
# 2./3. DRC of the tape-out GDS, LVS + ERC of the die
# ------------------------------------------------------------------------
if [ "$RUN_PV" -eq 1 ]; then
  echo "=== [tapeout] 2/4 DRC of $TOP.gds"
  BUILD_ROOT="$BUILD_ROOT/pv" PV_STEP=tapeout_drc \
    "$TCL_DIR/pv/pv.sh" -c -m drc -j "$CPUS" -g "$BUILD_ROOT/$TOP.gds" -p "$TOP" > drc.out 2>&1 || RC=1
  sed 's/^/    /' drc.out
  echo "=== [tapeout] 3/4 LVS + ERC of $DESIGN_TOP"
  "$TCL_DIR/pv/pv.sh" -m lvs -j "$CPUS" > lvs.out 2>&1 || RC=1
  sed 's/^/    /' lvs.out
else
  echo "=== [tapeout] 2-3/4 no PV run (--no-pv): results of the last run"
  for f in drc.out lvs.out; do
    if [ ! -s "$f" ]; then echo "ERROR: $BUILD_ROOT/$f missing -- run without --no-pv" >&2; exit 2; fi
    grep -qE '^PASS ' "$f" || RC=1
  done
  for f in "$BUILD_ROOT"/pv/drc_*.summary; do
    [ "$f" -nt "$TOP.gds" ] || { echo "    WARNING: $f is older than $TOP.gds"; RC=1; }
  done
  [ "$PV_ROOT/lvs.log" -nt "$GDS" ] || { echo "    WARNING: build_pv/lvs.log is older than $GDS"; RC=1; }
fi

# ------------------------------------------------------------------------
# 4. Delivery directory
# ------------------------------------------------------------------------
echo "=== [tapeout] 4/4 files for X-FAB in $DELIVERY"
rm -rf "$DELIVERY"
mkdir -p "$DELIVERY/reports"
cp -p "$TOP.gds" tapeout.rpt "${DESIGN_TOP}_pins.txt" "$DELIVERY/"
cp -p "$INNOVUS_ROOT/${DESIGN_TOP}_lvs.v" "$INNOVUS_ROOT/${DESIGN_TOP}_labels.txt" "$DELIVERY/"
for f in "$BUILD_ROOT"/pv/drc_*.summary; do
  [ -f "$f" ] && cp -p "$f" "$DELIVERY/reports/tapeout_$(basename "$f")"
done
for f in lvs.rep.cls erc.summary; do
  [ -f "$PV_ROOT/$f" ] && cp -p "$PV_ROOT/$f" "$DELIVERY/reports/"
done
cp -p drc.out lvs.out "$DELIVERY/reports/" 2>/dev/null
(cd "$DELIVERY" && sha256sum "$TOP.gds" > "$TOP.gds.sha256" && md5sum "$TOP.gds" > "$TOP.gds.md5")

REV="$(git -C "$PROJECT_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
DIRTY="$(git -C "$PROJECT_ROOT" status --porcelain 2>/dev/null | grep -q . && echo ' (uncommitted changes)')"
{
  echo "Tape-out data of RV_NoPipeline, X-FAB XH018"
  echo "written $(date '+%Y-%m-%d %H:%M') by scripts/tapeout/tapeout.sh, git $REV${DIRTY:-}"
  echo
  echo "Status: $([ $RC -eq 0 ] && echo 'DRC clean, LVS correct' || echo 'NOT CLEAN -- see reports/')"
  echo
  sed 's/^/  /' tapeout.rpt
  echo
  echo "Files:"
  printf '  %-36s %s\n' \
    "$TOP.gds"                 "layout, top cell $TOP" \
    "$TOP.gds.sha256, .md5"    "checksums of the GDS" \
    "${DESIGN_TOP}_pins.txt"   "pad list for the bond plan" \
    "${DESIGN_TOP}_labels.txt" "pad labels in the GDS (LVS ports)" \
    "${DESIGN_TOP}_lvs.v"      "LVS netlist of $DESIGN_TOP" \
    "tapeout.rpt"              "top cell, die, seal ring, logo" \
    "reports/"                 "DRC of the GDS, LVS + ERC of $DESIGN_TOP"
  echo
  echo "The two SRAM macros are X-FAB XIP: the GDS holds only their"
  echo "reference, X-FAB inserts the layout at the fab."
  echo
  echo "Checksum:"
  sed 's/^/  /' "$DELIVERY/$TOP.gds.sha256"
} > "$DELIVERY/README.txt"
ls -l "$DELIVERY" | sed 's/^/    /'

if [ $RC -eq 0 ]; then
  echo "PASS  tape-out data of $TOP in $DELIVERY"
else
  echo "FAIL  tape-out data of $TOP written to $DELIVERY, but not clean (see reports/)"
fi
exit $RC

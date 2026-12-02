#!/bin/bash
#===============================================================================
# pv.sh -- physical verification of RV_NoPipeline (cc_chip_top, X-FAB
#          XH018): DRC, LVS and ERC with Pegasus or Calibre
#
# Usage:
#   ./scripts/pv/pv.sh [options]
#
# Options:
#   -m, --mode M    drc | lvs | all (default: all)
#   -t, --tool T    pegasus | calibre (default: PV_TOOL from $XFAB_PATHS,
#                   else pegasus) -- the tool the PDK has rule decks for
#   -j, --cpus N    CPUs per run (default 4)
#   -g, --gds FILE  layout to check (default build_innovus/cc_chip_top.gds)
#   -p, --top CELL  top cell of that layout (default cc_chip_top); with a
#                   different top cell (tape-out GDS of tapeout.sh) only
#                   --mode drc is allowed
#   -c, --clean     delete build_pv/ before starting
#   -h, --help      show this help
#
# Steps:
#   1. inputs from Innovus (./scripts/innovus/innovus_post.sh -b, stage gds):
#      build_innovus/cc_chip_top.gds, cc_chip_top_lvs.v
#   2. Calibre LVS only: v2lvs converts the Verilog netlist to SPICE
#      (cc_chip_top_lvs.sp, includes the cell CDL)
#   3. ../05_rv64_pv.tcl writes the control files (drc_<n>.ctl, lvs.ctl)
#   4. DRC: one run per deck in DRC_RULES; LVS with ERC: one run
#   5. evaluate: DRC result count per deck, LVS MATCH/MISMATCH (Pegasus) or
#      CORRECT/INCORRECT (Calibre), ERC
#
# Results in build_pv/ (never in git: X-FAB rule names, paths, cells).
#
# Before running:
#   XFAB_PATHS = local X-FAB path file (NDA): DRC_RULES, LVS_RULES,
#                PV_SWITCHES, CDL_FILES, PV_TOOL
#
# Exit code: 0 = DRC clean and LVS correct, 1 = violations / mismatch /
#            tool error, 2 = usage / environment error
#===============================================================================

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TCL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$PROJECT_ROOT/build_pv}"
INNOVUS_ROOT="${INNOVUS_ROOT:-$PROJECT_ROOT/build_innovus}"
DESIGN_TOP=cc_chip_top

PV_MODE="all"
TOOL=""
GDS=""
LAYOUT_TOP="$DESIGN_TOP"
# Report folder syn/report_<step>; tapeout.sh sets its own
PV_STEP="${PV_STEP:-pv}"
CPUS=4
CLEAN=0

usage() { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -m|--mode)  shift; PV_MODE="${1:?--mode needs drc, lvs or all}" ;;
    -t|--tool)  shift; TOOL="${1:?--tool needs pegasus or calibre}" ;;
    -j|--cpus)  shift; CPUS="${1:?--cpus needs a number}" ;;
    -g|--gds)   shift; GDS="${1:?--gds needs a file}" ;;
    -p|--top)   shift; LAYOUT_TOP="${1:?--top needs a cell name}" ;;
    -c|--clean) CLEAN=1 ;;
    -h|--help)  usage; exit 0 ;;
    *)          echo "ERROR: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$PV_MODE" in drc|lvs|all) ;; *)
  echo "ERROR: unknown mode '$PV_MODE' (drc | lvs | all)" >&2; exit 2 ;;
esac
if [ "$LAYOUT_TOP" != "$DESIGN_TOP" ] && [ "$PV_MODE" != "drc" ]; then
  echo "ERROR: --top $LAYOUT_TOP: LVS compares $DESIGN_TOP only, use --mode drc" >&2
  exit 2
fi
if [ -z "${XFAB_PATHS:-}" ] || [ ! -r "$XFAB_PATHS" ]; then
  echo "ERROR: XFAB_PATHS must point to the local X-FAB path file" >&2
  echo "       (template: $TCL_DIR/xh018_paths_template.tcl)" >&2
  exit 2
fi
if ! command -v tclsh >/dev/null 2>&1; then
  echo "ERROR: tclsh not found" >&2; exit 2
fi
xfab_var() {
  printf 'source {%s}\nif {[info exists %s]} {puts [join $%s "\\n"]}\n' \
    "$XFAB_PATHS" "$1" "$1" | tclsh
}
[ -z "$TOOL" ] && TOOL="$(xfab_var PV_TOOL)"
[ -z "$TOOL" ] && TOOL="pegasus"
case "$TOOL" in pegasus|calibre) ;; *)
  echo "ERROR: unknown tool '$TOOL' (pegasus | calibre)" >&2; exit 2 ;;
esac
NEED="$TOOL"
[ "$TOOL" = "calibre" ] && [ "$PV_MODE" != "drc" ] && NEED="calibre v2lvs"
for t in $NEED; do
  if ! command -v "$t" >/dev/null 2>&1; then
    echo "ERROR: '$t' not in PATH (environment of the PV tool loaded?)" >&2
    exit 2
  fi
done

[ -z "$GDS" ] && GDS="$INNOVUS_ROOT/${DESIGN_TOP}.gds"
GDS="$(realpath -m "$GDS")"   # pv.sh works in BUILD_ROOT
LVS_V="$INNOVUS_ROOT/${DESIGN_TOP}_lvs.v"
for f in "$GDS" "$LVS_V"; do
  if [ ! -s "$f" ]; then
    echo "ERROR: $f not found -- run ./scripts/innovus/innovus_post.sh -b (stage gds)" >&2
    exit 2
  fi
done

[ "$CLEAN" -eq 1 ] && rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
cd "$BUILD_ROOT" || exit 2
source "$SCRIPT_DIR/../common/reports.sh"
publish_reports_on_exit "$PV_STEP" "$BUILD_ROOT" '*.summary' '*.log' lvs.rep lvs.rep.cls antenna.ratio
rm -f ./*.ctl ./*.results ./*.summary ./*.report ./*.log

# ------------------------------------------------------------------------
# 1. LVS source netlist
# ------------------------------------------------------------------------
SRC="$LVS_V"
if [ "$TOOL" = "calibre" ] && [ "$PV_MODE" != "drc" ]; then
  echo "=== [pv] v2lvs: Verilog -> SPICE"
  SRC="$BUILD_ROOT/${DESIGN_TOP}_lvs.sp"
  V2LVS_ARGS=(-v "$LVS_V" -o "$SRC" -s0 GND -s1 VDD)
  while read -r c; do [ -n "$c" ] && V2LVS_ARGS+=(-s "$c"); done < <(xfab_var CDL_FILES)
  if ! v2lvs "${V2LVS_ARGS[@]}" > v2lvs.log 2>&1 || [ ! -s "$SRC" ]; then
    echo "ERROR: v2lvs failed, see $BUILD_ROOT/v2lvs.log" >&2; exit 1
  fi
fi

# ------------------------------------------------------------------------
# 2. Control files
# ------------------------------------------------------------------------
tclsh "$TCL_DIR/05_rv64_pv.tcl" "$TOOL" "$GDS" "$SRC" "$LAYOUT_TOP" || exit 2

run_pv() {   # <drc|lvs> <control file> <log>
  if [ "$TOOL" = "calibre" ]; then
    calibre -"$1" -hier -turbo "$CPUS" "$2" < /dev/null > "$3" 2>&1
  else
    pegasus -"$1" -mt "$CPUS" "$2" < /dev/null > "$3" 2>&1
  fi
}

RC=0
# ------------------------------------------------------------------------
# 3. DRC
# ------------------------------------------------------------------------
if [ "$PV_MODE" != "lvs" ]; then
  for ctl in drc_*.ctl; do
    n="${ctl%.ctl}"
    echo "=== [pv] DRC $n ($TOOL)"
    run_pv drc "$ctl" "$n.log"; prc=$?
    # An aborted Pegasus run still writes a summary with "0 results":
    # check the exit code and the abort message first.
    if [ $prc -ne 0 ] || grep -qE 'finished abnormally|ABNORMAL EXIT' "$n.log"; then
      echo "    run aborted (exit $prc):"
      grep -E '^ERROR' "$n.log" | head -3 | sed 's/^/      /'
      RC=1; continue
    fi
    # Pegasus: "Total DRC Results : <n> (<n>)"; Calibre:
    # "TOTAL DRC Results Generated: <n> (<n>)"
    cnt="$(grep -iE 'TOTAL DRC Results Generated|Total.*DRC.*Result' "$n.summary" 2>/dev/null \
           | tail -1 | grep -oE '[0-9]+' | head -1)"
    deck="$(grep -iE '^ *(INCLUDE|include)' "$ctl" | tail -1 | sed 's/.*\///; s/[";]//g')"
    if [ -z "$cnt" ]; then
      echo "    $deck: no result count found, see $BUILD_ROOT/$n.summary, $n.log"
      RC=1
    else
      echo "    $deck: $cnt DRC result(s)"
      # Per rule; Pegasus caps the count per rule at 1000. Rules ending in
      # .DFM are recommendations (manufacturability), not counted as FAIL.
      grep -E '^RULECHECK ' "$n.summary" 2>/dev/null \
        | awk '{c=$(NF-2)} c+0>0 {printf "      %-14s %6d%s\n", $2, c, ($2 ~ /\.DFM$/ ? "  (DFM recommendation)" : "")}' \
        | sort -k2 -rn | head -20
      hard="$(grep -E '^RULECHECK ' "$n.summary" 2>/dev/null | awk '$2 !~ /\.DFM$/ {s+=$(NF-2)} END {print s+0}')"
      [ "$hard" != "0" ] && RC=1
    fi
  done
fi

# ------------------------------------------------------------------------
# 4. LVS + ERC
# ------------------------------------------------------------------------
if [ "$PV_MODE" != "drc" ]; then
  echo "=== [pv] LVS + ERC ($TOOL)"
  run_pv lvs lvs.ctl lvs.log; prc=$?
  if [ $prc -ne 0 ] || grep -qE 'finished abnormally|ABNORMAL EXIT' lvs.log; then
    echo "    LVS run aborted (exit $prc):"
    grep -E '^ERROR' lvs.log | head -3 | sed 's/^/      /'
    RC=1
  fi
  # Pegasus: "Comparison Run Result : MATCH | MISMATCH" in the log, report
  # lvs.rep.cls (the X-FAB deck names it); Calibre: CORRECT / INCORRECT
  if [ "$TOOL" = "pegasus" ]; then
    res="$(grep -m1 -oE 'Comparison Run Result *: *[A-Z]+' lvs.log | awk '{print $NF}')"
    rep="lvs.rep.cls"
  else
    res="$(grep -m1 -oE '\b(INCORRECT|CORRECT)\b' lvs.report 2>/dev/null)"
    rep="lvs.report"
  fi
  case "$res" in
    MATCH|CORRECT) echo "    LVS: $res" ;;
    "")            echo "    LVS: no result found (see $BUILD_ROOT/$rep, lvs.log)"; RC=1 ;;
    *)             echo "    LVS: $res (see $BUILD_ROOT/$rep)"; RC=1 ;;
  esac
  if [ "$TOOL" = "pegasus" ] && [ -f lvs.rep ]; then
    mal="$(grep -c 'Malformed device' lvs.rep)"
    [ "$mal" != "0" ] && echo "    extraction: $mal malformed device(s) in lvs.rep -- cells listed in LVS_BOX_CELLS are compared by pins only"
    # A new layout can use cell types that were not in the design before.
    # Malformed devices under the top cell come from single-use cells that
    # Pegasus flattened: find the instance at the reported location.
    box=" $(xfab_var LVS_BOX_CELLS | tr '\n' ' ') "
    new=""
    for c in $(awk '/^Warnings and errors of extraction for cell/{c=$NF} /Malformed device/{print c}' lvs.rep \
               | tr -d '"' | sort -u); do
      case "$box" in *" $c "*) ;; *) new="$new $c" ;; esac
    done
    [ -n "$new" ] && echo "    malformed devices in cells not in LVS_BOX_CELLS:$new"
  fi
  erc="$(grep -iE 'TOTAL ERC Results Generated|Total.*ERC.*Result' erc.summary 2>/dev/null \
         | tail -1 | grep -oE '[0-9]+' | head -1)"
  echo "    ERC: ${erc:-?} result(s) (erc.summary)"
  [ -n "$erc" ] && [ "$erc" != "0" ] && RC=1
fi

echo "--- results: $BUILD_ROOT (*.summary, *.results, antenna.ratio, lvs.rep.cls)"
if [ $RC -eq 0 ]; then
  echo "PASS  physical verification of $LAYOUT_TOP ($PV_MODE, $TOOL)"
else
  echo "FAIL  physical verification of $LAYOUT_TOP ($PV_MODE, $TOOL)"
fi
exit $RC

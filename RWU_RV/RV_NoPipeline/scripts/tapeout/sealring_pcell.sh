#!/bin/bash
#===============================================================================
# sealring_pcell.sh -- seal ring of cc_chip_top from the PDK PCell: Virtuoso
#                      (batch) places the seal ring PCell of the ChipPeriphery
#                      add-on around the die and streams it out as GDS
#
# Usage:
#   ./scripts/tapeout/sealring_pcell.sh <tapeout_geom.txt> <out.gds> <cell>
#     tapeout_geom.txt  die box (02a_rv64_power.tcl, build_innovus/)
#     out.gds           GDS written (top cell <cell>, ring at die origin)
#     cell              name of the top cell around the PCell instance
#
# Called by tapeout.sh when $XFAB_PATHS sets SEALRING_PCELL. Work area:
# $BUILD_ROOT/virtuoso (xkit project, default build_tapeout/virtuoso).
#
# From $XFAB_PATHS (NDA):
#   SEALRING_PCELL  {<library> <cell>} of the PCell (created by the add-on
#                   in the xkit project)
#   XKIT_TECH       X-FAB technology for xkit (e.g. the process name)
#   XKIT_MODULE     PDK module code (metal stack), e.g. the one of the
#                   tech LEF / stream map
#   XKIT_ADDON      name of the ChipPeriphery add-on for xkit --addon
#   X_DIR           optional, default $XFAB_ROOT
# PCell parameters: x/yDimension = die size, outline = inside (the die is
# the inside of the ring), origin = lower left (ring around (0,0)).
#
# Exit code: 0 = GDS written, 1 = Virtuoso/strmout error, 2 = usage
#===============================================================================

set -u
[ $# -eq 3 ] || { sed -n '2,/^#====/p' "$0" | sed 's/^# \{0,1\}//; /^====/d'; exit 2; }
GEOM="$(readlink -f "$1")"; OUT="$(readlink -m "$2")"; CELL="$3"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK="${BUILD_ROOT:-$PROJECT_ROOT/build_tapeout}/virtuoso"

[ -n "${XFAB_PATHS:-}" ] && [ -r "$XFAB_PATHS" ] || { echo "ERROR: XFAB_PATHS not set" >&2; exit 2; }
for t in virtuoso strmout tclsh perl; do
  command -v "$t" >/dev/null 2>&1 || { echo "ERROR: $t not found" >&2; exit 2; }
done
getv() { printf 'source {%s}\nif {[info exists %s]} {puts [set %s]}\n' "$XFAB_PATHS" "$1" "$1" | tclsh; }
PCELL="$(getv SEALRING_PCELL)"; TECH="$(getv XKIT_TECH)"; MOD="$(getv XKIT_MODULE)"
ADDON="$(getv XKIT_ADDON)"; XD="$(getv X_DIR)"; [ -n "$XD" ] || XD="$(getv XFAB_ROOT)"
read -r PLIB PCNAME <<< "$PCELL"
for v in PLIB PCNAME TECH MOD ADDON XD; do
  [ -n "${!v}" ] || { echo "ERROR: \$XFAB_PATHS: SEALRING_PCELL, XKIT_TECH, XKIT_MODULE, XKIT_ADDON needed" >&2; exit 2; }
done
read -r _ X0 Y0 X1 Y1 <<< "$(grep '^die ' "$GEOM")"
[ -n "${Y1:-}" ] || { echo "ERROR: $GEOM has no 'die' line" >&2; exit 2; }
W="$(echo "$X1 - $X0" | bc)"; H="$(echo "$Y1 - $Y0" | bc)"

# xkit project (once); xkit prints its own log
export X_DIR="$XD"
mkdir -p "$WORK"; cd "$WORK" || exit 2
if [ ! -f .cdsinit ] || ! grep -q "$ADDON" .cdsinit; then
  perl "$XD/x_all/cadence/xenv/xkit" -t "$TECH" -m "$MOD" --addon "$ADDON" -n < /dev/null > xkit.log 2>&1 \
    || { echo "ERROR: xkit failed, see $WORK/xkit.log" >&2; exit 1; }
fi
grep -q '^DEFINE SEALWORK ' cds.lib || echo "DEFINE SEALWORK ./SEALWORK" >> cds.lib

# The add-on creates the PCell library at Virtuoso start; the work library
# uses its technology (seal ring layers)
cat > sealring.il <<EOF
let((lib cv inst ok)
  ok = nil
  unless(ddGetObj("$PLIB" "$PCNAME") printf("SEALRING-ERROR PCell $PLIB/$PCNAME not found\n"))
  when(ddGetObj("$PLIB" "$PCNAME")
    lib = or(ddGetObj("SEALWORK") ddCreateLib("SEALWORK" "./SEALWORK"))
    techSetTechLibName(lib "$PLIB")
    cv = dbOpenCellViewByType("SEALWORK" "$CELL" "layout" "maskLayout" "w")
    inst = dbCreateParamInstByMasterName(cv "$PLIB" "$PCNAME" "layout" "I0" $X0:$Y0 "R0" 1
      list(list("xDimension" "string" "${W}u") list("yDimension" "string" "${H}u")
           list("outline" "string" "inside") list("origin" "boolean" t)))
    when(inst printf("SEALRING-BBOX %L\n" inst~>bBox) ok = t)
    printf("SEALRING-LIBPATH %s\n" ddGetObj("$PLIB")~>readPath)
    dbSave(cv) dbClose(cv))
  unless(ok printf("SEALRING-ERROR no instance\n"))
)
exit()
EOF
rm -f sealring.cdslog
virtuoso -nograph -log sealring.cdslog -replay sealring.il < /dev/null > virtuoso.out 2>&1
if ! grep -q '^\\o SEALRING-BBOX' sealring.cdslog || grep -q '^\\o SEALRING-ERROR' sealring.cdslog; then
  echo "ERROR: PCell not placed, see $WORK/sealring.cdslog" >&2; exit 1
fi
LIBPATH="$(sed -n 's/^\\o SEALRING-LIBPATH //p' sealring.cdslog | tail -1)"
LMAP="$LIBPATH/strmInOut.layertable"
[ -r "$LMAP" ] || { echo "ERROR: no stream layer table $LMAP" >&2; exit 1; }
rm -f "$OUT"
strmout -library SEALWORK -topCell "$CELL" -view layout -strmFile "$OUT" \
        -layerMap "$LMAP" -logFile strmout.log > /dev/null 2>&1
if [ ! -s "$OUT" ] || ! grep -q "'0' error(s)" strmout.log; then
  echo "ERROR: strmout failed, see $WORK/strmout.log" >&2; exit 1
fi
echo "sealring_pcell: $OUT, cell $CELL, PCell $PLIB/$PCNAME $(sed -n 's/^\\o SEALRING-BBOX //p' sealring.cdslog | tail -1)"

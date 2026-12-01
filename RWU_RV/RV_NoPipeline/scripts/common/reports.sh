#!/bin/bash
#===============================================================================
# reports.sh -- copy the relevant reports of a flow step to one place
#
# Sourced by the wrapper scripts (scripts/*/*.sh). Each step copies its
# reports and logs from its build directory to
#
#   $REPORT_ROOT/report_<step>/       default REPORT_ROOT = <RV_NoPipeline>/syn
#
# The build directories stay as they are (checkpoints, netlists, SPEF, SDF);
# report_<step>/ only holds what is read after a run. It is emptied before
# each copy, so it always shows the last run of that step.
#
# syn/ is in .gitignore: the reports hold X-FAB cell and layer names (NDA).
#
# Usage in a wrapper, after BUILD_ROOT is known:
#   source "$SCRIPT_DIR/../common/reports.sh"
#   publish_reports_on_exit <step> "$BUILD_ROOT" '<glob>' ['<glob>' ...]
# The copy runs when the wrapper exits, also after a failed run (the
# reports of a failure are the interesting ones). Globs are relative to the
# build directory and may contain directories (rail/*/results).
#===============================================================================

REPORT_ROOT="${REPORT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/syn}"

publish_reports() {   # <step> <src dir> <glob>...
  local step="$1" src="$2"; shift 2
  local dst="$REPORT_ROOT/report_$step" g f n=0
  [ -d "$src" ] || return 0
  rm -rf "$dst"
  mkdir -p "$dst" || return 0
  for g in "$@"; do
    # unquoted on purpose: the glob is expanded inside the build directory
    for f in $(cd "$src" && compgen -G "$g"); do
      [ -f "$src/$f" ] || continue
      mkdir -p "$dst/$(dirname "$f")"
      cp -p "$src/$f" "$dst/$f" && n=$((n + 1))
    done
  done
  echo "--- $n report file(s) copied to $dst"
}

publish_reports_on_exit() {   # <step> <src dir> <glob>...
  # Arguments are stored quoted, so globs are expanded at exit, not now.
  _PUBLISH_ARGS=$(printf '%q ' "$@")
  trap 'rc=$?; eval publish_reports $_PUBLISH_ARGS; exit $rc' EXIT
}

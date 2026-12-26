#!/usr/bin/env bash
# Runs every lock's check in order and prints one verdict line per lock.
#   ./run-all.sh            all fifteen
#   ./run-all.sh 05 08      only the locks whose folder starts with 05 or 08
set -uo pipefail
cd "$(dirname "$0")"

./setup/fixtures.sh >/dev/null || { echo "setup/fixtures.sh failed; run it by hand to see why"; exit 1; }

failed=0
summary=""
for dir in locks/*/; do
  name="$(basename "$dir")"
  if [ "$#" -gt 0 ]; then
    wanted=no
    for n in "$@"; do case "$name" in "$n"*) wanted=yes ;; esac; done
    [ "$wanted" = yes ] || continue
  fi
  printf '\n=== %s ===\n' "$name"
  if [ ! -x "$dir/check.sh" ]; then
    verdict="SKIPPED: no check.sh"
    echo "$verdict"
  else
    out="$("$dir/check.sh" 2>&1)"
    rc=$?
    printf '%s\n' "$out"
    verdict="$(printf '%s\n' "$out" | grep -E '^(ENFORCED|NOT ENFORCED|SHOWN|SKIPPED):' | tail -1)"
    [ -n "$verdict" ] || verdict="NOT ENFORCED: check.sh ended without a verdict (exit $rc)"
    [ "$rc" -eq 0 ] || failed=1
  fi
  summary="${summary}$(printf '%-20s %s' "$name" "$verdict")
"
done

printf '\n=== Summary ===\n%s' "$summary"
exit "$failed"

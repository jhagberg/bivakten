#!/usr/bin/env bash
# Körs av cron en gång per dag. Sätter status utifrån veckodag.
# OFF_DAYS i config.env styr vilka veckodagar du ska markeras som inaktiv.
#
# Veckodag: 1=mån 2=tis 3=ons 4=tor 5=fre 6=lör 7=sön

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${BIVAKTEN_CONFIG:-$SCRIPT_DIR/config.env}"
# shellcheck disable=SC1090
source "$CONFIG"

TODAY="$(date +%u)"

IFS=',' read -ra DAYS <<<"${OFF_DAYS:-${UPPSALA_DAYS:-}}"
OFF=0
for d in "${DAYS[@]}"; do
  [[ "$d" == "$TODAY" ]] && OFF=1
done

if (( OFF )); then
  "$SCRIPT_DIR/set-status.sh" off
else
  "$SCRIPT_DIR/set-status.sh" on
fi

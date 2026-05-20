#!/usr/bin/env bash
# Körs av cron en gång per dag. Sätter status utifrån veckodag.
# OFF_DAYS i config.env styr vilka veckodagar du ska markeras som inaktiv.
#
# Veckodag: 1=mån 2=tis 3=ons 4=tor 5=fre 6=lör 7=sön

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${BIVAKTEN_CONFIG:-$SCRIPT_DIR/config.env}"

require_safe_perms() {
  local f="$1" m
  [[ -e "$f" ]] || return 0
  m=$(ls -ld "$f" | awk '{print $1}')
  if [[ "${m:5:1}" == "w" || "${m:8:1}" == "w" ]]; then
    echo "Säkerhetsfel: $f är grupp/världen-skrivbar - chmod go-w $f" >&2
    exit 5
  fi
}
require_safe_perms "$CONFIG"

# shellcheck disable=SC1090
source "$CONFIG"

OFF_DAYS="${OFF_DAYS:-}"
if [[ -z "$OFF_DAYS" ]]; then
  echo "OFF_DAYS är inte satt i $CONFIG - inget att schemalägga" >&2
  exit 2
fi
if [[ ! "$OFF_DAYS" =~ ^[1-7](,[1-7])*$ ]]; then
  echo "OFF_DAYS måste vara siffror 1-7 separerade med komma (t.ex. '2,3') - fick: $OFF_DAYS" >&2
  exit 2
fi

TODAY="$(date +%u)"

IFS=',' read -ra DAYS <<<"$OFF_DAYS"
OFF=0
for d in "${DAYS[@]}"; do
  [[ "$d" == "$TODAY" ]] && OFF=1
done

if (( OFF )); then
  "$SCRIPT_DIR/set-status.sh" off
else
  "$SCRIPT_DIR/set-status.sh" on
fi

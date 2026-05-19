#!/usr/bin/env bash
# Sätter isActive=0 (av) eller 1 (på) hos svarmtelefonen.se via Självservice.
# Hämtar live zip-listan från servern först så webbredigeringar inte skrivs över.
# Om sessionen gått ut körs login.sh för att förnya PHPSESSID, sen retry.
#
# Usage: ./set-status.sh on|off [--dry-run]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${BIVAKTEN_CONFIG:-$SCRIPT_DIR/config.env}"

if [[ ! -f "$CONFIG" ]]; then
  echo "Hittar inte $CONFIG (kopiera config.env.example -> config.env)" >&2
  exit 2
fi
# shellcheck disable=SC1090
source "$CONFIG"

case "${1:-}" in
  on)  ACTIVE=1 ;;
  off) ACTIVE=0 ;;
  *)   echo "Usage: $0 on|off [--dry-run]" >&2; exit 64 ;;
esac

DRY_RUN=0
[[ "${2:-}" == "--dry-run" ]] && DRY_RUN=1

LOG_DIR="${BIVAKTEN_LOG_DIR:-$SCRIPT_DIR/log}"
mkdir -p "$LOG_DIR"
TS="$(date -Iseconds)"

UA="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36"
XS_URL="https://svarmtelefonen.se/v2/xselfservice.php"
XS_TMP="$(mktemp)"
trap 'rm -f "$XS_TMP"' EXIT

fetch_xs() {
  curl -sS -o "$XS_TMP" -w '%{http_code}' \
    -H "Cookie: PHPSESSID=${PHPSESSID:-}" \
    -H "User-Agent: $UA" \
    -H "X-Requested-With: XMLHttpRequest" \
    -H "Referer: https://svarmtelefonen.se/v2/index.php" \
    "$XS_URL"
}
XS_CODE=$(fetch_xs)

if [[ "$XS_CODE" != "200" ]]; then
  echo "[$TS] session utlöpt (HTTP $XS_CODE), kör login.sh..." \
    | tee -a "$LOG_DIR/status.log" >&2
  if "$SCRIPT_DIR/login.sh" "$CONFIG" >/dev/null; then
    # shellcheck disable=SC1090
    source "$CONFIG"
    XS_CODE=$(fetch_xs)
    if [[ "$XS_CODE" != "200" ]]; then
      echo "[$TS] login lyckades men sessionen är fortfarande död (HTTP $XS_CODE)" \
        | tee -a "$LOG_DIR/status.log" >&2
      exit 3
    fi
    echo "[$TS] session förnyad ok" | tee -a "$LOG_DIR/status.log"
  else
    echo "[$TS] login.sh failade - kontrollera .credentials" \
      | tee -a "$LOG_DIR/status.log" >&2
    exit 3
  fi
fi

LIVE_ZIPS=$(grep -oE 'zipList = \[[^]]*\]' "$XS_TMP" | grep -oE '[0-9]+' | paste -sd, -)

if [[ -z "$LIVE_ZIPS" ]]; then
  echo "[$TS] varning: zipList tom på servern, använder ZIPS i config.env" \
    | tee -a "$LOG_DIR/status.log" >&2
  USE_ZIPS="${ZIPS:-}"
  ZIP_SRC="config"
else
  USE_ZIPS="$LIVE_ZIPS"
  ZIP_SRC="server"
fi

if [[ -z "$USE_ZIPS" ]]; then
  echo "[$TS] ingen zip-lista tillgänglig - avbryter (skulle tömma listan på servern)" \
    | tee -a "$LOG_DIR/status.log" >&2
  exit 4
fi

ZIP_COUNT=$(awk -F',' '{print NF}' <<<"$USE_ZIPS")

if (( DRY_RUN )); then
  echo "[$TS] dry-run: isActive=$ACTIVE, $ZIP_COUNT zips (källa=$ZIP_SRC)"
  exit 0
fi

RESP=$(
  curl -sS -w '\n__HTTP__%{http_code}' \
    -X POST "$POST_URL" \
    -H "Cookie: PHPSESSID=$PHPSESSID" \
    -H "User-Agent: $UA" \
    -H "X-Requested-With: XMLHttpRequest" \
    -H "Referer: https://svarmtelefonen.se/v2/index.php" \
    --data-urlencode "isActive=$ACTIVE" \
    --data-urlencode "zips=$USE_ZIPS"
)

HTTP_CODE="${RESP##*__HTTP__}"
BODY="${RESP%__HTTP__*}"

echo "[$TS] isActive=$ACTIVE http=$HTTP_CODE zips=$ZIP_COUNT src=$ZIP_SRC body=${BODY:0:200}" \
  | tee -a "$LOG_DIR/status.log"

if [[ "$HTTP_CODE" != "200" ]]; then
  echo "Oväntat svar: HTTP $HTTP_CODE" >&2
  exit 4
fi

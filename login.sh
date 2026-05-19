#!/usr/bin/env bash
# Loggar in mot MemberCare via curl och skriver ny PHPSESSID till config.env.
# Exit 0 om sessionen förnyades, !=0 om login failade.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${1:-$SCRIPT_DIR/config.env}"
CREDS="$SCRIPT_DIR/.credentials"

if [[ ! -f "$CREDS" ]]; then
  echo "Saknar $CREDS. Skapa med USERNAME=... och PASSWORD=... och chmod 600." >&2
  exit 2
fi

# shellcheck disable=SC1090
source "$CREDS"
: "${USERNAME:?USERNAME saknas i .credentials}"
: "${PASSWORD:?PASSWORD saknas i .credentials}"

UA="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36"

JAR="$(mktemp)"
LOGIN_HTML="$(mktemp)"
trap 'rm -f "$JAR" "$LOGIN_HTML"' EXIT

# 1. Följ redirect-kedjan svarmtelefonen -> MemberCare login-form.
FINAL=$(
  curl -sS -c "$JAR" -b "$JAR" -L -A "$UA" \
    -o "$LOGIN_HTML" \
    -w '%{url_effective}' \
    "https://svarmtelefonen.se/v2/login.php"
)

if [[ "$FINAL" != *"Account/Login"* ]]; then
  echo "Oväntad slutdestination: $FINAL" >&2
  exit 1
fi

# 2. Extrahera __RequestVerificationToken + ReturnUrl via Python (HTML-entity-dekodning).
read -r TOKEN RETURN_URL < <(
  python3 - "$LOGIN_HTML" <<'PY'
import sys, re, html
t = open(sys.argv[1]).read()
def f(name):
    m = re.search(rf'<input[^>]*\bname=["\']{name}["\'][^>]*\bvalue=["\']([^"\']*)["\']', t)
    if not m:
        m = re.search(rf'<input[^>]*\bvalue=["\']([^"\']*)["\'][^>]*\bname=["\']{name}["\']', t)
    return html.unescape(m.group(1)) if m else ''
print(f('__RequestVerificationToken'), f('ReturnUrl'))
PY
)

if [[ -z "$TOKEN" || -z "$RETURN_URL" ]]; then
  echo "Kunde inte hitta __RequestVerificationToken/ReturnUrl i login-sidan" >&2
  exit 1
fi

# 3. POST login - curl följer redirects tillbaka till svarmtelefonen.se.
AFTER_CODE=$(
  curl -sS -c "$JAR" -b "$JAR" -L -A "$UA" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    -H "Referer: $FINAL" \
    -H "Origin: https://biodlarna-login.membercare.se" \
    --data-urlencode "ReturnUrl=$RETURN_URL" \
    --data-urlencode "Username=$USERNAME" \
    --data-urlencode "Password=$PASSWORD" \
    --data-urlencode "RememberLogin=true" \
    --data-urlencode "button=login" \
    --data-urlencode "__RequestVerificationToken=$TOKEN" \
    -o /dev/null \
    -w '%{http_code}' \
    "$FINAL"
)

if [[ "$AFTER_CODE" != "200" ]]; then
  echo "Login POST -> HTTP $AFTER_CODE" >&2
  exit 1
fi

PHPSESSID=$(awk '$1=="svarmtelefonen.se" && $6=="PHPSESSID" {print $7}' "$JAR")
if [[ -z "$PHPSESSID" ]]; then
  echo "Ingen PHPSESSID i cookie jar efter login (fel credentials?)" >&2
  exit 1
fi

# 4. Verifiera mot xselfservice.php
VER_CODE=$(
  curl -sS -A "$UA" \
    -H "Cookie: PHPSESSID=$PHPSESSID" \
    -H "X-Requested-With: XMLHttpRequest" \
    -H "Referer: https://svarmtelefonen.se/v2/index.php" \
    -o /dev/null -w '%{http_code}' \
    "https://svarmtelefonen.se/v2/xselfservice.php"
)

if [[ "$VER_CODE" != "200" ]]; then
  echo "Session accepterades inte av xselfservice.php (HTTP $VER_CODE)" >&2
  exit 1
fi

# 5. Skriv till config.env
python3 - "$CONFIG" "$PHPSESSID" <<'PY'
import sys, re
from pathlib import Path
path, new = Path(sys.argv[1]), sys.argv[2]
t = path.read_text()
nt, n = re.subn(r'^PHPSESSID=.*$', f'PHPSESSID="{new}"', t, count=1, flags=re.M)
if n == 0:
    nt = t + f'\nPHPSESSID="{new}"\n'
path.write_text(nt)
PY

echo "$PHPSESSID"

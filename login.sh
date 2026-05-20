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

# Vägra köra om någon annan kan skriva till credentials- eller config-filen.
require_safe_perms() {
  local f="$1" m
  [[ -e "$f" ]] || return 0
  m=$(ls -ld "$f" | awk '{print $1}')
  if [[ "${m:5:1}" == "w" || "${m:8:1}" == "w" ]]; then
    echo "Säkerhetsfel: $f är grupp/världen-skrivbar - chmod go-w $f" >&2
    exit 5
  fi
}
require_safe_perms "$CREDS"
require_safe_perms "$CONFIG"

# Parsa .credentials utan `source` - så lösenord med $/`/\ inte bryts eller exekveras.
USERNAME=""
PASSWORD=""
while IFS='=' read -r _key _value || [[ -n "$_key" ]]; do
  _key="${_key#"${_key%%[![:space:]]*}"}"
  _key="${_key%"${_key##*[![:space:]]}"}"
  [[ -z "$_key" || "${_key:0:1}" == "#" ]] && continue
  # Trimma en omgång omslutande citattecken (matchar bash-source-semantik).
  _value="${_value%\"}"; _value="${_value#\"}"
  _value="${_value%\'}"; _value="${_value#\'}"
  case "$_key" in
    USERNAME) USERNAME="$_value" ;;
    PASSWORD) PASSWORD="$_value" ;;
  esac
done < "$CREDS"

if [[ -z "$USERNAME" || -z "$PASSWORD" ]]; then
  echo "USERNAME eller PASSWORD saknas i $CREDS" >&2
  exit 2
fi

# Default UA om config.env inte sätter en.
UA_DEFAULT="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36"
UA="$UA_DEFAULT"
if [[ -f "$CONFIG" ]]; then
  # Snabb-grep efter UA i config.env utan att source:a (kan innehålla bash-syntax).
  _ua_line=$(grep -E '^[[:space:]]*UA=' "$CONFIG" | tail -1 || true)
  if [[ -n "$_ua_line" ]]; then
    _ua_val="${_ua_line#*=}"
    _ua_val="${_ua_val%\"}"; _ua_val="${_ua_val#\"}"
    _ua_val="${_ua_val%\'}"; _ua_val="${_ua_val#\'}"
    [[ -n "$_ua_val" ]] && UA="$_ua_val"
  fi
fi

JAR="$(mktemp)"
LOGIN_HTML="$(mktemp)"
BODY_FILE="$(mktemp)"
chmod 600 "$JAR" "$LOGIN_HTML" "$BODY_FILE"
trap 'rm -f "$JAR" "$LOGIN_HTML" "$BODY_FILE"' EXIT

# 1. Följ redirect-kedjan svarmtelefonen -> MemberCare login-form.
FINAL=$(
  curl -sS --fail-with-body --connect-timeout 10 --max-time 30 \
    -c "$JAR" -b "$JAR" -L -A "$UA" \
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

# 3. Skriv URL-encoded form-body till temp-fil så lösenordet inte syns i `ps`.
RETURN_URL="$RETURN_URL" USERNAME="$USERNAME" PASSWORD="$PASSWORD" TOKEN="$TOKEN" \
python3 <<'PY' > "$BODY_FILE"
import os, sys, urllib.parse
sys.stdout.write(urllib.parse.urlencode({
    "ReturnUrl": os.environ["RETURN_URL"],
    "Username": os.environ["USERNAME"],
    "Password": os.environ["PASSWORD"],
    "RememberLogin": "true",
    "button": "login",
    "__RequestVerificationToken": os.environ["TOKEN"],
}))
PY

# 4. POST login - curl följer redirects tillbaka till svarmtelefonen.se.
AFTER_CODE=$(
  curl -sS --connect-timeout 10 --max-time 30 \
    -c "$JAR" -b "$JAR" -L -A "$UA" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    -H "Referer: $FINAL" \
    -H "Origin: https://biodlarna-login.membercare.se" \
    --data "@$BODY_FILE" \
    -o /dev/null \
    -w '%{http_code}' \
    "$FINAL"
)

if [[ "$AFTER_CODE" != "200" ]]; then
  echo "Login POST -> HTTP $AFTER_CODE (fel lösenord eller MemberCare-ändring)" >&2
  exit 1
fi

PHPSESSID=$(awk '$1=="svarmtelefonen.se" && $6=="PHPSESSID" {print $7}' "$JAR")
if [[ -z "$PHPSESSID" ]]; then
  echo "Ingen PHPSESSID i cookie jar efter login (fel credentials?)" >&2
  exit 1
fi

# 5. Verifiera mot xselfservice.php
VER_CODE=$(
  curl -sS --connect-timeout 10 --max-time 30 -A "$UA" \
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

# 6. Skriv PHPSESSID till config.env via env var (inte argv -> inte synligt i `ps`).
PHPSESSID="$PHPSESSID" CONFIG_PATH="$CONFIG" python3 <<'PY'
import os, re
from pathlib import Path
path = Path(os.environ["CONFIG_PATH"])
new = os.environ["PHPSESSID"]
t = path.read_text()
nt, n = re.subn(r'^PHPSESSID=.*$', f'PHPSESSID="{new}"', t, count=1, flags=re.M)
if n == 0:
    nt = t + f'\nPHPSESSID="{new}"\n'
path.write_text(nt)
PY

echo "Session förnyad" >&2

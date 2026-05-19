# bivakten

Schemalägg din tillgänglighet i [Svärmtelefonen](https://svarmtelefonen.se/)
från cron på en liten server. Sätter `isActive=0` automatiskt de veckodagar du
inte kan ta samtal — och `isActive=1` övriga dagar.

> 🇬🇧 In English: [README.md](README.md).

## Varför

Svärmtelefonen ringer ut bisvärms-samtal till svärmfångare baserat på vilka
postnummer du valt i Självservice. Reser du till jobbet, är på sjukhus eller
hemma med ungar fasta veckodagar vill du förmodligen avaktivera dig de dagarna
utan att behöva komma ihåg att logga in och bocka ur rutan.

Det här är ett litet shell-skript (ingen Docker, ingen daemon) som loggar in
via MemberCare en gång och sedan POSTar till samma endpoint som
Självservice-sidan använder.

## Krav

- `bash`, `curl`, `python3` (används bara för HTML-parsning — stdlib, inga
  pip-beroenden), `cron`
- Ett fungerande Svärmtelefonen-konto med dina postnummer redan satta via
  Självservice på webben

## Kom igång

```bash
git clone https://github.com/DITT_USER/bivakten.git
cd bivakten

# 1. Inloggningsuppgifter (din MemberCare-login)
cp .credentials.example .credentials
$EDITOR .credentials              # USERNAME + PASSWORD
chmod 600 .credentials

# 2. Konfig (främst vilka veckodagar du ska vara av)
cp config.env.example config.env
$EDITOR config.env                # OFF_DAYS, t.ex. "2,3" för tisdag+onsdag

# 3. Första loginen (skriver PHPSESSID till config.env)
./login.sh
./set-status.sh on --dry-run      # ska skriva "N zips (källa=server)"
```

## Schemalägg med cron

```bash
(crontab -l 2>/dev/null; echo "0 6 * * * $PWD/schedule.sh >/dev/null 2>&1") | crontab -
```

Körs varje dag kl 06:00, kallar `set-status.sh off` på `OFF_DAYS` och
`set-status.sh on` övriga dagar.

## Filer

| Fil | Syfte |
|---|---|
| `set-status.sh` | Sätter `isActive=0|1`. Förnyar sessionen via `login.sh` vid 302. |
| `login.sh` | curl-baserad MemberCare-login. Skriver ny PHPSESSID till `config.env`. |
| `schedule.sh` | cron-entry; väljer on/off utifrån `OFF_DAYS` och dagens veckodag. |
| `config.env` | Lokal konfig — PHPSESSID, ZIPS, OFF_DAYS, POST_URL. Gitignored. |
| `.credentials` | Lokala uppgifter, `chmod 600`. Gitignored. |
| `log/status.log` | Append-only log för varje körning. |

## Hur det funkar

1. Självservice-formuläret (`xselfservice.php`) postar `isActive` + `zips` till
   `postSelfService.php`. POSTar du *utan* `zips` så **tömmer** servern din
   postnummerlista — därför läser `set-status.sh` alltid din nuvarande
   zip-lista från live-formuläret först och spelar tillbaka den.
2. Sessionen är en vanlig PHP `PHPSESSID`-cookie. Servern binder den till din
   User-Agent, så alla anrop använder en Chrome-UA-sträng.
3. När `PHPSESSID` löper ut anropar `set-status.sh` `login.sh`, som går igenom
   OAuth-code-flödet mot `biodlarna-login.membercare.se` (HTML-scrape + curl)
   och skriver tillbaka en färsk PHPSESSID till `config.env`.
4. Om login failar (fel lösenord, MemberCare har ändrat sig, etc.) exitar
   skriptet med non-zero och loggar orsaken; cron mailar dig om `MAILTO=` är
   satt i crontab.

## Varningar

- Att spara MemberCare-lösenordet i en fil är trade-offen. Begränsa med
  `chmod 600` och kör bara på en maskin du litar på. Vill du inte alls så kan
  du köra login-flödet manuellt en gång (curl direkt) och klistra in PHPSESSID
  i `config.env` — resten av pipelinen behöver inga credentials efter det.
- Det här är en inofficiell integration. Den kommer gå sönder den dag
  Svärmtelefonen eller MemberCare ändrar sitt login-flöde eller HTML.
- Använd på egen risk; se `LICENSE`.

## Licens

MIT — se [LICENSE](LICENSE).

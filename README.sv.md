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

- `bash`, `curl`, `python3` — Python används för HTML/JS-parsning,
  URL-encoding av login-formuläret och in-place-uppdatering av `config.env`.
  Bara stdlib, inga pip-beroenden.
- En schemaläggare — `cron` på Linux/macOS, Task Scheduler på Windows
- Ett fungerande Svärmtelefonen-konto med dina postnummer redan satta via
  Självservice på webben

## Plattformar

### Linux

Funkar direkt på alla distros som har `bash`, `curl` och `python3` — dvs alla.
`cron` är oftast förinstallerat; annars: `sudo apt install cron` /
`sudo dnf install cronie`.

### macOS

Funkar på macOS med `python3` installerat (system-Python togs bort i macOS
13+ — `brew install python` eller använd den python3 som följer med Xcode
CLI-tools). System-`bash` är version 3.2 (Apple uppdaterar inte av
licensskäl) men allt i det här repot kör fint på det. Tidsformatet använder
portabla `%z` så inget GNU `coreutils`-beroende behövs. Cron-daemonen är
"deprecated" av Apple men funkar fortfarande; vill du i stället hellre wrappa
`schedule.sh` i en `launchd`-plist, se `man launchd.plist`.

### Windows

Två rimliga alternativ:

1. **WSL2 (rekommenderat).** Installera Ubuntu via Microsoft Store, följ sedan
   Linux-instruktionerna ordagrant inne i WSL. Cron i WSL2 körs bara så länge
   WSL-instansen är igång, så antingen håll en terminal öppen eller lägg in
   `wsl ~/bivakten/schedule.sh` som ett dagligt **Task Scheduler**-jobb som
   startar WSL.
2. **Git Bash + Task Scheduler.** Installera [Git for
   Windows](https://gitforwindows.org/) (du får `bash`, `curl`, `python3`),
   klona repot, kör setup-stegen i en Git Bash-terminal. Sen i Task Scheduler:
   skapa ett dagligt jobb som kör:
   ```
   Program:   C:\Program Files\Git\bin\bash.exe
   Arguments: -lc "/c/Users/<du>/bivakten/schedule.sh"
   ```
   Sätt "Run whether user is logged in or not" om du vill att det ska köra
   även när du loggat ut.

## Kom igång

```bash
git clone https://github.com/DITT_USER/bivakten.git
cd bivakten

# 1. Inloggningsuppgifter (din MemberCare-login). `install -m 600` skapar
#    filen atomärt med 0600 - den är aldrig världsläsbar.
install -m 600 .credentials.example .credentials
$EDITOR .credentials              # USERNAME + PASSWORD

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

Tips: lägg `MAILTO=du@exempel.se` överst i din crontab. Då mailar cron dig
varje gång en körning ger non-zero exit (utlöpt MemberCare-session, nätfel
etc.) så tysta fel inte missas.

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

- Att spara MemberCare-lösenordet i en fil är trade-offen. Filen är `0600` och
  gitignored; kör bara på en maskin du litar på. Vill du inte alls så kan du
  köra login-flödet manuellt en gång (curl direkt) och klistra in PHPSESSID i
  `config.env` — resten av pipelinen behöver inga credentials efter det.
- `config.env` sourceras som bash, och `.credentials` parsas rad för rad. Båda
  läses/exekveras med din användares rättigheter — samäg inte filerna med
  någon som kan skriva till dem.
- Det här är en inofficiell integration. Den kommer gå sönder den dag
  Svärmtelefonen eller MemberCare ändrar sitt login-flöde eller HTML.
- Använd på egen risk; se `LICENSE`.

## Licens

MIT — se [LICENSE](LICENSE).

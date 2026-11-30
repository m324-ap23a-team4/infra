# infra – Docker Compose und Runbook

Der lokale Stack startet MS1 (Ortschaften), MS2 (Immobilien) und je eine PostgreSQL-Datenbank pro Service.

## Einrichtung

Voraussetzungen sind Git, Zugriff auf die drei Repos und eine laufende Docker-Engine mit Docker Compose v2 im Modus für Linux-Container. Die Ports 3001, 3002, 5433 und 5434 müssen frei sein.

Die drei Repos als Nachbarordner auschecken. Sind sie bereits ausgecheckt, direkt in `infra` wechseln.

```sh
git clone https://github.com/m324-ap23a-team4/infra.git
git clone https://github.com/m324-ap23a-team4/ms1.git
git clone https://github.com/m324-ap23a-team4/ms2.git
cd infra
```

Unter PowerShell `Copy-Item .env.example .env` ausführen, unter Bash `cp .env.example .env`. Die Beispielwerte sind für den lokalen Betrieb. Für eigene lokale Passwörter Buchstaben, Ziffern, Bindestriche oder Unterstriche verwenden, damit sie unverändert in die Datenbank-URLs passen.

## Start und Kontrolle

```sh
docker compose config --quiet
docker compose up --build --wait --wait-timeout 120
docker compose ps
curl.exe --fail --show-error http://127.0.0.1:3001/health
curl.exe --fail --show-error http://127.0.0.1:3002/health
```

Unter macOS oder Linux `curl` verwenden. `docker compose ps` zeigt vier laufende, gesunde Container. Beide Endpunkte antworten mit HTTP 200, `status: ok` und der jeweiligen Service-ID `ms1` bzw. `ms2`.

Die Datenbanken sind über das interne Compose-Netz erreichbar. Für lokale DB-Tests sind MS1s PostgreSQL unter `127.0.0.1:5433` und MS2s PostgreSQL unter `127.0.0.1:5434` erreichbar. MS2 ruft MS1 dort über `http://ms1:3000` auf.

## Fehlerbehebung und Stopp

- Bei Buildfehlern prüfen, ob `../ms1/Dockerfile` und `../ms2/Dockerfile` vorhanden sind.
- Bei Startfehlern zuerst `docker compose ps -a` und `docker compose logs --tail=100` ausführen.
- Ein bereits initialisiertes PostgreSQL-Volume behält sein ursprüngliches Passwort. Nach einer Änderung in `.env` das bisherige Passwort wiederherstellen oder das Passwort in PostgreSQL ändern.
- `docker compose down` stoppt den Stack und behält die Daten in den benannten Volumes.

**Verantwortung:** Team Ops (Loris & Cedric)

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

## AWS-Deployment (P4)

`infra` verwaltet das Deployment beider Services zentral. Compose beschreibt den gemeinsamen Stack inklusive Datenbanken, Netzwerk und Healthchecks. Die CI in `ms1` und `ms2` baut und publiziert die Images auf GHCR. Auf EC2 laufen die bereits publizierten Artefakte aus P3. Der jeweilige Image-Tag steht im Container als `APP_VERSION` bereit.

### Einmalige Einrichtung

- Zwei EC2-Hosts mit Docker Compose v2, Zugriff auf die GHCR-Pakete und einem SSH-Deploy-User mit Docker-Zugriff bereitstellen. Bei privaten Paketen auf EC2 vorher einen GHCR-Lesezugang für diesen User konfigurieren.
- In GitHub unter **Settings → Environments** `staging` und `production` vor dem ersten Lauf einrichten. In `production` **Required reviewers** aktivieren. Die Production-Secrets ausschliesslich im Production-Environment hinterlegen.
- Je Environment die Secrets `SSH_HOST`, `SSH_USER`, `SSH_PRIVATE_KEY`, `MS1_DB_PASSWORD` und `MS2_DB_PASSWORD` setzen. Für DB-Passwörter nur Buchstaben, Ziffern, Bindestriche und Unterstriche verwenden, damit sie direkt in der Datenbank-URL funktionieren.
- Je Environment die Variable `SSH_KNOWN_HOSTS` mit dem über einen vertrauenswürdigen Zugang geprüften Host-Key für `SSH_HOST` und `DEPLOY_PUBLIC_HOST` mit dem öffentlichen DNS-Namen oder der IPv4-Adresse für die Healthchecks setzen.
- Für private GHCR-Pakete in den Paket-Einstellungen unter **Manage Actions access** dem Repo `infra` Leserechte für beide Images geben. Der Staging-Job löst `latest` mit seinem kurzlebigen Workflow-Token auf.
- In den Security Groups SSH und die Web-API-Ports 3001 und 3002 für den Deploy-Runner erreichbar machen. PostgreSQL bleibt im Compose-Netz `immo-net`.

### Ausrollen und kontrollieren

1. Bei einem Push auf `main` sowie beim manuellen Standardwert `latest` ermittelt Staging für beide Images den veröffentlichten SHA-Tag. Der Workflow prüft, dass der SHA-Tag auf denselben GHCR-Manifest-Digest zeigt wie das ausgewählte `latest`. Unter **Actions → Deploy to AWS → Run workflow** mit Branch `main` sind auch konkrete `sha-<7>`-Tags möglich.
2. Staging zieht die Images, wartet auf die Container-Healthchecks und führt danach vom Runner aus den verpflichtenden Smoke-Test `scripts/smoke-test.sh <host> <ms1-tag> <ms2-tag>` aus. Er prüft beide `/health`-Endpunkte inklusive `version` gleich dem deployten Tag, `GET /ortschaften` (JSON-Array) und den Validierungspfad ms2 → ms1 (`POST /immobilien` mit unbekannter UUID muss 400 «existiert nicht in MS1» liefern). Dabei wird nichts gespeichert. Fehlt das Skript oder scheitert eine Prüfung, wird der Job rot und Production ist blockiert.
3. Nach erfolgreichem Staging und Reviewer-Freigabe verwendet Production dasselbe Tag-Paar. Die Job Summary hält den Infra-Commit, die Image-Tags und die Smoke-Test-URLs fest.

Auf dem Zielhost im Deploy-Verzeichnis prüfen:

```sh
cd ~/m324-deploy
docker compose -f docker-compose.prod.yml ps
docker compose -f docker-compose.prod.yml images
docker compose -f docker-compose.prod.yml logs --tail=100
```

Die Pipeline legt auf EC2 eine nur für den Deploy-User lesbare `.env` mit Tags und Datenbankpasswörtern an. Zugangsdaten gehören weder ins Repo noch in Tickets oder Logs.

### Smoke-Test lokal

```sh
./scripts/smoke-test.sh <host> [ms1-version] [ms2-version]
./scripts/smoke-test.sh localhost sha-1a2b3c4 sha-5d6e7f8
```

Ohne Versionen werden diese nur angezeigt. Der Test bricht beim ersten Fehler mit Exit-Code 1 ab.

### Rollback

**Voraussetzung:** Beide Tags müssen auf Images zeigen, deren `GET /health` ein `version`-Feld liefert. Das sind alle Images ab ms1#10 und ms2#8. Ältere Images melden keine Version, der Smoke-Test schlägt dann fehl und blockiert den Rollback. Zusätzlich müssen die Images mit dem vorhandenen Datenbankschema kompatibel sein.

Im manuellen Workflow die beiden zuletzt funktionierenden Tags aus der Job Summary eintragen. Der Rollback läuft über Staging und die Production-Freigabe. Ein späterer Push auf `main` löst `latest` erneut auf. Die DB-Volumes bleiben dabei bestehen. Die gewählten Images müssen mit dem vorhandenen Datenbankschema kompatibel sein.

## Monitoring-Stack (`Z3-2`, Prometheus & Grafana)

Das Compose-Overlay `docker-compose.monitoring.yml` startet Prometheus (`:9090`) und Grafana (`:3000`) im selben `immo-net`-Netzwerk und scrapt automatisch `ms1:3000/metrics` und `ms2:3000/metrics`. Das Dashboard *M324 Immobilienplattform – Monitoring* wird automatisch provisioniert.

```sh
# Lokal (mit docker-compose.yml) oder auf AWS (mit docker-compose.prod.yml):
GRAFANA_ADMIN_PASSWORD=<eigenes_passwort> docker compose -f docker-compose.prod.yml -f docker-compose.monitoring.yml up -d
```

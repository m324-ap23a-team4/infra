#!/usr/bin/env bash
# Smoke-Test nach jedem Deployment (team#33).
#
# Prüft von aussen, ob ms1 und ms2 auf einer Umgebung wirklich funktionieren.
# Schreibt nichts in die Datenbanken (der POST wird absichtlich abgelehnt).
#
# Verwendung (Argumente oder Umgebungsvariablen, Argumente haben Vorrang):
#   ./scripts/smoke-test.sh <host> [ms1-version] [ms2-version]     # so ruft deploy.yml es auf
#   ./scripts/smoke-test.sh 1.2.3.4 sha-1a2b3c4 sha-5d6e7f8
#   BASE_HOST=1.2.3.4 MS1_VERSION=sha-1a2b3c4 ./scripts/smoke-test.sh
#
# Variablen:
#   BASE_HOST     (Pflicht) IP oder Hostname der Umgebung
#   MS1_PORT      Port von ms1 (Standard 3001)
#   MS2_PORT      Port von ms2 (Standard 3002)
#   MS1_VERSION   erwartete Version in ms1 /health (optional, z. B. sha-1a2b3c4)
#   MS2_VERSION   erwartete Version in ms2 /health (optional)
#   RETRIES       Versuche, bis /health erreichbar ist (Standard 20)
#   RETRY_DELAY   Sekunden zwischen den Versuchen (Standard 3)
#
# Bricht beim ersten fehlgeschlagenen Check sofort mit Exit-Code 1 ab (0 = alle Checks grün).
set -euo pipefail

BASE_HOST="${1:-${BASE_HOST:-}}"
[ -n "$BASE_HOST" ] || { echo "FEHLER: Host fehlt. Aufruf: $0 <host> [ms1-version] [ms2-version]" >&2; exit 2; }
MS1_PORT="${MS1_PORT:-3001}"
MS2_PORT="${MS2_PORT:-3002}"
MS1_VERSION="${2:-${MS1_VERSION:-}}"
MS2_VERSION="${3:-${MS2_VERSION:-}}"
RETRIES="${RETRIES:-20}"
RETRY_DELAY="${RETRY_DELAY:-3}"

MS1_URL="http://${BASE_HOST}:${MS1_PORT}"
MS2_URL="http://${BASE_HOST}:${MS2_PORT}"

command -v curl >/dev/null || { echo "FEHLER: curl ist nicht installiert" >&2; exit 2; }
command -v jq >/dev/null || { echo "FEHLER: jq ist nicht installiert" >&2; exit 2; }

# Zufällige, gültige UUID, die es in ms1 nicht gibt
UNKNOWN_ID="$( (uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid) | tr '[:upper:]' '[:lower:]')"

BODY="$(mktemp)"
trap 'rm -f "$BODY"' EXIT

ok()   { echo "  OK    $*"; }
fail() {
  echo "  FEHLER $*" >&2
  echo >&2
  echo "Smoke-Test FEHLGESCHLAGEN" >&2
  exit 1
}

# request METHOD URL [JSON-BODY] -> setzt STATUS, Antwort liegt in $BODY
request() {
  local method="$1" url="$2" data="${3:-}"
  local args=(-sS -o "$BODY" -w '%{http_code}' --max-time 10 -X "$method")
  [ -n "$data" ] && args+=(-H 'Content-Type: application/json' --data "$data")
  STATUS="$(curl "${args[@]}" "$url" 2>/dev/null || true)"
  [ -n "$STATUS" ] || STATUS="000"
}

# wartet, bis GET /health 200 liefert (Container starten nach dem Deploy noch)
wait_for_health() {
  local name="$1" url="$2" i
  for ((i = 1; i <= RETRIES; i++)); do
    request GET "$url/health"
    [ "$STATUS" = "200" ] && return 0
    echo "  ...   $name /health noch nicht bereit (HTTP $STATUS), Versuch $i/$RETRIES"
    sleep "$RETRY_DELAY"
  done
  return 1
}

check_health() {
  local name="$1" url="$2" expected_version="$3"
  echo "[$name] GET $url/health"
  if ! wait_for_health "$name" "$url"; then
    fail "$name /health nicht erreichbar (letzter Status HTTP $STATUS)"
  fi
  local status service version
  status="$(jq -r '.status // empty' "$BODY" 2>/dev/null || true)"
  service="$(jq -r '.service // empty' "$BODY" 2>/dev/null || true)"
  version="$(jq -r '.version // empty' "$BODY" 2>/dev/null || true)"
  if [ "$status" != "ok" ]; then fail "$name status ist '$status' statt 'ok'"; fi
  ok "status=ok"
  if [ "$service" != "$name" ]; then fail "$name meldet service='$service'"; fi
  ok "service=$service"
  if [ -n "$expected_version" ]; then
    if [ "$version" != "$expected_version" ]; then
      fail "$name läuft mit version='$version', erwartet '$expected_version'"
    fi
    ok "version=$version"
  else
    ok "version=${version:-unbekannt} (nicht geprüft)"
  fi
}

echo "Smoke-Test gegen ${BASE_HOST} ($(date -u +%Y-%m-%dT%H:%M:%SZ))"

check_health ms1 "$MS1_URL" "$MS1_VERSION"
check_health ms2 "$MS2_URL" "$MS2_VERSION"

# ms1 liest aus seiner Datenbank
echo "[ms1] GET $MS1_URL/ortschaften"
request GET "$MS1_URL/ortschaften"
if [ "$STATUS" = "200" ] && jq -e 'type == "array"' "$BODY" >/dev/null 2>&1; then
  ok "HTTP 200, JSON-Array mit $(jq length "$BODY") Ortschaften (DB-Verbindung ms1 ok)"
else
  fail "GET /ortschaften lieferte HTTP $STATUS: $(head -c 200 "$BODY")"
fi

# ms2 -> ms1: unbekannte Ortschaft muss von ms1 mit 404 beantwortet und von ms2 als 400 gemeldet werden.
# "konnte ... nicht geprüft werden" (ms1 nicht erreichbar) ist ebenfalls 400, zählt aber als Fehler.
echo "[ms2] POST $MS2_URL/immobilien (unbekannte Ortschaft $UNKNOWN_ID, wird nicht gespeichert)"
request POST "$MS2_URL/immobilien" \
  "{\"typ\":\"Smoke-Test\",\"zimmer\":1,\"flaeche\":1,\"ortschaftId\":\"$UNKNOWN_ID\",\"preis\":1,\"verkaufsdatum\":null}"
field="$(jq -r '.field // empty' "$BODY" 2>/dev/null || true)"
error="$(jq -r '.error // empty' "$BODY" 2>/dev/null || true)"
if [ "$STATUS" = "400" ] && [ "$field" = "ortschaftId" ] && [[ "$error" == *"existiert nicht in MS1"* ]]; then
  ok "HTTP 400 \"$error\" (ms2 -> ms1 Validierung ok)"
else
  fail "Validierungspfad ms2 -> ms1 defekt: HTTP $STATUS, field='$field', error='$error'"
fi

echo
echo "Smoke-Test BESTANDEN"

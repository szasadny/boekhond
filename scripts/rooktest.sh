#!/usr/bin/env bash
# Rooktest: rooktest.sh <base-url> test een draaiende instance, rooktest.sh --docker <image> start er zelf een.
set -euo pipefail

# Elke GET-route zonder path-parameter uit ROUTES in app/routes.doge; tests/guards/test_pariteit.doge bewaakt dit.
GET_ROUTES=(
    /health
    /
    /rekeningen
    /journaal
    /journaal/inkoop
    /journaal/bank
    /journaal/memoriaal
    /journaal/storno
    /journaal/export.csv
    /aangifte
    /aangifte/doen
    /aangifte/dien-in
    /aangifte/export.csv
    /aangifte/print
    /aangiften
    /rapporten/balans
    /rapporten/balans.csv
    /rapporten/winst-verlies
    /rapporten/winst-verlies.csv
    /rapporten/jaaroverzicht
    /rapporten/jaaroverzicht.csv
    /mollie
    /terugkerend
    /upload
    /inbox
    /overdracht
    /overdracht/export.json
)

# Formulieren die een query-parameter (?id= of ?j=&kw=) verwachten en zonder die parameter zo antwoorden.
declare -A AFWIJKENDE_STATUS=(
    [/journaal/storno]=404
    [/aangifte/dien-in]=400
)

ONBEKENDE_IDS=(
    /journaal/rook-onbekend
    /bijlagen/rook-onbekend
    /rekeningen/rook-onbekend/deactiveer
    /terugkerend/rook-onbekend/deactiveer
)

SECURITY_KOPPEN=(
    Content-Security-Policy
    X-Content-Type-Options
    X-Frame-Options
    Referrer-Policy
    Permissions-Policy
    Cross-Origin-Opener-Policy
    Cross-Origin-Resource-Policy
    Cache-Control
)

# Elke response draagt de security-headers: een pagina, een asset en een download.
KOPPEN_ROUTES=(
    /
    /static/style.css
    /journaal/export.csv
)

CONTAINER_POORT=8085
HOST_KOP="Host: 127.0.0.1"

gebruik() {
    echo "gebruik: $0 <base-url> | $0 --docker <image>" >&2
    exit 2
}

container=""
opruimen() {
    if [[ -n "$container" ]]; then
        docker rm -f "$container" >/dev/null 2>&1 || true
    fi
}

status() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "$HOST_KOP" "$@" || true
}

wacht_op_health() {
    for _ in $(seq 1 60); do
        if [[ "$(status "$base/health")" == "200" ]]; then
            return 0
        fi
        sleep 0.5
    done
    return 1
}

if [[ $# -eq 2 && "$1" == "--docker" ]]; then
    trap opruimen EXIT
    container="$(docker run -d --rm -p "127.0.0.1::$CONTAINER_POORT" -e BIND_HOST=0.0.0.0 -e INTERN_TOKEN=rook "$2")"
    base="http://$(docker port "$container" "$CONTAINER_POORT/tcp" | head -n 1)"
elif [[ $# -eq 1 && "$1" != -* ]]; then
    base="${1%/}"
else
    gebruik
fi

if ! wacht_op_health; then
    echo "rooktest mislukt: $base/health gaf binnen 30 s geen 200" >&2
    if [[ -n "$container" ]]; then
        docker logs "$container" >&2 || true
    fi
    exit 1
fi

fouten=()
checks=0

verwacht() {
    local omschrijving="$1" gewenst="$2" gekregen="$3"
    checks=$((checks + 1))
    if [[ "$gekregen" != "$gewenst" ]]; then
        fouten+=("$omschrijving: verwacht $gewenst, kreeg $gekregen")
    fi
}

for route in "${GET_ROUTES[@]}"; do
    verwacht "GET $route" "${AFWIJKENDE_STATUS[$route]:-200}" "$(status "$base$route")"
done

verwacht "HEAD /" 200 "$(status -I "$base/")"

for route in "${ONBEKENDE_IDS[@]}"; do
    verwacht "GET $route" 404 "$(status "$base$route")"
done

verwacht "POST /internal/run-recurring zonder token" 403 "$(status -X POST "$base/internal/run-recurring")"

for route in "${KOPPEN_ROUTES[@]}"; do
    koppen="$(curl -s -D - -o /dev/null --max-time 10 -H "$HOST_KOP" "$base$route" || true)"
    for kop in "${SECURITY_KOPPEN[@]}"; do
        checks=$((checks + 1))
        if ! grep -qi "^$kop: ." <<<"$koppen"; then
            fouten+=("GET $route: header $kop ontbreekt")
        fi
    done
done

checks=$((checks + 1))
if ! grep -qi "^Content-Security-Policy: .*trusted-types 'none'" <<<"$koppen"; then
    fouten+=("CSP mist trusted-types 'none'")
fi

etag="$(curl -s -D - -o /dev/null --max-time 10 -H "$HOST_KOP" "$base/static/style.css" | tr -d '\r' | sed -n 's/^[Ee][Tt]ag: //p' || true)"
verwacht "GET /static/style.css met If-None-Match" 304 "$(status -H "If-None-Match: $etag" "$base/static/style.css")"

if [[ ${#fouten[@]} -gt 0 ]]; then
    echo "rooktest mislukt tegen $base (${#fouten[@]} van $checks checks):" >&2
    printf '  - %s\n' "${fouten[@]}" >&2
    exit 1
fi
echo "rooktest geslaagd tegen $base ($checks checks)"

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
ROOK_TOKEN=rook
# Wat een browser bij een same-origin formulier-POST meestuurt; web/herkomst.doge weigert anders.
POST_KOPPEN=(-H "Origin: http://127.0.0.1" -H "Sec-Fetch-Site: same-origin")
CSV_ROUTES=(
    /journaal/export.csv
    /aangifte/export.csv
    /rapporten/balans.csv
    /rapporten/winst-verlies.csv
    /rapporten/jaaroverzicht.csv
)
ROOK_REKENING=4990
ROOK_MEMO="Rooktest memoriaal"
ROOK_BON=rooktest-bon.pdf

gebruik() {
    echo "gebruik: $0 <base-url> | $0 --docker <image>" >&2
    exit 2
}

containers=()
werk="$(mktemp -d)"
opruimen() {
    if [[ ${#containers[@]} -gt 0 ]]; then
        docker rm -f "${containers[@]}" >/dev/null 2>&1 || true
    fi
    rm -rf "$werk"
}
trap opruimen EXIT

status() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "$HOST_KOP" "$@" || true
}

wacht_op_health() {
    for _ in $(seq 1 60); do
        if [[ "$(status "$1/health")" == "200" ]]; then
            return 0
        fi
        sleep 0.5
    done
    return 1
}

# start_instance <image>: zet $instance_container en $instance_base.
start_instance() {
    instance_container="$(docker run -d --rm -p "127.0.0.1::$CONTAINER_POORT" -e BIND_HOST=0.0.0.0 -e INTERN_TOKEN="$ROOK_TOKEN" "$1")"
    containers+=("$instance_container")
    instance_base="http://$(docker port "$instance_container" "$CONTAINER_POORT/tcp" | head -n 1)"
    if ! wacht_op_health "$instance_base"; then
        echo "rooktest mislukt: $instance_base/health gaf binnen 30 s geen 200" >&2
        docker logs "$instance_container" >&2 || true
        return 1
    fi
}

image=""
container=""
if [[ $# -eq 2 && "$1" == "--docker" ]]; then
    image="$2"
    start_instance "$image" || exit 1
    container="$instance_container"
    base="$instance_base"
elif [[ $# -eq 1 && "$1" != -* ]]; then
    base="${1%/}"
    if ! wacht_op_health "$base"; then
        echo "rooktest mislukt: $base/health gaf binnen 30 s geen 200" >&2
        exit 1
    fi
else
    gebruik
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
verwacht "POST /rekeningen/rook-onbekend/deactiveer" 404 "$(status -X POST "${POST_KOPPEN[@]}" "$base/rekeningen/rook-onbekend/deactiveer")"
verwacht "POST /terugkerend/rook-onbekend/deactiveer" 404 "$(status -X POST "${POST_KOPPEN[@]}" "$base/terugkerend/rook-onbekend/deactiveer")"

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

# E2E-flows. Ze muteren de administratie (een ingediend tijdvak is onomkeerbaar), dus alleen
# met --docker; tegen een base-URL draaien alleen de lezende flows.

# vraag <basis> <pad> [curl-args]: zet $antwoord; headers in $werk/kop, body in $werk/body.
vraag() {
    local basis="$1" pad="$2"
    shift 2
    antwoord="$(curl -s -D "$werk/kop" -o "$werk/body" -w '%{http_code}' --max-time 30 -H "$HOST_KOP" "$@" "$basis$pad" || true)"
}

post() {
    local basis="$1" pad="$2"
    shift 2
    vraag "$basis" "$pad" -X POST "${POST_KOPPEN[@]}" "$@"
}

kop() {
    tr -d '\r' <"$werk/kop" | grep -i "^$1:" | head -n 1 | cut -d ' ' -f 2- || true
}

body() {
    cat "$werk/body"
}

stap() {
    checks=$((checks + 1))
    if [[ "$3" != "$2" ]]; then
        flow_reden="$1: verwacht $2, kreeg $3"
        return 1
    fi
}

stap_bevat() {
    checks=$((checks + 1))
    if ! grep -qF -- "$2" <<<"$3"; then
        flow_reden="$1"
        return 1
    fi
}

# Slaagt als een <tag> in de body alle attributen heeft, in willekeurige volgorde.
stap_tag() {
    local reden="$1" tag="$2" tags attr
    shift 2
    checks=$((checks + 1))
    tags="$(body | grep -o "<$tag [^>]*>" || true)"
    for attr in "$@"; do
        tags="$(grep -F -- " $attr" <<<"$tags" || true)"
    done
    if [[ -z "$tags" ]]; then
        flow_reden="$reden"
        return 1
    fi
}

stap_mist() {
    checks=$((checks + 1))
    if grep -qF -- "$2" <<<"$3"; then
        flow_reden="$1"
        return 1
    fi
}

draai_flow() {
    local naam="$1"
    shift
    flow_reden=""
    if "$@"; then
        echo "ok $naam"
    else
        echo "FOUT $naam: $flow_reden"
        fouten+=("$naam: $flow_reden")
    fi
}

sla_over() {
    echo "overgeslagen $1: $2"
}

vandaag="$(TZ=Europe/Amsterdam date +%F)"
jaar=$((10#${vandaag:0:4}))
kwartaal=$(((10#${vandaag:5:2} - 1) / 3 + 1))
if ((kwartaal == 1)); then
    vorig_jaar=$((jaar - 1))
    vorig_kw=4
else
    vorig_jaar=$jaar
    vorig_kw=$((kwartaal - 1))
fi
vorig_datum="$(printf '%04d-%02d-15' "$vorig_jaar" $(((vorig_kw - 1) * 3 + 1)))"
post_id=""

memoriaal() {
    local basis="$1" omschrijving="$2"
    post "$basis" /journaal/memoriaal -d "datum=$vorig_datum" --data-urlencode "omschrijving=$omschrijving" -d relatie= -d correctie_van= \
        -d regel_rekening=4300 -d regel_debet=100,00 -d regel_credit= -d regel_btw= -d regel_btw_bedrag= \
        -d regel_rekening=1100 -d regel_debet= -d regel_credit=100,00 -d regel_btw= -d regel_btw_bedrag=
}

flow_memoriaal() {
    memoriaal "$base" "$ROOK_MEMO"
    stap "POST /journaal/memoriaal" 303 "$antwoord" || return 1
    local tijdvak="/journaal?j=$vorig_jaar&kw=$vorig_kw"
    stap "Location na memoriaal" "$tijdvak" "$(kop Location)" || return 1
    vraag "$base" "$tijdvak"
    stap "GET $tijdvak" 200 "$antwoord" || return 1
    post_id="$(body | grep -o "<a [^>]*href=\"/journaal/j-[0-9]*\"[^>]*>$ROOK_MEMO<" | grep -o 'href="/journaal/j-[0-9]*"' | grep -o 'j-[0-9]*' | head -n 1 || true)"
    checks=$((checks + 1))
    if [[ -z "$post_id" ]]; then
        flow_reden="memoriaalpost staat niet in $tijdvak"
        return 1
    fi
}

rekeningenlijst() {
    vraag "$base" /rekeningen
    stap "GET /rekeningen" 200 "$antwoord" || return 1
}

flow_rekeningen() {
    local deact="/rekeningen/$ROOK_REKENING/deactiveer" act="/rekeningen/$ROOK_REKENING/activeer"
    post "$base" /rekeningen -d "nummer=$ROOK_REKENING" --data-urlencode "naam=Rooktest rekening" -d type=kosten -d btw_code=
    stap "POST /rekeningen" 303 "$antwoord" || return 1
    rekeningenlijst || return 1
    stap_tag "nieuwe rekening niet actief in /rekeningen" form "action=\"$deact\"" || return 1
    stap_tag "rekening zonder bevestigdialoog in /rekeningen" button "commandfor=\"deactiveer-$ROOK_REKENING\"" 'command="show-modal"' || return 1
    post "$base" "$deact"
    stap "POST $deact zonder bevestig" 200 "$antwoord" || return 1
    stap_tag "bevestigpagina mist bevestig=ja" input 'name="bevestig"' 'value="ja"' || return 1
    post "$base" "$deact" -d bevestig=ja
    stap "POST $deact met bevestig=ja" 303 "$antwoord" || return 1
    rekeningenlijst || return 1
    stap_tag "rekening niet inactief in /rekeningen" form "action=\"$act\"" || return 1
    post "$base" "$act"
    stap "POST $act" 303 "$antwoord" || return 1
    rekeningenlijst || return 1
    stap_tag "rekening niet weer actief in /rekeningen" form "action=\"$deact\"" || return 1
}

flow_bijlagen() {
    printf '%%PDF-1.4\n%%%%EOF\n' >"$werk/bon.pdf"
    post "$base" /upload -F "bestand=@$werk/bon.pdf;type=application/pdf;filename=$ROOK_BON"
    stap "POST /upload pdf" 303 "$antwoord" || return 1
    vraag "$base" /inbox
    stap "GET /inbox" 200 "$antwoord" || return 1
    stap_bevat "$ROOK_BON staat niet in /inbox" "$ROOK_BON" "$(body)" || return 1
    local bijlage_id
    bijlage_id="$(body | grep -o '<input[^>]*name="bijlage_id"[^>]*>' | grep -o 'value="b-[0-9]*"' | grep -o 'b-[0-9]*' | head -n 1 || true)"
    post "$base" /upload -F "bestand=@$werk/bon.pdf;type=text/plain;filename=rooktest-bon.txt"
    stap "POST /upload .txt" 400 "$antwoord" || return 1
    if [[ -z "$post_id" ]]; then
        flow_reden="geen memoriaalpost om aan te koppelen"
        return 1
    fi
    post "$base" /koppel -d "bijlage_id=$bijlage_id" -d "post_id=$post_id"
    stap "POST /koppel" 303 "$antwoord" || return 1
    vraag "$base" /inbox
    stap_mist "bijlage $bijlage_id staat na koppelen nog in de inbox" "value=\"$bijlage_id\"" "$(body)" || return 1
    vraag "$base" "/journaal/$post_id"
    stap_bevat "bijlage niet zichtbaar op /journaal/$post_id" "$ROOK_BON" "$(body)" || return 1
}

flow_aangifte() {
    local tv="j=$vorig_jaar&kw=$vorig_kw"
    vraag "$base" "/aangifte/dien-in?$tv"
    stap "GET /aangifte/dien-in?$tv" 200 "$antwoord" || return 1
    post "$base" /aangifte/dien-in -d "j=$vorig_jaar" -d "kw=$vorig_kw" -d bevestig=ja
    stap "POST /aangifte/dien-in" 303 "$antwoord" || return 1
    vraag "$base" /aangiften
    stap_bevat "Q$vorig_kw-$vorig_jaar niet in /aangiften" "Q$vorig_kw-$vorig_jaar" "$(body)" || return 1
    memoriaal "$base" "Rooktest vergrendeld"
    stap "POST /journaal/memoriaal in ingediend tijdvak" 409 "$antwoord" || return 1
    stap_bevat "geen vergrendeld-melding" "tijdvak Q$vorig_kw-$vorig_jaar is ingediend en vergrendeld" "$(body)" || return 1
    if [[ -z "$post_id" ]]; then
        flow_reden="geen memoriaalpost om te storneren"
        return 1
    fi
    vraag "$base" "/journaal/storno?id=$post_id"
    stap "GET /journaal/storno?id=$post_id" 200 "$antwoord" || return 1
    local storno_datum
    storno_datum="$(body | grep -o '<input [^>]*name="datum"[^>]*>' | grep -o 'value="[0-9-]*"' | grep -o '[0-9]\{4\}-[0-9-]*' || true)"
    post "$base" /journaal/storno -d "id=$post_id" -d "datum=$storno_datum"
    stap "POST /journaal/storno" 303 "$antwoord" || return 1
    stap "Location na storno" "/journaal?j=$jaar&kw=$kwartaal" "$(kop Location)" || return 1
    vraag "$base" "/journaal?j=$jaar&kw=$kwartaal"
    stap_bevat "storno niet in het open kwartaal" "Storno van $post_id" "$(body)" || return 1
}

flow_export() {
    vraag "$base" /overdracht/export.json
    stap "GET /overdracht/export.json" 200 "$antwoord" || return 1
    cp "$werk/body" "$werk/export.json"
    stap "Content-Type export" application/json "$(kop Content-Type)" || return 1
    stap_bevat "export mist Content-Disposition attachment" attachment "$(kop Content-Disposition)" || return 1
    stap "Cache-Control export" no-store "$(kop Cache-Control)" || return 1
}

flow_import() {
    if [[ ! -s "$werk/export.json" ]]; then
        flow_reden="geen export om te importeren"
        return 1
    fi
    if ! start_instance "$image" 2>/dev/null; then
        flow_reden="tweede instance werd niet healthy"
        return 1
    fi
    local tweede="$instance_base"
    post "$tweede" /overdracht/import -F "export=@$werk/export.json;type=application/json;filename=export.json"
    stap "POST /overdracht/import op verse instance" 200 "$antwoord" || return 1
    vraag "$tweede" "/journaal?j=$vorig_jaar&kw=$vorig_kw"
    stap_bevat "geimporteerde memoriaalpost ontbreekt" "$ROOK_MEMO" "$(body)" || return 1
    post "$tweede" /overdracht/import -F "export=@$werk/export.json;type=application/json;filename=export.json"
    stap "POST /overdracht/import nogmaals" 409 "$antwoord" || return 1
}

# Alleen binnen de container is de peer loopback; het slim-image heeft geen curl, dus bash /dev/tcp.
intern_status() {
    docker exec "$container" timeout 60 bash -c '
        exec 3<>"/dev/tcp/127.0.0.1/$1" || exit 1
        printf "POST /internal/run-recurring HTTP/1.1\r\nHost: 127.0.0.1\r\nX-Intern-Token: %s\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" "$2" >&3
        read -r _ code _ <&3
        printf "%s" "$code"
    ' _ "$CONTAINER_POORT" "$1" 2>/dev/null || true
}

flow_intern() {
    stap "loopback POST /internal/run-recurring met fout token" 403 "$(intern_status fout)" || return 1
    stap "loopback POST /internal/run-recurring met token" 200 "$(intern_status "$ROOK_TOKEN")" || return 1
}

flow_downloads() {
    local route
    for route in "${CSV_ROUTES[@]}"; do
        vraag "$base" "$route"
        stap "GET $route" 200 "$antwoord" || return 1
        stap_bevat "$route: Content-Type is geen text/csv" text/csv "$(kop Content-Type)" || return 1
        stap_bevat "$route: Content-Disposition ontbreekt" attachment "$(kop Content-Disposition)" || return 1
    done
}

if [[ -n "$container" ]]; then
    draai_flow rekeningen flow_rekeningen
    draai_flow memoriaal flow_memoriaal
    draai_flow bijlagen flow_bijlagen
    draai_flow aangifte flow_aangifte
else
    for flow in rekeningen memoriaal bijlagen aangifte; do
        sla_over "$flow" "muteert de administratie, alleen met --docker"
    done
fi
draai_flow export flow_export
if [[ -n "$container" ]]; then
    draai_flow import flow_import
    draai_flow intern flow_intern
else
    sla_over import "vraagt een tweede verse instance, alleen met --docker"
    sla_over intern "loopback met token kan alleen binnen de container, alleen met --docker"
fi
draai_flow downloads flow_downloads

if [[ ${#fouten[@]} -gt 0 ]]; then
    echo "rooktest mislukt tegen $base (${#fouten[@]} van $checks checks):" >&2
    printf '  - %s\n' "${fouten[@]}" >&2
    exit 1
fi
echo "rooktest geslaagd tegen $base ($checks checks)"

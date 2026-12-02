#!/usr/bin/env bash
# Lokale CI: dezelfde stages als de pipeline. Zie --help.
# Stages worden indirect aangeroepen via "stage_$s".
# shellcheck disable=SC2329
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DOGE="$ROOT/scripts/doge"
SEMGREP_IMAGE="semgrep/semgrep:1.186.0@sha256:6e1b04340e60e910fbb4ddbf3c857ab0918f064417ad5ac530014ccb3cf8c8f1"
GITLEAKS_IMAGE="zricethezav/gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f"

ALLE_STAGES=(fmt check guards tests js audit jscpd semgrep gitleaks docker)
DOGE_STAGES=(fmt check guards tests)

usage() {
    cat <<'EOF'
Gebruik: scripts/test.sh [opties]

Zonder opties draaien alle stages, in deze volgorde:
  fmt check guards tests js audit jscpd semgrep gitleaks docker

Opties:
  --guards      alleen guards
  --doge        fmt, check, guards, tests
  --stage X     alleen stage X (herhaalbaar)
  --skip X      stage X overslaan (herhaalbaar)
  -h, --help    deze hulp
EOF
}

section() {
    printf '\n==> %s\n' "$*"
}

require() {
    local tool="$1" hint="$2"
    if ! command -v "$tool" >/dev/null 2>&1; then
        printf 'fout: %s ontbreekt. %s\n' "$tool" "$hint" >&2
        return 1
    fi
}

fout() {
    printf 'fout: %s\n' "$*" >&2
    return 1
}

is_stage() {
    local s
    for s in "${ALLE_STAGES[@]}"; do
        [[ "$s" == "$1" ]] && return 0
    done
    return 1
}

# Bestaande, niet-genegeerde bestanden (getrackt plus nieuw), NUL-gescheiden; .env-varianten nooit.
repo_bestanden() {
    local f
    while IFS= read -r -d '' f; do
        [[ "$f" =~ (^|/)\.env(\.|$) ]] && continue
        [[ -f "$f" && ! -L "$f" ]] || continue
        printf '%s\0' "$f"
    done < <(git ls-files -z -co --exclude-standard -- "$@")
}

doge_bestanden() {
    mapfile -d '' DOGE_BESTANDEN < <(repo_bestanden '*.doge' ':(exclude).agents/')
    ((${#DOGE_BESTANDEN[@]} > 0)) || fout "geen .doge-bestanden gevonden"
}

doge_test() {
    local log="$WERKMAP/doge-test.log"
    if ! "$DOGE" test "$1" >"$log" 2>&1; then
        cat "$log"
        return 1
    fi
    grep -E '[0-9]+ passed' "$log" || tail -n 1 "$log"
}

stage_fmt() {
    local f fouten=()
    doge_bestanden
    for f in "${DOGE_BESTANDEN[@]}"; do
        "$DOGE" fmt --check "$f" || fouten+=("$f")
    done
    if ((${#fouten[@]} > 0)); then
        printf 'niet doge-fmt-clean (%d):\n' "${#fouten[@]}" >&2
        printf '  %s\n' "${fouten[@]}" >&2
        return 1
    fi
    printf '%d bestanden fmt-clean\n' "${#DOGE_BESTANDEN[@]}"
}

stage_check() {
    local f fouten=()
    doge_bestanden
    # doge check schrijft bij succes de AST naar stdout; fouten gaan naar stderr.
    for f in "${DOGE_BESTANDEN[@]}"; do
        "$DOGE" check "$f" >/dev/null || fouten+=("$f")
    done
    if ((${#fouten[@]} > 0)); then
        printf 'doge check faalt (%d):\n' "${#fouten[@]}" >&2
        printf '  %s\n' "${fouten[@]}" >&2
        return 1
    fi
    printf '%d bestanden check-clean\n' "${#DOGE_BESTANDEN[@]}"
}

stage_guards() {
    doge_test tests/guards
}

# `doge test <map>` is recursief en neemt één pad; de guards draaien al in hun eigen stage.
stage_tests() {
    local f n totaal=0 fouten=()
    local log="$WERKMAP/doge-test.log"
    for f in tests/test_*.doge; do
        if ! "$DOGE" test "$f" >"$log" 2>&1; then
            cat "$log"
            fouten+=("$f")
            continue
        fi
        n="$(grep -oE '[0-9]+ passed' "$log" | grep -oE '[0-9]+' || echo 0)"
        totaal=$((totaal + n))
    done
    if ((${#fouten[@]} > 0)); then
        printf 'gefaald (%d):\n' "${#fouten[@]}" >&2
        printf '  %s\n' "${fouten[@]}" >&2
        return 1
    fi
    printf '%d passed (zonder guards)\n' "$totaal"
}

stage_js() {
    require npm "Installeer Node.js $(cat .nvmrc) met npm (zie .nvmrc)."
    npm ci --no-audit --no-fund
    npm run build
}

stage_audit() {
    require npm "Installeer Node.js $(cat .nvmrc) met npm (zie .nvmrc)."
    npm audit --omit=dev --audit-level=moderate
}

stage_jscpd() {
    require npx "Installeer Node.js $(cat .nvmrc) met npm (zie .nvmrc)."
    local cfg
    for cfg in .jscpd/doge.json .jscpd/tests.json; do
        [[ -f "$cfg" ]] || fout "$cfg ontbreekt; voeg de jscpd-configuratie toe"
    done
    [[ -x node_modules/.bin/jscpd ]] || fout "jscpd niet geinstalleerd; voeg jscpd toe als devDependency en draai npm ci"
    npx --no-install jscpd --config .jscpd/doge.json
    npx --no-install jscpd --config .jscpd/tests.json
}

stage_semgrep() {
    require docker "Installeer Docker; semgrep draait als gepind image."
    local bron="$WERKMAP/semgrep-bron"
    mkdir "$bron"
    # Alleen een kopie van de repo-bestanden; de werkmap zelf kan .env bevatten.
    repo_bestanden | tar --null -T - -cf - | tar -xf - -C "$bron"
    docker run --rm -v "$bron:/src:ro" -w /src "$SEMGREP_IMAGE" \
        semgrep scan --config p/ci --metrics=off --error --disable-version-check
}

stage_gitleaks() {
    require docker "Installeer Docker; gitleaks draait als gepind image."
    require git "Installeer git."
    local kloon="$WERKMAP/gitleaks-repo.git" mount=() config=()
    # Een mirror-kloon werkt ook in een git worktree, waar .git een bestand is dat buiten de map wijst.
    git clone --quiet --mirror "$ROOT" "$kloon"
    if [[ -f .gitleaks.toml ]]; then
        mount=(-v "$ROOT/.gitleaks.toml:/gitleaks.toml:ro")
        config=(--config /gitleaks.toml)
    fi
    docker run --rm -v "$kloon:/repo:ro" "${mount[@]}" \
        -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' \
        "$GITLEAKS_IMAGE" git /repo --redact --verbose --no-banner --exit-code 1 "${config[@]}"
}

stage_docker() {
    require docker "Installeer Docker."
    [[ -x scripts/rooktest.sh ]] || fout "scripts/rooktest.sh ontbreekt; voeg de rooktest toe"
    docker build -t boekhond:test .
    scripts/rooktest.sh --docker boekhond:test
}

GEKOZEN=()
SKIP=()
while (($# > 0)); do
    case "$1" in
    --guards) GEKOZEN+=(guards) ;;
    --doge) GEKOZEN+=("${DOGE_STAGES[@]}") ;;
    --stage | --skip)
        (($# >= 2)) || {
            printf 'fout: %s verwacht een stagenaam\n' "$1" >&2
            exit 2
        }
        is_stage "$2" || {
            printf 'fout: onbekende stage: %s (kies uit: %s)\n' "$2" "${ALLE_STAGES[*]}" >&2
            exit 2
        }
        if [[ "$1" == --stage ]]; then GEKOZEN+=("$2"); else SKIP+=("$2"); fi
        shift
        ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        printf 'fout: onbekende optie: %s\n\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
done

bevat() {
    local naald="$1" x
    shift
    for x in "$@"; do
        [[ "$x" == "$naald" ]] && return 0
    done
    return 1
}

STAGES=()
for s in "${ALLE_STAGES[@]}"; do
    if ((${#GEKOZEN[@]} == 0)) || bevat "$s" "${GEKOZEN[@]}"; then
        STAGES+=("$s")
    fi
done

WERKMAP="$(mktemp -d)"
trap 'rm -rf "$WERKMAP"' EXIT

declare -A UITSLAG=()
GEFAALD=0
for s in "${STAGES[@]}"; do
    if ((${#SKIP[@]} > 0)) && bevat "$s" "${SKIP[@]}"; then
        UITSLAG[$s]="overgeslagen (--skip)"
        continue
    fi
    section "$s"
    # Subshell buiten if/||-context, zodat set -e binnen de stage blijft gelden.
    set +e
    (
        set -e
        "stage_$s"
    )
    rc=$?
    set -e
    if ((rc != 0)); then
        UITSLAG[$s]="fout"
        GEFAALD=1
    else
        UITSLAG[$s]="ok"
    fi
done

section "samenvatting"
for s in "${STAGES[@]}"; do
    printf '  %-9s %s\n' "$s" "${UITSLAG[$s]}"
done
exit "$GEFAALD"

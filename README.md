# Boekhond

**Self-hosted boekhouding voor een Nederlandse eenmanszaak.**

Boekhond is een dubbel-boekhoudapp voor één gebruiker op een LAN of VPN. Inkomsten komen automatisch binnen via Mollie, kosten boek je via sjablonen of terugkerende posten, en elke boeking draagt een btw-code die één-op-één op een aangifte-rubriek mapt. Inkoopbewijzen upload je erbij en blijven 7 jaar bewaard. Aan het eind van het kwartaal neem je de rubrieken over in Mijn Belastingdienst Zakelijk.

## Stack

| Layer | Technology |
| --- | --- |
| Backend | [Doge](https://github.com/DogeLanguage/doge), transpiles to Rust; `doge build` yields a single binary |
| Web server | In-house micro-framework on `howl` (raw TCP) |
| Frontend | Server-rendered HTML + [Dogescript](https://github.com/dogescript/dogescript) for progressive enhancement |
| Storage | [DSON](https://github.com/dogescript/DSON) files in `data/` |
| Deploy | Docker container in a VM/LXC, LAN/VPN only; `data/` as volume |

## Snelle start (Docker)

```sh
git clone <repo-url> boekhond && cd boekhond
cp .env.example .env              # vul in volgens docs/PRODUCTION.md
mkdir -p data && sudo chown 1000:1000 data
docker compose up -d --build
```

Update, backup, secrets en reverse proxy: [docs/PRODUCTION.md](docs/PRODUCTION.md).

## Ontwikkelen

```sh
scripts/test.sh                   # volledige pipeline, gelijk aan CI
scripts/test.sh --doge            # fmt + check + guards + tests
scripts/doge check <paths>        # stil bij succes
scripts/doge test tests/test_<module>.doge
npm ci && npm run build           # Dogescript static/djs/ → static/js/
```

`scripts/doge` draait de gepinde Doge uit `.doge-versie`.

## Documentatie

- [AGENTS.md](AGENTS.md): regels, routing en conventies voor agents en ontwikkelaars
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): waar welke code woont
- [docs/DATA-MODEL.md](docs/DATA-MODEL.md): entiteiten, btw-codes en rubrieken
- [docs/PRODUCTION.md](docs/PRODUCTION.md): installatie, update, backup en incidenten

# Boekhond — Agent instructions

Self-hosted boekhouding voor één Nederlandse **eenmanszaak** (single user, LAN/VPN-only), written entirely in **Doge** (https://github.com/DogeLanguage/doge); this is the language's first real application. Goal: de **btw-aangifte** (omzetbelasting) per kwartaal volledig voorbereiden zonder handwerk; indienen blijft handmatig via Mijn Belastingdienst Zakelijk.

For: the rules, routing, priorities and conventions every agent follows here. This file is the single source of truth and loads into every turn; keep it lean.
Not here: where code lives ([docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)), what entities and btw-codes mean ([docs/DATA-MODEL.md](docs/DATA-MODEL.md)), install/update/backup ([docs/PRODUCTION.md](docs/PRODUCTION.md)), how a feature works (code and tests); never changelogs or task notes.

## Start here — task routing

Match the task, do the action **before** reading code or writing anything:

| Task involves… | First… |
| --- | --- |
| Writing, editing, or debugging **any `.doge` file** | Load the **`writing-doge`** skill: Python instincts get Doge wrong; never write Doge from memory |
| A new UI element (form, table, dialog) | Use the **`modern-web-guidance`** skill (`search "<topic>"`): server-rendered HTML, no JS framework |
| Deciding where any new piece of code belongs | [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) §0 lookup table: every concern has exactly one home |
| A change crossing layers, a new module or a new shared helper | Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) (§0, §3 layers and module index, §7 modularity contract) and add the line that says where it lives |
| Entities, fields, btw-codes, rubriek-mapping or enums | Read [docs/DATA-MODEL.md](docs/DATA-MODEL.md) and update it in the same change |
| CI, `scripts/`, a failing guard, or a baseline | Read **Testing & Lint** below; the pipeline is `scripts/test.sh`, CI mirrors it in `.github/workflows/ci.yml` |
| Install, update, deploy, backup, secrets, an incident | Read [docs/PRODUCTION.md](docs/PRODUCTION.md) from Critical invariants |
| A doc, the Project map, a skill or an agent role is stale; adding/removing a folder or module | Load the **`maintaining-docs`** skill; `tests/guards/test_docs.doge` checks the docs against the code |

## Hard Rules

Never acceptable to break, including during debugging or hot fixes.

1. **Money is `Decimal`, never `Float`.** Amounts enter via `dec(str)`, are stored in DSON as strings (`dson.emit` of a Decimal is a deliberate `TypeError`; DSON numbers are octal), and never touch a Float. Mixing Decimal and Float is a Doge `TypeError`, a feature: fix the source, never `float()` around it.
2. **Every imported/generated boeking lands exactly once.** A Mollie-payment maps to at most one journaalpost (unique `mollie_payment_id`); a kostensjabloon to at most one post per month. Re-running the sync/scheduler never double-books, and every import is an audit event. Boekhond issues **no** verkoopfacturen: the SaaS-app already generates and retains the numbered btw-verkoopfacturen; income is booked from Mollie.
3. **Fiscale bewaarplicht (7 jaar): nothing in an ingediend tijdvak is ever mutated or deleted**: no journaalpost edit, no bijlage delete. Corrections are a new tegenboeking (storno) in the current open tijdvak, flagged for suppletie. Attachments are never deleted at all.
4. **Every write to `data/` goes through `app/store/`**: atomic tmp-file + rename, plus an append to `audit.dsonl`. Never a direct `fetch.write` from a handler or service.
5. **All btw logic lives in `app/services/btw.doge`**: tarieven, btw-code → rubriek mapping, afronding. No other file computes btw.
6. **Every piece of user input rendered into HTML goes through the escaping helpers in `web/html.doge`**; never raw string interpolation of stored data (XSS).
7. **Uploads are validated** (extension allow-list, size cap) and stored under a generated name; the original filename is metadata only, never a path.
8. **Secrets in `.env` only**: never in source, never with a fallback default. Non-secret defaults (poort, data-map, bind-host) live in one place, `app/core/config.doge`, the only module that calls `env.get`.
9. **Agents never touch `.env` or another instance-specific env file.** Never read, write, search, diff, parse, print, or otherwise inspect it. Inspect `.env.example` only to learn the schema; never target `.env` directly or through a glob such as `.env*`.
10. **Everything the wet touches gets a test with a known-good outcome**: rubriek sums, afronding, import-idempotentie, tijdvak boundaries. `scripts/test.sh --doge` must stay green.
11. **A Doge language gap becomes a ticket on DogeLanguage/doge plus a Boekhond tracking issue ("… (na doge#NN)").** The dependent work pauses until a release contains the fix; a userland stopgap only with the user's explicit approval. Everything that does not depend on the gap continues. No upstream issue numbers in code.

## Priorities

When two valid approaches conflict, resolve in this order; a lower item never outweighs a higher one:

1. **Security**: network boundary, herkomst-check, escaping, upload validation, secrets.
2. **Data safety**: bewaarplicht, append-only audit, atomic writes, exactly-once boekingen.
3. **Architecture**: one home per concern, layer rules, guards green without raising a baseline.
4. **Domain**: fiscal correctness and every other convention in this file.
5. **Effort**: last, by a wide margin. A solution that works but weakens a higher priority is a defect, not a trade-off; if the clean option costs more work, do the work.

## Domain in one screen

Dubbel boekhouden: elke transactie is een **Journaalpost** met debet-/creditregels op een rekeningschema (chart of accounts); som(debet) == som(credit) altijd. Omzet-/kostenregels dragen een `btw_code` die exact op één aangifte-rubriek mapt (1a/1b/1d/1e/2a/3a/3b/4a/4b, plus voorbelasting 5b; [docs/DATA-MODEL.md](docs/DATA-MODEL.md) §2). Posten ontstaan automatisch (Mollie-import = omzet 21% → 1a, idempotent per `mollie_payment_id`; terugkerende maandabonnementen van buiten de EU → 4a + 5b) of via een sjabloonflow (inkoop, bank/privé) of een vrije memoriaalpost. Inkoopbewijs komt via een open uploadveld of `data/import/` in de import-inbox; 7 jaar bewaard. Per kwartaal berekent de app alle rubrieken; de ondernemer neemt ze over in Mijn Belastingdienst Zakelijk en markeert het tijdvak ingediend → snapshot + slot (Hard Rule 3).

## Architecture

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) is the reference: the §0 lookup answers "where does X go?", the layer table lists what each layer must and must NOT do, and the modularity contract binds them. `tests/guards/` enforces it. Layers: `main.doge` boots and wires; `app/routes.doge` holds the route table; handlers do HTTP (parse → service → render); `app/views/` builds the page HTML; services own behaviour and `bonk` domain errors; `app/store/` owns persistence; `lib/` and `web/` are domain-free and never import `app/`.

## Stack

- **Language:** Doge, pinned in `.doge-versie` (version + sha256 of the release's `SHA256SUMS`); `scripts/doge` fetches the binary for this platform, verifies it and caches it in `.gereedschap/`. Node for the JS build is pinned in `.nvmrc`.
- **Web:** own micro-framework on `howl` raw TCP in `web/` (HTTP/1.1 parse, router, forms, multipart, html escaping, static). No JS framework.
- **Frontend:** server-rendered HTML + **Dogescript** (compiles to JS; source `static/djs/`, build → `static/js/`). **Never file issues on dogescript**; gaps → plain JS.
- **Persistence:** DSON files in `data/` via `app/store/` (atomic writes + append-only `audit.dsonl`). No database; volume is tiny.
- **Geen app-auth:** single user, geen login/wachtwoord. De enige toegangsgrens is het netwerk (LAN/VPN-only, achter een reverse proxy); bewuste keuze, geen zwakke auth. `.env` houdt alleen niet-user-secrets (`INTERN_TOKEN`, `MOLLIE_API_KEY`, `WISE_API_TOKEN`).
- **Scheduler:** one `pack.zoom` pup (daily ~06:00) POSTs loopback `/internal/run-recurring`, which runs Mollie-sync + terugkerende kosten + import-scan (each idempotent). Pups share no state; loopback HTTP is the only channel.
- **Deploy:** `doge build` → single binary in a Docker container inside a VM/LXC (`data/` as volume), LAN/VPN only. Host- and proxy-settings: [docs/PRODUCTION.md](docs/PRODUCTION.md).

## Project map

Read only the folder relevant to the task; grep before scanning.

```text
doge.toml               # manifest, entry = main.doge ([dependencies] header required even when empty)
.doge-versie, .nvmrc    # pinned Doge (version + SHA256SUMS hash) and Node versions
package.json            # npm-toolchain voor de Dogescript-build (build-js.mjs → static/js/; dogescript library-API)
main.doge               # boot: config, store load, scheduler pup, request loop (bowl from the connection pups → web/afhandeling)
app/routes.doge         # route table ROUTES [methode, paden.X, handler], BODY_CAPS, maak_router
app/core/               # config (only env.get, non-secret defaults), paden (route paths + builders), meldingen (user-facing texts), auditacties
web/                    # generic HTTP micro-framework (HTTP/1.1 parse, request afhandeling, router, forms, multipart, html escaping, herkomst, static; never imports app/)
app/handlers/           # one <resource>_h.doge per resource + invoer_h.doge (request input, req["ctx"]) + antwoord_h.doge (Fout → status) + activering_h.doge ((de)activeer flow); _h avoids the service-import name clash
app/views/              # one <resource>_v.doge per page (HTML via web/html.doge builders from a read model) + layout_v (chrome, error page) + onderdelen_v (shared parts)
app/services/           # business logic: btw, journaal, boekingen, rekeningen, activering, bijlagen, koppeling, mollie, mollie_api, wisselkoers, extern_api, tijdvak, aangifte, rapporten, dashboard, terugkerend, overdracht, dagtaak
app/store/              # store.doge (atomic DSON + audit, injected clock), collectie.doge (collection names + empty defaults)
lib/                    # domain-free helpers: datum, geld, csv, teksten, lijsten, fouten (error classes)
static/djs/ , static/js/, static/   # Dogescript source, compiled output (gitignored), css/favicon
tests/                  # doge test, mirrors app/: test_<module>.doge; shared fixtures.doge, fakes.doge, voorbeeld_*.doge
tests/guards/           # guards (lagen, omvang, commentaar, eigenaarschap, collecties, vangnet, meldingen, routetabel, pariteit, tests, dode_code, docs); broncode.doge parses; baselines in baseline/<guard>/
scripts/                # test.sh (local CI parity), doge (pinned toolchain), rooktest.sh (smoke test)
.github/                # workflows/ci.yml (jobs doge, statisch, js, docker) + dependabot.yml
.jscpd/                 # jscpd duplication thresholds for source and tests
.gitleaks.toml          # gitleaks config for the secret scan
data/                   # runtime state (gitignored): *.dson, uploads/, import/, audit.dsonl
docs/                   # ARCHITECTURE, DATA-MODEL, PRODUCTION: the on-demand reference set
CLAUDE.md, GEMINI.md    # only import AGENTS.md (Claude Code, Gemini CLI)
.agents/skills/         # canonical repo skills: writing-doge, modern-web-guidance, maintaining-docs
.agents/roles/          # tool-neutral agent roles: executor, explorer
.claude/                # agents/ adapters (executor, explorer); skills/ symlinks to .agents/skills/
.codex/                 # config.toml + agents/ adapters (executor, explorer)
.gemini/                # agents/ adapters (executor, explorer)
```

## Key entities

One DSON collection each; fields and invariants in [docs/DATA-MODEL.md](docs/DATA-MODEL.md).

- **Rekening**: grootboekrekening in het rekeningschema (`rekeningen.dson`); nummer uniek en onwijzigbaar.
- **Journaalpost**: één transactie met debet-/creditregels, optioneel `btw_code` per regel (`journaal.dson`).
- **Bijlage**: inkoopbewijs (upload of import), nooit verwijderd (`bijlagen.dson` + `uploads/`).
- **KostenSjabloon**: terugkerende maandkosten-generator (`terugkerend.dson`).
- **Aangifte**: één ingediend tijdvak met bevroren rubriek-snapshot (`aangiften.dson`); een open tijdvak heeft geen record.
- **Instellingen**, **Tellers**: singleton Dicts (Mollie-sync-staat; id-uitgifte, nooit verlaagd).
- **Audit**: append-only `audit.dsonl`, één event vóór elke state-write.

## Conventions

- **Doge style:** four-space indent, `doge fmt` clean, `doge check` before every run; module files hold only definitions; every function/object and the file itself closes with `wow`.
- **Errors:** services `bonk` a `lib/fouten.doge` class (`Ongeldig`, `NietGevonden`, `Conflict`, `Vergrendeld`, `ExternFout`) with a `meldingen` text; a form handler re-renders a `Fout` and re-raises the rest; `antwoord_h` turns any other `Fout` into its status page; everything else is a 500 that leaks no internals.
- **Language:** identifiers in Dutch domain terms where the wet uses them (boeking, rubriek, tijdvak); user-facing copy in het Nederlands, kort en zakelijk, geen em-dashes of AI-marketingtoon. **Technical terms and jargon stay English**; never verdutchen (no "opslag", "persistentie", "domeinvrij"). Mixed Dutch prose with English jargon is the house style.
- **Comments:** default is none. Write one only when a reader would otherwise make a mistake: a fiscal rule, a non-obvious invariant, a language quirk. One line, two at most; no multi-line essays, no docstring-style param lists, no section banners. Never restate what the code or the function name says, re-explain AGENTS.md/docs (no "Hard Rule N"/"§0" citations as decoration), narrate a change ("nu", "fix", "voorheen"), or cite QA/finding IDs. Tests: a one-line hand-check of the expected value is enough. When in doubt, leave it out.
- **Dates:** `YYYY-MM-DD` strings everywhere; all date math via `lib/datum.doge` (`nap` has no date arithmetic).
- **No magic values:** tarieven/limieten → `app/services/btw.doge` (fiscaal); secrets → `.env`; non-secret defaults → `app/core/config.doge`.

## Testing & Lint

Run from the repo root; `scripts/doge` is the pinned toolchain, never a stale global `doge`.

- `scripts/test.sh`: everything, same stages as CI (fmt, check, guards, tests, js, audit, jscpd, semgrep, gitleaks, docker).
- `scripts/test.sh --doge` (fmt + check + guards + tests), `--guards` (guards only), `--stage X` (one stage), `--skip X` (all but X).
- `scripts/doge check <paths>`: fastest feedback, silent when clean; CI adds `--deny-warnings`. `scripts/doge fmt --check <paths>` audits files and directories, `scripts/doge fmt <paths>` rewrites in place. `scripts/doge test <paths>` runs every zero-arg top-level `test…` function (`amaze` assertions).
- **Guards are ratchets:** a guard fails on a new violation and also when its baseline in `tests/guards/baseline/<guard>/<path>.txt` could be lower. Then lower the baseline in the same change; never raise one without the user's approval.
- Shared test data comes from `tests/fixtures.doge`, external services from `tests/fakes.doge`; never real network calls. Helper functions must **not** start with `test` (the runner would execute them).
- Fiscale rekenregels get table-driven tests with hand-checked expected values.

## Security standards

These hold at all times; a fix that needs to relax one has not found its root cause yet.

- **Strict CSP** (`default-src 'self'`, set in `web/http.doge`): no inline script or style, no external origins.
- **Escaping:** all rendered input via `web/html.doge`.
- **Herkomst-check:** `web/herkomst.doge` refuses a `Host` outside `TOEGESTANE_HOSTS` and cross-site unsafe requests (`Sec-Fetch-Site`/`Origin`).
- **Uploads** validated server-side; client checks are UX only.
- **`/internal/`** only from a loopback peer (`howl.peer`) with `INTERN_TOKEN` (`crypto.same`); the reverse proxy blocks it externally.
- **No secrets in logs or responses**; a 500 never leaks internals.
- **Supply chain:** dependabot and `npm audit`; semgrep and gitleaks run in CI.

## Browser policy

Evergreen browsers only. Baseline newly available features are used without fallback or polyfill. The no-JS baseline (server-rendered forms) always works completely; JS is progressive enhancement only.

## Maintainability

- **Reuse first:** one home per concern; extend the existing helper before writing a new one. Three equal lines or blocks are the trigger to extract.
- **Limits, enforced by guards:** function ≤ 40 lines, file ≤ 300 lines (source) / ≤ 500 (tests), line ≤ 160 characters.
- **Explicit over clever;** no dead code, no commented-out blocks, no half-finished features.

## Working approach and Definition of done

Plan → executor step → review. Read only the files you touch plus their direct imports; grep for the existing pattern and match it. When the right solution needs an external change or is split between two sound options, ask instead of picking the cheaper one.

**Done when:**

- `scripts/test.sh --doge` is green; the full `scripts/test.sh` too for CI, Docker or dependency changes.
- Docs updated in the same change (where a new piece lives, entity changes, folders); Hard Rules intact.
- Scope is tight: a bug fix changes the bug, a feature adds the feature; observed debt is reported, not silently fixed.

## Agents

Tool-neutral: Claude Code, Codex and Gemini CLI each load this file (`CLAUDE.md` and `GEMINI.md` only import it) and the skills in `.agents/skills/`.

- **Orchestrator** (the main session): scopes, plans, delegates, reviews every diff against the plan and the Hard Rules, merges. Trivial one-file fixes it does itself.
- **`executor`**: implements one plan step; role in `.agents/roles/executor.md`. Give it the exact files, the pattern to copy and the tests to run; it does not see your conversation.
- **`explorer`**: read-only research with a self-contained handoff; role in `.agents/roles/explorer.md`.
- Each tool has a thin adapter per role that only sets model, tools or sandbox and points at the role: `.claude/agents/`, `.codex/agents/` (plus `.codex/config.toml`), `.gemini/agents/`. Subagents never delegate further.

## Maintaining these docs

Use the **`maintaining-docs`** skill. Docs say what lives where and the rules, never behaviour-as-story, history or version numbers. Line budgets: AGENTS ≤ 180, ARCHITECTURE ≤ 280, DATA-MODEL ≤ 260, PRODUCTION ≤ 160, README ≤ 60.

# Boekhond — Architecture

For: what lives where and what each part is for, so nobody has to scan the code. **Do not read top-to-bottom**: check §0, then grep for `## <n>.`.
Not here: behaviour, how-it-works and history (code and tests); entities, btw-codes and rubrieken ([DATA-MODEL.md](./DATA-MODEL.md)); install, secrets and incidents ([PRODUCTION.md](./PRODUCTION.md)). One short sentence per fact.

| § | Contents |
| --- | --- |
| 0 | Lookup table: where does X go? (check this first for any new code) |
| 1 | Principles |
| 2 | Topology: pups, request loop, scheduler, herkomst, headers |
| 3 | Layers, module index, cross-cutting helpers |
| 4 | Persistence |
| 5 | Doge constraints that shape the design |
| 6 | Cross-cutting concerns |
| 7 | Modularity contract: rules, guards, wrong → right |
| 8 | Maintenance |

## 0. Lookup — where does X go?

Every row has exactly one home; anywhere else is a contract violation (§7).

| You are adding or changing… | It goes in… |
| --- | --- |
| A business rule or behaviour | A service in `app/services/`, never a handler |
| Anything that computes btw: tarief, btw-code → rubriek, afronding, suppletie-drempel | `app/services/btw.doge` |
| Creating, validating or storneren a journaalpost; a post builder (inkoop, bank/privé, privégebruik, memoriaal); `BRON_*` | `app/services/journaal.doge` |
| Journaal screens: read models (lijst, detail, formulieren, CSV) and the form bookings `boek_*` | `app/services/boekingen.doge` |
| The rekeningschema: seed, `REK_*`, `TYPE_*`, `SYSTEEM`, lookups | `app/services/rekeningen.doge` |
| Deactivating or reactivating a rekening or kostensjabloon (refusal rules, confirm model) | `app/services/activering.doge` |
| Upload validation, bijlage storage, the import-map scan | `app/services/bijlagen.doge` |
| Anything combining journaal and bijlagen: koppelen, import-inbox, koppelbare posten | `app/services/koppeling.doge` |
| Booking Mollie payments and refunds; Mollie sync-state | `app/services/mollie.doge` |
| The Mollie API client and its paging | `app/services/mollie_api.doge` |
| An outbound HTTP call to an external API | `app/services/extern_api.doge` `haal_json` |
| Exchange rates and conversion to EUR | `app/services/wisselkoers.doge` |
| Kostensjablonen and the monthly post | `app/services/terugkerend.doge` |
| Tijdvak: lock, `j`/`kw` validation, the te-doen default for a missing `j` or `kw`, deadline, openstaande tijdvakken | `app/services/tijdvak.doge` |
| Aangifte lifecycle (indienen, snapshot, suppletie-signaal) and aangifte read models | `app/services/aangifte.doge` |
| Balans, winst & verlies, jaaroverzicht and their CSV | `app/services/rapporten.doge` |
| The Overzicht (dashboard) read model | `app/services/dashboard.doge` |
| Export or import of the whole administratie | `app/services/overdracht.doge` |
| A step of the daily scheduler run | `app/services/dagtaak.doge` |
| A page or form endpoint | `app/handlers/<resource>_h.doge`: parse → one service call → render its view |
| Reading request input in a handler (store, config, vandaag, velden, params, tijdvak, bedragen, uploads) | `app/handlers/invoer_h.doge` |
| The HTML of a page and its own labels and headings: builders only, fed by a service read model | `app/views/<resource>_v.doge`, beside its `_h` |
| Page chrome: nav, layout, print layout, the error page | `app/views/layout_v.doge` |
| A shared view part: foutbanner, btw-legenda, bevestigdialoog, lege optie, fout op het enige veld, scheiding, (de)activeer-knop, -dialoog en -pagina | `app/views/onderdelen_v.doge` |
| An `/internal/` endpoint | `app/handlers/intern_h.doge` |
| A route or a per-route body cap | `app/routes.doge` `ROUTES` / `BODY_CAPS` |
| A route path, URL builder or asset path | `app/core/paden.doge` |
| A user-facing message, a `bonk` text, or copy used on more than one page | `app/core/meldingen.doge` |
| An audit action name (never renamed) | `app/core/auditacties.doge` |
| An error meant for the user, or pointing an `Ongeldig` at its form field (`met_veld`) | A `lib/fouten.doge` class; any other error is a crash |
| The HTTP status of a `Fout` (400/404/409/502), a form re-render with that status, act-then-redirect, a view as HTML response | `app/handlers/antwoord_h.doge` |
| The shared (de)activeer handler flow (bevestigpagina, actie, lijst met fout, redirect) | `app/handlers/activering_h.doge` |
| An env key, a non-secret default or a config constant | `app/core/config.doge` |
| A collection name, its empty default, the overdracht order | `app/store/collectie.doge` |
| Any read or write under `data/`, ids, today and timestamps | `app/store/store.doge` |
| Boot, the scheduler pup and the request loop | `main.doge` |
| Handling one request: refusal, herkomst, static, router, the catch-all 500 | `web/afhandeling.doge` |
| HTTP/1.1 parsing, responses, security headers, connection pups | `web/http.doge` |
| Other domain-free HTTP plumbing: routing, form and multipart decoding, static files | `web/` (see the module index) |
| HTML building and escaping | `web/html.doge` |
| The Host and cross-site check | `web/herkomst.doge` |
| Date math, kwartalen, Europe/Amsterdam, the real clock | `lib/datum.doge` |
| Money: parse, format, afronding op centen | `lib/geld.doge` |
| CSV output with the formula-injection guard | `lib/csv.doge` |
| A generic list, Dict or string helper | `lib/` (see the module index) |
| Client-side progressive enhancement; styles | `static/djs/boekhond.djs` (built by `build-js.mjs`; hooks and upload limits come from `data-*` and `accept` in the view); `static/style.css` |
| A test | `tests/test_<module>.doge`; data from `tests/fixtures.doge`, externals from `tests/fakes.doge` |
| A guard or a guard parsing helper | `tests/guards/test_<guard>.doge`; shared parsing in `tests/guards/broncode.doge` |

## 1. Principles

1. **Modular by contract.** Handlers do HTTP, services do behaviour, the store does persistence; `web/` and `lib/` are domain-free. No layer reaches across.
2. **One source of truth per concern.** A duplicated fiscal rule is a compliance bug, not just debt.
3. **Boring beats clever.** One user, tiny volume: sequential request handling, DSON files, server-rendered HTML.
4. **Audit-first.** Every mutation is an `audit.dsonl` line before it is state; the administratie is reconstructable.
5. **Language gaps go upstream.** A missing primitive is a DogeLanguage/doge ticket plus a Boekhond tracking issue; dependent work waits for the release.

## 2. Topology

```text
Browser (LAN/VPN) ─HTTP─▶ reverse proxy ─▶ Docker container ▸ boekhond binary
         accept pup (http.serveer) ─▶ one pup per connection (http.verbinding): parse, send, close
                                            │ bowl [req, antwoord-bowl]
         main thread loop (main.start) ─▶ Afhandeling.verwerk: herkomst → static | router → handler → service → store
         scheduler pup (main.scheduler_lus) ─ 06:00 ─▶ POST loopback /internal/run-recurring ─▶ dagtaak
         data/ volume: *.dson (atomic), audit.dsonl (append), uploads/, import/
```

- **Pups:** connection pups only do socket I/O; every request is handled single-threaded on main via the `verzoeken` bowl. Pups share no state.
- **Request loop:** `Afhandeling.verwerk` (`web/afhandeling.doge`) sends a parse refusal (`afgewezen`: 400/411/413/431) as-is, runs `herkomst.weiger_reden`, serves `paden.STATIC_PREFIX` via `static.bedien`, else sets `req["ctx"]` and calls the router; one outer catch renders a 500 unless the `fout_antwoord` hook (`antwoord_h.fout_antwoord`) maps a `Fout` to its status. HEAD never gets a body.
- **Scheduler and dagtaak:** started only with an `INTERN_TOKEN`; `intern_h.run_recurring` checks a loopback peer plus the token header and runs `dagtaak.draai` (Mollie-sync, terugkerende kosten, import-scan), each step idempotent and caught on its own.
- **Herkomst:** 403 for a `Host` outside `TOEGESTANE_HOSTS` (loopback always passes) and for an unsafe method whose `Sec-Fetch-Site` or `Origin` is cross-site.
- **Headers:** `http.bouw_response` adds `VEILIGHEIDSKOPPEN` to every response: CSP `default-src 'self'` with `frame-ancestors 'none'` and Trusted Types (`require-trusted-types-for 'script'`, `trusted-types 'none'`), `X-Frame-Options`, `nosniff`, `Referrer-Policy`, `Permissions-Policy`, COOP and CORP `same-origin`. Caching: HTML and assets `no-cache` (assets with an ETag, 304 on match), downloads and exports `no-store`.

## 3. Layers

| Laag | Pad | Verantwoordelijk | Must NOT |
| --- | --- | --- | --- |
| Boot | `main.doge` | Config, store, seed, router, pups, request loop (wires `Afhandeling`), scheduler loop | Hold business logic; be imported |
| Routes | `app/routes.doge` | `ROUTES`, `BODY_CAPS`, `maak_router`; imports handlers, `web/router.doge`, `app/core/`, `lib/` | Import services or the store |
| Handlers | `app/handlers/` | Parse → service → render; imports `web/http.doge`, `web/forms.doge`, `web/multipart.doge`, `invoer_h`, `antwoord_h`, `activering_h`, services, `app/views/`, `app/core/`, `lib/`. Shared handler helpers: `invoer_h` (input), `antwoord_h` (`Fout` → status, HTML response), `activering_h` ((de)activeer flow) | Call a store method; compute btw; build HTML (the view does); import `web/html.doge`; call `http.html_response` (use `antwoord_h.html`); pass a callback into a service |
| Views | `app/views/` | Page HTML from a read model with the `web/html.doge` builders; imports `web/html.doge`, `app/views/`, `app/core/`, `lib/` | Import services, the store or `web/forms.doge`; take a `store`; write a tag literal |
| Services | `app/services/` | All behaviour and domain errors; import other services, `app/store/collectie.doge`, `app/core/`, `lib/` | Import handlers, `web/` or `app/store/store.doge` (the `Store` arrives as an argument); touch another owner's collection |
| Store | `app/store/` | Atomic DSON, audit, ids, clock, files under `data/`; imports `app/store/`, `app/core/`, `lib/` | Hold domain rules |
| Core | `app/core/` | Config, paths, messages, audit actions; imports `app/core/`, `lib/` | Import services, store or `web/` |
| Web | `web/` | Domain-free HTTP micro-framework; imports `web/`, `lib/` | Import `app/` |
| Lib | `lib/` | Domain-free helpers; imports `lib/` | Import `app/` or `web/` |

### Module index

| Module | What it is for |
| --- | --- |
| `main` | Boot, `scheduler_lus`, `start` |
| `routes` | Route table, body caps, router construction |
| `config` | `.env` loading (real env wins), defaults, startup warnings |
| `paden` | Route paths, URL builders (`vul`, `met_tijdvak`, `met_jaar`), asset paths |
| `meldingen` | Every message and shared text: constants, functions for interpolated texts |
| `auditacties` | Audit action names |
| `store` | `Store`: `lees`/`laad`, `bewaar`, `commit`/`commit_alle`, `audit`, `nieuw_id`, files, import-map |
| `collectie` | Collection names, `leeg`, `ALLE`, `ADMINISTRATIE` |
| `btw` | `CODES`, `RUBRIEKEN`, `PORTAAL`, splitting, rubrieken, specificatie, suppletie |
| `journaal` | Journaalposten: validation, numbering, builders, koppelen, storno |
| `boekingen` | Journaal read models and form bookings |
| `rekeningen` | Rekeningschema and system rekeningen |
| `activering` | (De)activation of rekeningen and kostensjablonen |
| `bijlagen` | Upload validation, storage, import-scan |
| `koppeling` | Journaal × bijlagen: koppel, claims, inbox, gekoppeld, post-opties |
| `mollie` | Mollie sync, booking, afgehandeld-list, Inkomsten read model |
| `mollie_api` | `MollieApi`: payments and refunds with paging |
| `extern_api` | `haal_json`, `veld`, `waarde_of_none` (`ANTWOORDFOUTEN` → none): the one outbound HTTP client |
| `wisselkoers` | `Wise` rate source, `omreken` |
| `terugkerend` | Kostensjablonen and `genereer` |
| `tijdvak` | Aangiften collection, lock, validation, te-doen default (`gekozen`), deadlines, lists |
| `aangifte` | `dien_in`, `cijfers_uit`, suppletie-signaal, aangifte read models and CSV |
| `rapporten` | Balans, winst & verlies, jaaroverzicht, CSV exports |
| `dashboard` | Overzicht read model |
| `overdracht` | Export bundle and import on an empty instance |
| `dagtaak` | `draai`: the three scheduled steps, each caught |
| `invoer_h` | Request input helpers |
| `antwoord_h` | `Fout` class → HTTP status, `html`, `formulierfout`, `actie_of_formulier` (303 or re-render), the `fout_antwoord` hook (HTML error page) |
| `activering_h` | `deactiveer`/`activeer` per soort for `rekeningen_h` and `terugkerend_h` |
| `aangifte_h`, `aangifte_v` | Aangifte overzicht, doen (privégebruik), dien-in bevestigpagina, historie, print, CSV |
| `bijlagen_h`, `bijlagen_v` | Upload, inbox, scan, koppel, download |
| `dashboard_h`, `dashboard_v` | Overzicht page |
| `health_h` | `/health` |
| `intern_h` | `/internal/run-recurring` with token and loopback check |
| `journaal_h`, `journaal_v` | Journaal list, detail, inkoop, bank, memoriaal, storno, CSV |
| `mollie_h`, `mollie_v` | Inkomsten page, sync, afgehandeld |
| `overdracht_h`, `overdracht_v` | Overdracht page, export, import |
| `rapporten_h`, `rapporten_v` | Report pages and CSV |
| `rekeningen_h`, `rekeningen_v` | Rekeningschema page, add, (de)activate with a bevestigdialoog |
| `layout_v` | Nav, page and print layout, error page |
| `onderdelen_v` | Foutbanner, btw-legenda, bevestigdialoog and its no-JS page, lege optie, fout op het enige veld, `gescheiden`, (de)activeer-knop, -dialoog en -pagina |
| `terugkerend_h`, `terugkerend_v` | Kostensjablonen page, add, (de)activate with a bevestigdialoog, generate |
| `afhandeling` | `Afhandeling`: one request to response Bytes, never raises; crash log without the message |
| `http` | Request parsing, `bouw_response`, response helpers, `serveer`, `verbinding` |
| `router` | `Router`: method + pattern, path params, 404/405 |
| `forms` | `decode`, `enkel`, `geheel` |
| `multipart` | `parse` of a raw Bytes body |
| `html` | `Html`, `escape`, `el`/`samen` and the page, form, table, dialog and chart builders |
| `herkomst` | `weiger_reden` |
| `static` | `bedien` with content types, traversal check, ETag |
| `datum` | Dates, kwartalen, timezone, `Klok` |
| `geld` | `parse`, `bedrag`, `waarde`, `rond2`, `formatteer`, `formatteer_euro`, `binnen_grens`, `netto` |
| `csv` | `bouw`, `rij` |
| `lijsten` | `zoek`, `met`, `kopie_rijen`, `aflopend_op` |
| `teksten` | `CRLF`, `ontquote`, `extensie` |
| `fouten` | `Fout` (message + optional `veld`) and its kinds `Ongeldig`, `NietGevonden`, `Conflict`, `Vergrendeld`, `ExternFout`; `met_veld` |

### Cross-cutting helpers: reuse first

Extend the §0 home before writing a new helper; the shared ones are `lib/datum.doge`, `lib/geld.doge`, `lib/fouten.doge`, `app/core/`, `invoer_h`, `antwoord_h`, `activering_h` and `app/views/onderdelen_v.doge`.

## 4. Persistence

- **DSON, one file per collection** in `data/`: `data/<naam>.dson`, names in `collectie.ALLE`, read through the store on every call (no in-memory cache); entities and fields in [DATA-MODEL.md](./DATA-MODEL.md).
- **Atomic writes:** `store.bewaar` and `bewaar_bestand` write through `fetch.write`/`write_bytes`: a temp file in the same directory, flushed, then renamed over the target.
- **Audit:** `store.commit` appends one `{ts, actie, entiteit, id, data}` line to `audit.dsonl` before the save; `commit_alle` writes one line per event and saves once. The log is append-only, never rotated.
- **`app/store/collectie.doge`:** collection names, `leeg` (Dict for `tellers`/`instellingen`, else List), `ALLE` in overdracht write order, `ADMINISTRATIE` (the collections that make an instance non-empty). Ids come from `store.nieuw_id(prefix)` and are never reused.
- **Files:** bijlagen under `data/uploads/`; the import inbox `data/import/` with `overgeslagen/` for refused files; the store never deletes a stored bijlage.
- **Owner per collection** (`EIGENAAR` in `tests/guards/test_collecties.doge`); others call the owner's accessor:

| Collectie | Owner | Accessor |
| --- | --- | --- |
| `journaal` | `app/services/journaal.doge` | `journaal.alle`, `zoek` |
| `aangiften` | `app/services/tijdvak.doge` | `tijdvak.alle`, `vind` |
| `bijlagen` | `app/services/bijlagen.doge` | `bijlagen.alle`, `zoek` |
| `terugkerend` | `app/services/terugkerend.doge` | `terugkerend.alle`, `zoek` |
| `rekeningen` | `app/services/rekeningen.doge` | `rekeningen.alle`, `per_nummer` |
| `instellingen` | `app/services/mollie.doge` | `mollie.instellingen` |
| `tellers` | `app/store/store.doge` | `store.nieuw_id` |

`app/services/overdracht.doge` is exempt: it reads and writes every collection as a whole.

- **Clock:** `Store(data_dir, klok)` takes the clock; `store.vandaag()` and `store.stempel()` are the only sources of today and timestamps. `datum.Klok` is the real clock and `lib/datum.doge` the only reader of `nap.now`; tests inject `fakes.VasteKlok`.

## 5. Doge constraints

Language facts, not preferences; read before a structural change.

1. **A stem is the module name.** Boekhond uses no `aka` alias, so a handler that imports the service of the same name carries the `_h` suffix, and a stem is never a stdlib name.
2. **A bare `so name` resolves stdlib → declared dependency → sibling `name.doge`; any other file needs a string path.** Module files hold only definitions, so all wiring lives in `main.doge`.
3. **Decimal and Float never mix** (`TypeError`), and `dson.emit` of a Decimal is a `TypeError`: amounts are stored as strings.
4. **Pups deep-copy and share nothing;** bowls are the only shared handle and a socket passed to a pup moves. Hence one main loop and loopback HTTP for the scheduler.
5. **Handlers reach boot state through `req["ctx"]`,** because the router calls `handler(req)` positionally and top-level handlers cannot capture `start()` locals.
6. **Binary bodies use `recv_bytes`/`send_bytes`;** `recv` is Str-typed and counts characters.
7. **`nap` has no date arithmetic;** all date math lives in `lib/datum.doge`.
8. **A local named like an imported module shadows it.**
9. **`doge test` runs a file's top-level code, then every zero-arg top-level function whose name starts with `test`;** helpers never start with `test`.

## 6. Cross-cutting concerns

| Concern | Home | Rule |
| --- | --- | --- |
| Config | `app/core/config.doge` | `laad()` once at boot; the Dict travels via `req["ctx"]`; only module that calls `env.get`; secrets without defaults |
| Paths | `app/core/paden.doge` | Only file with route and URL literals |
| Messages | `app/core/meldingen.doge` | Every message and shared text once; functions for interpolation; a page's own labels live in its view |
| Audit | `app/store/store.doge` + `app/core/auditacties.doge` | One event before every state write; action names never renamed |
| Clock | `app/store/store.doge` + `lib/datum.doge` | Today and timestamps only via the `Store`; `nap.now` only in `lib/datum.doge` |
| Money | `lib/geld.doge` | Decimal from parse to store string; handlers parse, services receive Decimals |
| Btw | `app/services/btw.doge` | The only file that computes btw or names a btw-code or rubriek literal |
| Tijdvak | `app/services/tijdvak.doge` | One lock check (`controleer_open`) for every write into a period |
| Errors | `lib/fouten.doge` + `app/handlers/antwoord_h.doge` | Services `bonk` a `lib/fouten.doge` class with a `meldingen` text, also for a missing record; a form handler re-renders a `Fout` with its status; everything else propagates to the hook or the 500 |
| Escaping | `web/html.doge` | Every value through a builder, which escapes all but an `Html`; `Html` is the only raw type and only `web/html.doge` makes one or writes tags |
| CSV | `lib/csv.doge` | `;`-separated, formula cells neutralised; services shape the rows |
| Uploads | `app/services/bijlagen.doge` | Extension allow-list, size cap, magic bytes, generated name; download via a route, never `/static/` |
| External HTTP | `app/services/extern_api.doge` | Only `howl.request` besides the scheduler loopback in `main.doge`; tests use `tests/fakes.doge` |
| Scheduler | `main.doge` + `app/services/dagtaak.doge` | Loopback POST only; each step idempotent and caught on its own |
| Logging | `main.doge`, `web/http.doge`, `web/afhandeling.doge`, `app/services/dagtaak.doge` | `bark` to stdout; never a secret or request body |
| Headers | `web/http.doge` | `VEILIGHEIDSKOPPEN` on every response; strict CSP, so no inline script or style |

## 7. Modularity contract

Every change satisfies all rules; `scripts/test.sh --guards` runs them.

1. Imports follow the §3 table (`TOEGESTAAN`; tests may import anything); no cycles; unique basenames, never a stdlib name; `_h` only in `app/handlers/`, `_v` only in `app/views/`; no local shadows a module; no `aka` alias. Enforced by `tests/guards/test_lagen.doge`.
2. File ≤ 300 code lines (tests ≤ 500), function ≤ 40, line ≤ 160; imports and constants before the first function. Enforced by `tests/guards/test_omvang.doge`.
3. Comments at most two lines; no rule or section citations, issue numbers, history, TODO or banners. Enforced by `tests/guards/test_commentaar.doge`.
4. One owner per primitive: `fetch` mutations, `env.get`, `howl.request`, `nap.now`, HTML tags and `Html(`/`.markup`, `http.html_response` (`antwoord_h`), path literals, btw literals; no store call in a handler, `bonk` only a `fouten` class or a caught error, no `float(`, no collection or audit name literal. Enforced by `tests/guards/test_eigenaarschap.doge`.
5. A collection is read and written only by its owner (§4). Enforced by `tests/guards/test_collecties.doge`.
6. Catches are narrow; only the outer loops catch everything. Enforced by `tests/guards/test_vangnet.doge`.
7. Every message is unique and used. Enforced by `tests/guards/test_meldingen.doge`.
8. Routes are unique, GET or POST, `/internal/` only on `intern_h`, body caps only on POST routes. Enforced by `tests/guards/test_routetabel.doge`.
9. Doge pin, Node major, port and smoke-test routes agree across files. Enforced by `tests/guards/test_pariteit.doge`.
10. Test data via fixtures, real test names, test count never down. Enforced by `tests/guards/test_tests.doge`.
11. No top-level function without a reference in the source. Enforced by `tests/guards/test_dode_code.doge`.
12. Docs match the code: this module index, paths and links, the Project map, btw-codes, collections and enums, line budgets, no history. Enforced by `tests/guards/test_docs.doge`.

Ratchet guards accept a baseline in `tests/guards/baseline/<guard>/<path>.txt` that only goes down: lagen, omvang, commentaar, eigenaarschap, collecties, vangnet, tests, dode_code and docs. meldingen, routetabel and pariteit are strict.

### Common violations (wrong → right)

| Wrong | Right |
| --- | --- |
| `store.lees(collectie.JOURNAAL)` in `aangifte.doge` | `journaal.alle(store)` |
| `"<p>" + tekst + "</p>"` or `html.Html(…)` outside `web/html.doge` | `html.el("p", tekst)` or a composite builder; pass values, never pre-escaped text |
| `bonk "Onbekende rekening"` | `bonk fouten.Ongeldig(meldingen.onbekende_rekening(nr))` |
| `"/journaal/" + id` | `paden.journaal_post(id)` |
| `env.get("MOLLIE_API_KEY")` in a service | `cfg["mollie_key"]` from `config.laad` |
| `bedrag * 21 / 100` outside `btw.doge` | `btw.btw_bedrag(ex, code)` |
| `float(x)` or `nap.now()` in a service | `geld.bedrag(x)`; `store.vandaag()` |
| `howl.request(...)` in `mollie.doge` | `extern_api.haal_json(...)` |
| `oh no err!` that swallows everything | `antwoord_h.formulierfout(err, much fout: …)` in a handler; elsewhere `if not isa(err, fouten.Fout): bonk err` |
| A service returns `none` and the handler sends a 404 | `bonk fouten.NietGevonden(meldingen.…)` in the service |
| `store.laad("journaal", [])` | `collectie.JOURNAAL` inside the owner |
| A helper that takes `store` and re-reads `journaal` or `aangiften` within one request | The request-level service reads each list once (`journaal.alle`, `tijdvak.alle`) and passes it to helpers that take the list |

## 8. Maintenance

Add only the line that says where a new piece lives and what it is for.

- New module, handler or service: add its §0 row (if it is a new concern) and its module-index row; `tests/guards/test_docs.doge` fails until it is there.
- New layer, import rule or shared helper: update §3 and the guard that enforces it in the same change.
- Entity, field, btw-code or enum change: [DATA-MODEL.md](./DATA-MODEL.md). Folder change: the Project map in [AGENTS.md](../AGENTS.md). Runbook change: [PRODUCTION.md](./PRODUCTION.md).
- Lowering a baseline: the guard prints `Verlaag n naar m in <file>` or `Haal het uit de baseline`; edit or delete that file in the same change. Raising one needs the user's approval.

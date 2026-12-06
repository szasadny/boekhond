# Boekhond — Production

Runbook for one instance: install, update, configuration, secrets, rollback, incidents, backup and overdracht.
Not here: where code lives ([ARCHITECTURE.md](./ARCHITECTURE.md)), what the data means ([DATA-MODEL.md](./DATA-MODEL.md)), agent rules ([AGENTS.md](../AGENTS.md)).

An instance is one Docker container inside a VM/LXC on a LAN/VPN, behind a reverse proxy, with `data/` as volume. There is no app login: the network is the access boundary.

---

## 0. Critical invariants

Check these before any action on a running instance.

1. **`data/` is the whole administratie**: every `*.dson` collection, `audit.dsonl`, `uploads/` and `import/`. There is no database and no second copy inside the app.
2. **`audit.dsonl` is append-only.** Never edit, truncate, rotate or compress it in place.
3. **Bewaarplicht 7 jaar.** Nothing under `data/` is deleted by hand, and backups are kept at least 7 years.
4. **An ingediend tijdvak is immutable.** Never hand-edit a `*.dson` file; corrections are a storno in the app, in the open tijdvak.
5. **Rollback moves code, never data** (§5).

**Stop and ask the owner before:** writing anything under `data/` outside the app, restoring a backup over a live `data/`, or importing an overdracht-bundle.

---

## 1. Install

```sh
git clone <repo-url> boekhond && cd boekhond
cp .env.example .env              # fill in per §3 and §4
mkdir -p data && sudo chown 1000:1000 data
docker compose up -d --build
```

- The container runs as UID/GID 1000, so `data/` must be owned by 1000:1000 on the host.
- The image build downloads the Doge release binary for the host architecture (amd64 or arm64) from github.com and checks it against the release `SHA256SUMS` pinned in `.doge-versie`; a mismatch fails the build, there is no unverified fallback.
- Verify: `docker compose ps` shows `healthy` (the image healthcheck calls `GET /health`), then run `scripts/rooktest.sh` against the instance.
- Configure the reverse proxy (§3) and the backup (§7) before the first boeking.

## 2. Update

```sh
git pull
docker compose up -d --build
docker compose ps                 # wait for healthy
scripts/rooktest.sh
```

- Take a backup of `data/` (§7) before every update.
- Deploy only a commit whose CI run is green; `scripts/rooktest.sh --docker` checks a freshly built image before it replaces the running one, including the E2E flows (memoriaal, rekeningen, bijlagen, aangifte plus storno, export/import, `/internal/`) on throwaway containers. Against a base-URL it only reads; it never mutates a live administratie.

---

## 3. Host and proxy variables

All in `.env`; `.env.example` holds the schema.

| Variable | Read by | Meaning |
| --- | --- | --- |
| `PUBLISH_HOST` | `docker-compose.yml` | Host address the port is published on. Default `127.0.0.1` (only the proxy on the same host reaches it); set the VM/LXC's LAN/VPN address for direct network access. |
| `BIND_HOST` | app | Listener bind address. Default `127.0.0.1`; compose forces `0.0.0.0` inside the container so the published port reaches it. |
| `POORT` | app + compose | Listen port and published port. Default `8085`. |
| `DATA_DIR` | app | Data map, default `data`. In Docker it stays `data` (the volume is mounted on `/app/data`). |
| `TOEGESTANE_HOSTS` | app | Comma-separated `host[:port]` allow-list for the `Host` header; an entry without port matches any port. Unset = loopback only, with a startup warning. |

**Reverse proxy rules:**

- Terminate TLS at the proxy; the app speaks plain HTTP/1.1.
- Pass the `Host` header unchanged; the public host name must be in `TOEGESTANE_HOSTS`. Do not strip `Origin` or `Sec-Fetch-Site`: the app uses them against cross-site POSTs.
- **Block `/internal/` from outside.** Only the in-container scheduler calls it, over loopback.
- Allow request bodies of 256 MiB for `/overdracht/import`; 12 MiB covers every other route.
- Never expose the instance to the public internet; LAN/VPN only.

---

## 4. Secrets

Only in `.env` on the host, never in the repo, an issue or a log.

| Secret | Purpose | Empty means |
| --- | --- | --- |
| `INTERN_TOKEN` | Guards `/internal/run-recurring` (scheduler). Generate with `openssl rand -hex 32`. | Scheduler not started; `/internal/` refuses everything. |
| `MOLLIE_API_KEY` | Mollie-sync of payments and refunds. | Mollie-sync skipped. |
| `WISE_API_TOKEN` | Read-only Wise token for the USD→EUR koers of terugkerende kosten. | USD-sjablonen stay unbooked and are reported. |

**Rotate:**

1. Issue the new value (`openssl rand -hex 32`, or a new key in the Mollie/Wise dashboard).
2. Replace it in `.env` on the host.
3. `docker compose up -d` (recreates the container so the new `env_file` is read; `restart` does not).
4. Check `docker compose logs --tail=50 boekhond` for a clean start, then revoke the old key at the provider.

Rotate immediately when a secret may have leaked; also when someone who had host access leaves.

---

## 5. Rollback

```sh
git checkout <last-good-commit>
docker compose up -d --build
```

- Only code goes back. Never restore `data/` to undo a release: boekingen and audit events made since then would be lost.
- Wrong boekingen made by a bad release are corrected in the app with a storno.
- If the release changed the format of a `*.dson` file, the older code may not read it: stop and ask the owner.

## 6. Incidents

- **Logs:** `docker compose logs --tail=200 boekhond` (add `-f` to follow). The app logs to stdout only.
- **A 500:** the user sees `interne fout`; the log has a `verzoekfout:` line with the cause. Internals never reach the response.
- **Every page 403:** the `Host` is missing from `TOEGESTANE_HOSTS`, or the proxy rewrites `Host`/`Origin`.
- **Unhealthy container:** `docker inspect --format '{{json .State.Health}}' <container>` shows the last healthcheck results.
- **Scheduler:** logs `scheduler: run-recurring status <n>` or `scheduler-fout:` daily around 06:00; `geen INTERN_TOKEN` at start means it is off. Each step also runs by hand from the UI (Mollie-sync, terugkerende kosten, inbox-scan); all are idempotent.
- **Skipped import files** land in `data/import/overgeslagen/`; refused non-EUR Mollie items are listed on `/mollie`.
- After a fix: `scripts/rooktest.sh`, and check the tail of `audit.dsonl` for the expected events.

---

## 7. Backup and restore

**Backup:** the whole `data/` directory (`*.dson`, `audit.dsonl`, `uploads/`, `import/`), off-host, on a timer (restic or borg), retention at least 7 years.

- Each file is written atomically, but one operation can touch several files. For a consistent snapshot, `docker compose stop` → backup → `docker compose start`, or take a filesystem snapshot. Avoid the scheduler window around 06:00.
- Test a restore on a separate machine at least once a year.

**Restore:**

1. `docker compose stop`.
2. Move the current `data/` aside (never delete it).
3. Restore the backup into `data/` and `sudo chown -R 1000:1000 data`.
4. `docker compose start`, wait for `healthy`, run `scripts/rooktest.sh`.
5. Compare the tail of `audit.dsonl` with the last known events; book anything missing again in the app.

---

## 8. Overdracht to another instance

The `/overdracht` page moves the complete administratie between instances; bundle format in [DATA-MODEL.md](./DATA-MODEL.md) §5.

1. On the old instance: download the export (`GET /overdracht/export.json`): all collections, bijlagen and `audit.dsonl` in one JSON bundle.
2. Install the new instance (§1) with its own secrets and `TOEGESTANE_HOSTS`.
3. Import the bundle on `/overdracht`. Import only works on an instance without administratie (no journaal, bijlagen, sjablonen or aangiften); it never overwrites.
4. Check the aangiften and the rapporten against the old instance, then run `scripts/rooktest.sh`.
5. Keep the old `data/` as a backup for the rest of the bewaartermijn.

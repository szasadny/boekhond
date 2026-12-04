# Boekhond — Data Model

For: what each collection, field, btw-code and rubriek means, and which invariants the data holds.
Not here: process, flow order and timing (code and tests); persistence mechanics, owners and the clock ([ARCHITECTURE.md](./ARCHITECTURE.md) §4). Every entity, field, btw-code or enum change updates this file in the same change.

| § | Contents |
| --- | --- |
| 1 | Entities: one DSON collection each |
| 2 | btw-codes → aangifte-rubrieken |
| 3 | Tijdvak, aangifte, correcties, bewaarplicht |
| 4 | Invariants |
| 5 | Exportbundel |
| 6 | Enums |
| 7 | Conventions |
| 8 | Intentional denormalizations (do NOT "fix") |

## 1. Entities

```text
─── instellingen.dson (Dict) ── owner mollie ─────────────────────────────
  mollie_laatste_sync   "YYYY-MM-DD" of the last successful sync; display only, never a filter
  mollie_afgehandeld    [{soort, id, datum}]: refused Mollie items the user booked by hand;
                        the sync skips them. Unique per id, never removed
  (the Mollie API key is a secret: .env, never here)

─── rekeningen.dson (List) ── owner rekeningen ── Rekening ───────────────
  nummer      digits only; unique and immutable
  naam        required
  type        rekeningen.TYPES (§6); another type is refused
  btw_code    optional default for regels on this rekening: the inkoop and kostensjabloon
              forms use it when no code is chosen; without it a code is required
  actief      Bool; deactivate instead of delete. Not deactivatable: rekeningen.SYSTEEM and a
              rekening of an active kostensjabloon
  Seeded from rekeningen.STANDAARD. 8900 Afrondingsverschillen stays a system rekening:
  older Mollie posts reference it.

─── journaal.dson (List) ── owner journaal ── Journaalpost ───────────────
  id, datum, omschrijving, relatie (klant/leverancier, free text), created_at
  bron                  journaal.BRON_* (§6)
  regels                [{rekening, debet, credit, btw_code, btw_bedrag?}]: per regel debet
                        or credit filled; btw_code only on grondslag-regels (omzet, kosten)
  btw_bedrag            optional, >= 0: the factuur-btw on this grondslag-regel (Mollie incl − ex,
                        or "Factuur-btw" on a memoriaalpost); without it the btw is ex × pct
  bijlage_ids           [bijlage-id]
  mollie_payment_id     idempotency key of a Mollie payment post
  mollie_refund_id      idempotency key of a Mollie refund post (a mirrored omzet-post)
  refund_payment_id     Mollie paymentId of a refund post
  refund_van            post-id of the payment post, when that was booked first
  terugbetaald_via      [refund-post-id] on a payment post booked after its refund
  terugkerend_sleutel   "{sjabloon-id}-{YYYY-MM}": idempotency key per sjabloon and month
  valuta, bedrag_valuta only on a terugkerend post in a foreign currency: "USD" and the original
                        amount excl. btw; the regels are always EUR
  koers, koers_tijd, koers_bron   the rate used, its timestamp and source ("wise"); audit metadata
  storno_van            post-id: this post is the tegenboeking of that post
  correctie_van_datum   date in an ingediend tijdvak this post corrects (§3)
  correctie_van         post-id of the corrected post (herboeking via journaal.markeer_correctie)

─── bijlagen.dson (List) ── owner bijlagen ── Bijlage ─────────────────────
  id                      "b-N"
  journaalpost_id         none = in the import-inbox
  bron                    "upload" | "import" (from data/import/)
  bestandsnaam_origineel  metadata only, never a path
  pad                     "uploads/{jaar}/{id}.{ext}", jaar = local upload date
  mime                    derived from the validated extension, never from the client
  grootte_bytes, geupload_op

─── terugkerend.dson (List) ── owner terugkerend ── KostenSjabloon ───────
  id, actief            deactivate instead of delete
  leverancier           free text
  omschrijving          boekingsomschrijving
  kosten_rek            an active rekening of type "kosten"
  btw_code              an inkoop-code; empty on create → the btw_code of kosten_rek, stored here
  bedrag_ex             amount excl. btw in valuta; instance data, never in source
  valuta                wisselkoers.VALUTA (§6); missing on older sjablonen = "EUR"
  dag                   1 to terugkerend.MAX_DAG (28), so the boekdatum exists in every month
  vanaf                 "YYYY-MM": first month that may be booked

─── aangiften.dson (List) ── owner tijdvak ── Aangifte ────────────────────
  id, jaar, tijdvak     "Q1".."Q4"
  status                "ingediend"; an open tijdvak has no record
  ingediend_op          timestamp
  rubrieken             snapshot {rubriek: {bedrag, btw}} in hele euro's (§2)
  5a, 5b, saldo         verschuldigd, voorbelasting, 5a − 5b (negative = terug te vragen)

─── tellers.dson (Dict) ── owner store ───────────────────────────────────
  {prefix: last issued Int}: "j" journaalpost, "b" bijlage, "s" kostensjabloon, "a" aangifte

─── audit.dsonl (append-only, not a collection) ──────────────────────────
  {ts, actie, entiteit, id, data}: one line before every state write
```

## 2. btw-codes → aangifte-rubrieken

The fiscal heart; implemented only in `app/services/btw.doge` (`btw.CODES`), and this table is its specification. Every grondslag-regel carries exactly one code; its bedrag (credit − debet for verkoop, debet − credit for inkoop) is the grondslag. A storno has the opposite sign, so it nets.

| btw_code | Soort | % | Rubriek | Effect |
| --- | --- | --- | --- | --- |
| `hoog_21` | verkoop | 21 | **1a** | omzet → 1a, btw → 1a |
| `laag_9` | verkoop | 9 | **1b** | omzet → 1b, btw → 1b |
| `nul_binnenland` | verkoop | 0 | **1e** | omzet → 1e, no btw |
| `verlegd_naar_afnemer` | verkoop | 0 | **1e** | omzet → 1e, no btw; btw verlegd naar de NL-afnemer |
| `vrijgesteld` | verkoop | 0 | — | no rubriek; shown separately in the jaaroverzicht |
| `export_buiten_eu` | verkoop | 0 | **3a** | omzet → 3a, no btw |
| `levering_eu` | verkoop | 0 | **3b** | omzet → 3b, no btw; flags "ICP-opgaaf vereist" |
| `prive_gebruik` | verkoop | 21 | **1d** | grondslag → 1d, btw → 1d and 5a; Q4 only; self-netting memo pair on 0900 |
| `voorbelasting_hoog` | inkoop | 21 | **5b** | btw → 5b |
| `voorbelasting_laag` | inkoop | 9 | **5b** | btw → 5b |
| `verlegd_naar_mij` | inkoop | 21 | **2a + 5b** | ex → 2a, btw → 2a and the same btw → 5b |
| `import_buiten_eu` | inkoop | 21 | **4a + 5b** | ex → 4a, btw → 4a and → 5b |
| `verwerving_eu` | inkoop | 21 | **4b + 5b** | ex → 4b, btw → 4b and → 5b |
| `geen_btw` | inkoop | 0 | — | kosten only |
| `horeca` | inkoop | 0 | — | kosten incl. btw; btw not deductible |
| `relatiegeschenk_bua` | inkoop | 0 | — | kosten incl. btw; BUA, above € 227 per recipient per year |

Code fields: `aftrek` = the btw also counts in 5b; `zelf` = the btw is self-assessed, not paid to the supplier (verlegd: the factuur is exclusive, crediteur = ex).

**Totals and afronding:**

- **5a** = sum of the rubriek-btw (1a + 1b + 1d + 2a + 4a + 4b); **5b** = total voorbelasting; **saldo** = 5a − 5b.
- The aangifte is in **hele euro's**, rounded in eigen voordeel per rubriek: grondslag and verschuldigde btw down, voorbelasting (5b) up. The administratie stays on the cent, so netting verlegde btw can show a saldo of a few euro.
- Btw per regel: ex × pct, half-up on two decimals (`geld.rond2`).
- Inclusive amounts split like the factuur: `ex = rond2(incl × 100 / (100 + pct))`, `btw = incl − ex` (€ 100,00 → 82,64 + 17,36). That factuur-btw is verschuldigd (art. 37 Wet OB), so the omzetregel carries it as `btw_bedrag`; it may deviate at most `btw.FACTUUR_MARGE` (€ 0,01) from ex × pct.
- Mollie omzet is always `hoog_21`. Only `amount.currency == "EUR"` is booked; `settlementAmount` never; a payment of 0,00 has no omzet and no post.
- `btw.PORTAAL` also lists 1c, 3c and 5d so the overview matches Mijn Belastingdienst Zakelijk 1-op-1; Boekhond never fills them.
- A regel with an unknown code counts in no rubriek and is listed as `onbekend`; a snapshot without a rubriek (older records lack 1d) reads that rubriek as zero.

## 3. Tijdvak, aangifte, correcties, bewaarplicht

1. A kwartaal-tijdvak is **open** until an Aangifte record exists for it; open rubrieken are computed live from the journaalposten dated in it.
2. A valid tijdvak has kwartaal 1–4 and a jaar from this year minus `tijdvak.JAREN_TERUG` (room for a nihil-aangifte), or the earliest post's year if older, to this year plus `tijdvak.JAREN_VOORUIT`.
3. **Indienen** is manual in Mijn Belastingdienst Zakelijk; marking it in Boekhond is allowed once and only after the kwartaal has ended, and freezes the rubriek-snapshot.
4. The **deadline** is the last day of the month after the tijdvak; after it the tijdvak is **te laat**. **Te doen** is the oldest ended, not-ingediend kwartaal.
5. **Lock:** a post dated in an ingediend tijdvak is never saved, changed or given a bijlage.
6. **Correctie** = a storno in the open tijdvak (mirrored regels incl. `btw_code` and `btw_bedrag`, `storno_van` set) plus optionally a herboeking with `correctie_van`. Refused: a second storno of a post, a storno of a storno, a storno of a Mollie refund post, and a storno of a payment with a booked refund (the refund already reverses the omzet).
7. A Mollie item dated in an ingediend tijdvak is booked today in the open tijdvak with `correctie_van_datum`; if today's tijdvak is ingediend too, it is not booked.
8. **Suppletie-signaal:** posts in this tijdvak that correct an ingediend tijdvak (`storno_van` or `correctie_van_datum`) are netted per original tijdvak; the absolute sums add up. Above `btw.SUPPLETIE_DREMPEL` (€ 1.000) a suppletie is verplicht, within `btw.SUPPLETIE_TERMIJN_WEKEN` (8) weeks after discovery.
9. **Bewaarplicht (7 jaar):** nothing in an ingediend tijdvak is mutated or deleted; bijlagen are never deleted; the audit log is append-only.

## 4. Invariants

Enforced in services, each with a test.

1. **Every journaalpost balances:** som(debet) == som(credit) on the cent. `journaal.bewaar` also refuses fewer than two regels; a regel without an existing active rekening (a storno may hit an inactive one); debet and credit both or neither; a negative amount or one above `geld.MAX_BEDRAG`; a post without an amount above zero; a boekdatum more than a year after today.
2. A sjabloon-bron only carries codes of its own soort (`journaal.SOORT_PER_BRON`): inkoop for `handmatig` and `terugkerend`, verkoop for `mollie`. An inkoop code sits on a kostenrekening. A bank/privé post never uses 0900 as tegenrekening.
3. Btw is always derivable from the grondslag-regel (bedrag + `btw_code`, or its `btw_bedrag`); the service computes the btw-regel.
4. **Exactly once:** a Mollie payment is at most one post (`mollie_payment_id`), a refund at most one (`mollie_refund_id`), a kostensjabloon at most one post per month (`terugkerend_sleutel`; current month only, no backfill).
5. An import file becomes at most one Bijlage: the source file goes after ingest; a refused file moves to `import/overgeslagen/` and is never deleted.
6. Koppelen writes the post first (`journaal.koppel_bijlage`, lock-checked), then the Bijlage (`bijlagen.koppel_post`); the post side is leading, so a bijlage in a post's `bijlage_ids` never returns to the inbox.
7. `levering_eu` in a tijdvak raises the "ICP-opgaaf vereist" banner.
8. Amounts are Decimal everywhere; a Float in the domain is a bug in the parse layer.

## 5. Exportbundel

Not a collection but a file format: `GET /overdracht/export.json` delivers the whole administratie, `POST /overdracht/import` reads it on an empty instance (`app/services/overdracht.doge`).

```text
─── boekhond-export-YYYY-MM-DD.json (JSON, not DSON) ─────────────────────
  formaat      "boekhond-export"
  versie       1; another version is refused
  gemaakt_op   timestamp
  collecties   {tellers, instellingen, rekeningen, terugkerend, aangiften, journaal, bijlagen}:
               each exactly the content of the collection file (null when absent); amounts stay strings
  bestanden    {bijlage-id: base64}: the bytes behind every Bijlage
  audit        the raw audit.dsonl text
```

An import validates the whole bundle before the first write: known collections only, every journaalpost balances, every bijlage `pad` matches `uploads/{jaar}/{id}.{ext}` with an allowed extension (`bijlagen.geldig_pad`), every file is present with its `grootte_bytes`, every audit line is valid DSON. "Empty" means no `collectie.ADMINISTRATIE` content; `tellers` comes along so new ids continue.

## 6. Enums

| Home | Meaning | Values |
| --- | --- | --- |
| `journaal.BRON_*` | Origin of a journaalpost | `handmatig`, `terugkerend`, `mollie`, `bank`, `memoriaal` |
| `rekeningen.TYPES` | Type of a rekening | `activa`, `passiva`, `eigen_vermogen`, `omzet`, `kosten` |
| `tijdvak.OPEN` / `tijdvak.INGEDIEND` | Status of a tijdvak | `open`, `ingediend` |
| `btw.CODES` soort | Side of a btw-code | `verkoop`, `inkoop` |
| `btw.RUBRIEKEN` | Rubrieken Boekhond computes | `1a`, `1b`, `1d`, `1e`, `2a`, `3a`, `3b`, `4a`, `4b` |
| `mollie.PAYMENT` / `mollie.REFUND` | Mollie item soort | `mollie-payment`, `mollie-refund` |
| `wisselkoers.VALUTA` | Kostensjabloon currency | `EUR`, `USD` |
| Bijlage `bron` | Origin of a bijlage | `upload`, `import` |
| `journaal.KANT_*` | Bank/privé direction | `storting`, `onttrekking` |
| `journaal.STATUS_*` | Storno status of a post (read model) | `storneerbaar`, `gestorneerd`, `terugbetaald`, `storno_van`, `refund` |

Bron per flow: inkoop `handmatig`; kostensjabloon `terugkerend`; Mollie payment and refund `mollie`; bank/privé `bank`; memoriaal, privégebruik and storno `memoriaal`.

## 7. Conventions

- **Ids:** `"{prefix}-{n}"` from `tellers.dson` (`j-1`, `b-1`, `s-1`, `a-1`); never reused.
- **Dates:** `"YYYY-MM-DD"` in Europe/Amsterdam; months `"YYYY-MM"`; timestamps from `store.stempel()`.
- **Amounts:** Decimal in memory, canonical strings in DSON (`"1250.00"`, `geld.waarde`); `""` is the unused debet or credit side. Aangifte rubriek-bedragen are Int hele euro's.
- **Codes:** a `btw_code` is a key of `btw.CODES`; rekeningnummers are strings.
- **Optional fields:** readers tolerate a missing optional field on older records; `bijlage_ids` is always set on a new post.

## 8. Intentional denormalizations (do NOT "fix")

- **Aangifte snapshot:** rubrieken, 5a, 5b and saldo are stored at indienen and never recomputed; they are what was filed.
- **Koppeling on both sides:** `bijlage_ids` on the post and `journaalpost_id` on the Bijlage; the post side is leading.
- **Resolved `btw_code` on a kostensjabloon:** a later change of the rekening default does not change the sjabloon.
- **Factuur-btw as `btw_bedrag`** on the omzetregel instead of recomputing ex × pct: the factuur is leading.
- **Refund link on the later post:** `refund_van` on the refund or `terugbetaald_via` on the payment, so no booked post is mutated.
- **`correctie_van_datum`** on a correcting post, so the suppletie-signaal nets against the original tijdvak without a link.
- **Currency metadata** (`valuta`, `koers`, …) on a terugkerend post next to EUR regels: audit trail of the conversion.

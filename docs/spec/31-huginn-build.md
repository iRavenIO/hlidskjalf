# Odin specification, 31: Huginn, the build file

`30-huginn.md` says what Huginn is and why. This file says exactly what to build: files, tables, the catalogue document, the driver interface, the cache keys and scripts, each algorithm, every route's request and answer, and the tasks as cards.

Read `00-foundations.md`, `01-engineering.md` and `30-huginn.md` first. Where this file and `30-huginn.md` differ, stop and ask.

## 1. Files

```
huginn/
  cmd/huginn/main.go
  settings.go
  internal/
    app/app.go
    domain/            ids.go, catalogue.go (the document of section 3 and its validation), price.go, policy.go,
                       rule.go, guard.go, usage.go, window.go (calendar windows), door.go
    store/             provider.go, model.go, route.go, price.go, name.go, rule.go, guard.go, ceiling.go, limit.go, job.go, file.go
    driver/            driver.go (the interface), registry.go, sse.go (reading and writing event streams)
    driver/openai/     driver.go, usage.go, known.go
    driver/anthropic/  driver.go, usage.go, known.go, from_chat.go (serves the door openai_chat)
    driver/gemini/     driver.go, usage.go, known.go, from_chat.go
    driver/minimax/    driver.go, usage.go, known.go
    driver/fake/       a provider for tests: scripted answers, failures, delays, streams
    xlate/             messages_to_chat.go: lets the door anthropic_messages be served by a driver that speaks only openai_chat
    meterkeys/         the cache keys and the Lua scripts of section 5 (used by gateway, meter and jobs)
    health/            route health, the breaker, the split counters
    choose/            candidates and the five policies
    rules/             evaluation of a rule
    guards/            pattern.go, model.go, stream.go
    respcache/         the response cache
    gateway/           routes.go, call.go (the path), credential.go, estimate.go, settle.go, trace.go, models.go
    catalog/           routes.go, one file per resource, publish.go, try.go
    meter/             routes.go, usage.go, ceilings.go, limits.go, write.go, reaper.go, rebuild.go, compare.go
    jobs/              routes.go, jobs.go, files.go, poll.go
  migrations/0001_init.sql
  migrations/clickhouse/0001_usage.sql
  openapi.yaml
```

## 2. Tables

Every table is `STRICT` and has `tenant_id TEXT NOT NULL`, `created_at`, `updated_at INTEGER NOT NULL`, `updated_by TEXT NOT NULL`, and, where it is changed with `PATCH`, `version INTEGER NOT NULL DEFAULT 1`. They are left out below.

```sql
CREATE TABLE huginn_provider (id TEXT PRIMARY KEY, driver TEXT NOT NULL, name TEXT NOT NULL UNIQUE, base_url TEXT NOT NULL,
  secret_sealed TEXT NOT NULL, options TEXT NOT NULL DEFAULT '{}', rpm INTEGER, tpm INTEGER,
  budget_credits INTEGER, budget_window TEXT CHECK (budget_window IN ('day','week','month')), enabled INTEGER NOT NULL DEFAULT 1) STRICT;

CREATE TABLE huginn_model (id TEXT PRIMARY KEY, slug TEXT NOT NULL UNIQUE, doors TEXT NOT NULL, context_tokens INTEGER NOT NULL,
  output_tokens INTEGER NOT NULL, policy TEXT NOT NULL DEFAULT 'priority', retries INTEGER NOT NULL DEFAULT 1 CHECK (retries BETWEEN 0 AND 5),
  weights_version INTEGER NOT NULL DEFAULT 1, enabled INTEGER NOT NULL DEFAULT 1) STRICT;

CREATE TABLE huginn_route (id TEXT PRIMARY KEY, model_id TEXT NOT NULL, provider_id TEXT NOT NULL, upstream_model TEXT NOT NULL,
  priority INTEGER NOT NULL DEFAULT 100, weight INTEGER NOT NULL DEFAULT 100 CHECK (weight BETWEEN 0 AND 100),
  enabled INTEGER NOT NULL DEFAULT 1, UNIQUE (model_id, provider_id, upstream_model)) STRICT;

CREATE TABLE huginn_price (id TEXT PRIMARY KEY, provider_id TEXT NOT NULL, upstream_model TEXT NOT NULL, unit TEXT NOT NULL,
  credits INTEGER NOT NULL, per INTEGER NOT NULL CHECK (per > 0), tier_from INTEGER NOT NULL DEFAULT 0, valid_from INTEGER NOT NULL,
  UNIQUE (provider_id, upstream_model, unit, tier_from, valid_from)) STRICT;

CREATE TABLE huginn_name (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, policy TEXT NOT NULL DEFAULT 'priority',
  visible_to TEXT NOT NULL DEFAULT '"all"', cache_enabled INTEGER NOT NULL DEFAULT 0, cache_ttl_seconds INTEGER NOT NULL DEFAULT 3600,
  cache_scope TEXT NOT NULL DEFAULT 'user' CHECK (cache_scope IN ('user','shared')),
  weights_version INTEGER NOT NULL DEFAULT 1, enabled INTEGER NOT NULL DEFAULT 1) STRICT;

CREATE TABLE huginn_name_model (name_id TEXT NOT NULL, model_id TEXT NOT NULL, priority INTEGER NOT NULL DEFAULT 100,
  weight INTEGER NOT NULL DEFAULT 100, PRIMARY KEY (name_id, model_id)) STRICT;

CREATE TABLE huginn_rule (id TEXT PRIMARY KEY, position INTEGER NOT NULL UNIQUE, title TEXT NOT NULL,
  "when" TEXT NOT NULL, "then" TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1) STRICT;

CREATE TABLE huginn_guard (id TEXT PRIMARY KEY, position INTEGER NOT NULL UNIQUE, title TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('pattern','model')), stage TEXT NOT NULL CHECK (stage IN ('input','output')),
  action TEXT NOT NULL CHECK (action IN ('mask','refuse','flag')), config TEXT NOT NULL,
  stream_mode TEXT NOT NULL DEFAULT 'hold' CHECK (stream_mode IN ('hold','chunk')), names TEXT NOT NULL DEFAULT '[]',
  on_error TEXT NOT NULL DEFAULT 'refuse' CHECK (on_error IN ('allow','refuse')), enabled INTEGER NOT NULL DEFAULT 1) STRICT;

CREATE TABLE huginn_ceiling (id TEXT PRIMARY KEY,
  subject_kind TEXT NOT NULL CHECK (subject_kind IN ('installation','group','user','user_default','key','key_default')),
  subject_id TEXT NOT NULL DEFAULT '', "window" TEXT NOT NULL CHECK ("window" IN ('day','week','month')),
  limit_credits INTEGER NOT NULL, warn_percent INTEGER NOT NULL DEFAULT 80, enabled INTEGER NOT NULL DEFAULT 1,
  UNIQUE (subject_kind, subject_id, "window")) STRICT;

CREATE TABLE huginn_limit (id TEXT PRIMARY KEY, subject_kind TEXT NOT NULL, subject_id TEXT NOT NULL DEFAULT '',
  rpm INTEGER, tpm INTEGER, concurrent INTEGER, UNIQUE (subject_kind, subject_id)) STRICT;

CREATE TABLE huginn_catalogue_version (id INTEGER PRIMARY KEY CHECK (id = 1), version INTEGER NOT NULL) STRICT;

CREATE TABLE huginn_job (id TEXT PRIMARY KEY, user TEXT, key TEXT, name TEXT NOT NULL, model TEXT NOT NULL, provider TEXT NOT NULL,
  route TEXT NOT NULL, kind TEXT NOT NULL, upstream_id TEXT, state TEXT NOT NULL, hold TEXT, hold_credits INTEGER NOT NULL DEFAULT 0,
  result_file TEXT, error_code TEXT, next_poll_at INTEGER, polls INTEGER NOT NULL DEFAULT 0, finished_at INTEGER, expires_at INTEGER NOT NULL) STRICT;
CREATE INDEX huginn_job_poll ON huginn_job (state, next_poll_at);

CREATE TABLE huginn_file (id TEXT PRIMARY KEY, owner_user TEXT, owner_key TEXT, purpose TEXT NOT NULL, media_type TEXT NOT NULL,
  bytes INTEGER NOT NULL DEFAULT 0, state TEXT NOT NULL CHECK (state IN ('pending','ready')), expires_at INTEGER NOT NULL) STRICT;
```

Every write of the catalog service, in the same `Exec` as its own statement, does `UPDATE huginn_catalogue_version SET version = version + 1`. A write that changes a route's `weight`, or a name's list of models, also raises `weights_version` of the model or the name.

`migrations/clickhouse/0001_usage.sql`:

```sql
CREATE TABLE IF NOT EXISTS huginn.usage (
  call String, at DateTime64(3,'UTC'), tenant String, user String, groups Array(String), key String, client String,
  caller LowCardinality(String), name LowCardinality(String), model LowCardinality(String), provider LowCardinality(String),
  route String, door LowCardinality(String), rule String, policy LowCardinality(String), tries UInt8, cached UInt8,
  estimated UInt8, status LowCardinality(String), error_code LowCardinality(String), duration_ms UInt32, first_byte_ms UInt32,
  input_token UInt64, cached_input_token UInt64, cache_write_token UInt64, output_token UInt64, reasoning_token UInt64,
  image UInt32, audio_second Float32, video_second Float32, character UInt64, request UInt32,
  credits UInt64, guard_credits UInt64, saved_credits UInt64, tags Map(String,String), job String
) ENGINE = ReplacingMergeTree ORDER BY (toDate(at), call) TTL toDateTime(at) + INTERVAL 730 DAY;
```

`status` is `ok`, `error` or `refused`. `estimated` is 1 when the provider gave no usage and it was counted (section 4.4). `saved_credits` is what a cache hit would have cost. Sums read with `FINAL`.

## 3. The catalogue document

`huginn:catalogue` (JSON, compressed with gzip when larger than 64 KB; the first byte tells which):

```json
{ "v": 1, "version": 412, "built_at": "...",
  "providers": [ { "id","driver","name","base_url","secret_sealed","options","rpm","tpm","budget_credits","budget_window","enabled" } ],
  "models":    [ { "id","slug","doors","context_tokens","output_tokens","policy","retries","weights_version","enabled",
                   "routes": [ { "id","provider","upstream_model","priority","weight","enabled",
                                 "prices": { "<unit>": [ { "tier_from","credits","per" } ] } } ] } ],
  "names":     [ { "id","name","policy","visible_to","cache":{"enabled","ttl_seconds","scope"},"weights_version","enabled",
                   "models": [ { "model","priority","weight" } ] } ],
  "rules":     [ ... in order of position, enabled only ],
  "guards":    [ ... in order of position, enabled only ],
  "ceilings":  [ { "id","subject_kind","subject_id","window","limit_credits","warn_percent" } ],
  "limits":    [ { "subject_kind","subject_id","rpm","tpm","concurrent" } ] }
```

Prices are resolved when the document is built: for each (provider, upstream model, unit, tier) the row with the newest `valid_from` not in the future. The catalog service rebuilds the document on every write, every 60 seconds, and whenever a price's `valid_from` passes.

**Validation** (`domain.Catalogue.Validate`; a failed write answers `400 catalogue_invalid` with `details.rule` and the ids):

| Rule | |
|---|---|
| `route_refs` | a route's model and provider exist |
| `door_supported` | each of a model's `doors` is served by the driver of every one of its routes (section 4.1) |
| `name_refs` | a name's models exist; a name has at least one |
| `name_shadow` | a name does not equal a model's slug while `huginn.names.model_slugs` is on |
| `rule_refs` | a rule's `use_name` exists; its fields and operators are known |
| `guard_refs` | a guard's names exist; a model guard's name exists and is not itself listed in that guard's `names`; a `mask` action only with `kind = pattern` |
| `ceiling_subject` | `subject_id` is empty exactly for `installation`, `user_default`, `key_default` |
| `policy_known` | every policy is one of the five |

A gateway keeps the document in memory as indexed maps (`byName`, `bySlug`, `providerByID`, ceilings by subject). It builds the new index fully, then swaps a pointer (`atomic.Pointer`), so a call sees one version from start to end. Provider secrets are opened when a version is loaded, only for providers whose `secret_sealed` changed.

## 4. Drivers

### 4.1 The interface

```go
package driver

type Door string // "openai_chat", "openai_responses", "anthropic_messages", "embeddings", "native"

type Target struct {            // where one try goes
    BaseURL, Secret, UpstreamModel string
    Options map[string]any
}
type Request struct {           // what the caller sent
    Door   Door
    Path   string               // for the door "native": the rest of the path after /huginn/p/<driver>/
    Header http.Header
    Body   []byte
    Stream bool
}
type Usage struct {
    InputToken, CachedInputToken, CacheWriteToken, OutputToken, ReasoningToken, Character int64
    Image, Request int
    AudioSecond, VideoSecond float64
    Estimated bool
}
type Estimate struct { InputTokens, MaxOutputTokens int64; Other Usage; HasTools, HasImages bool }

type Driver interface {
    Name() string
    Doors() []Door                                                   // the doors it serves, native or translated
    Describe() Description                                           // for /admin/drivers: fields of `options`, fixed base address or free, known models with their limits and list prices
    Estimate(req Request) (Estimate, error)                          // section 30-huginn 7.2
    Build(ctx context.Context, req Request, t Target) (*http.Request, error) // the outgoing request; sets the model's upstream name and the provider's credentials; removes every header beginning with "odin-" and the caller's credential
    Read(req Request, resp *http.Response) (Answer, error)           // wraps the provider's answer
    Classify(resp *http.Response, err error) Outcome                 // the table of 30-huginn section 6.4
    ErrorBody(door Door, status int, code, message string) []byte    // an error in the door's own shape
    TextParts(door Door, body []byte) ([]TextPart, error)            // for guards: the text a caller sent, each with a JSON pointer
    ReplaceText(door Door, body []byte, parts []TextPart) ([]byte, error)
}

type Answer interface {
    Status() int
    Header() http.Header                 // content-type and the provider's request id only
    Next() (chunk []byte, text string, done bool, err error) // one event of a stream, or the whole body once; `text` is the answer's text in that chunk, for output guards and for counting
    Usage() Usage                        // valid after done
    Close() error
}
```

`registry.go` holds the four drivers and `fake`. `Outcome` is one of `OK`, `RetrySameRoute`, `NextCandidate`, `ReturnToCaller`.

**Doors per driver:**

| Driver | Native | Also serves |
|---|---|---|
| `openai` | `openai_chat`, `openai_responses`, `embeddings`, `native` | `anthropic_messages`, through `xlate` |
| `anthropic` | `anthropic_messages`, `native` | `openai_chat`, by `from_chat.go` |
| `gemini` | `native` | `openai_chat`, `embeddings`, by `from_chat.go` |
| `minimax` | `openai_chat`, `native` | `anthropic_messages`, through `xlate` |

A native door passes the body through with one change: the model's name. A translated door maps text, the system text, pictures given as base64 or as an address, tools and their results, the stop reason, usage, and streams. A request that uses a feature the translation does not cover is refused with `400 invalid_request` and `details.feature`; it is never sent with the feature dropped. Each translation has a table test of request and answer pairs kept as files under `testdata/`.

**The facts of a provider's API** (paths, header names, field names, event names, the list of known models and their limits) are taken from that provider's public documentation on the day of the build, and the page's address and date are written at the top of the driver's `known.go`. A builder who cannot reach the documentation stops and asks; nothing is written from memory. List prices in `known.go` are only suggestions shown in the panel; the price that counts is a row of `huginn_price`.

### 4.2 The model's name in an answer

The gateway replaces the top-level field `model` of a plain answer, and of each event of a stream that has one, with the name the caller asked. Nothing else of the body is changed; the provider's own ids stay. The change is made on the parsed top-level object only (`map[string]json.RawMessage`), so every other value keeps its bytes.

### 4.3 Headers

Sent to the provider: `content-type`, `accept`, the provider's credentials and version headers, and a caller's header whose name is in the driver's allow list (for example a beta flag). Everything else is dropped. Returned to the caller: `content-type`, the headers of `30-huginn.md` section 6.2, and `retry-after` when the gateway itself refuses.

### 4.4 Usage

1. A plain answer: read from the body's usage object.
2. A stream: read from the provider's usage event. For `openai_chat`, the driver sets `stream_options.include_usage = true` on the outgoing request; if the caller did not ask for it, the gateway drops the final usage-only event from what it sends on.
3. No usage arrived (the stream broke, or a compatible provider does not send it): input is the estimate, output is `ceil(characters of the text produced / 3)`, and `Estimated = true`.
4. `credits = ceil( Σ over units of count × credits / per )`, each unit priced at the tier row with the largest `tier_from` not above the call's input tokens (`domain.Price`).

## 5. The meter's keys and scripts

Every key a script touches carries the hash tag `{m}`, so that all of them are in one slot of a clustered cache: the scripts need that. This puts the meter's counters on one node; they are small (a few keys per subject and window).

| Key | Type | Holds |
|---|---|---|
| `huginn:{m}:ready` | string | set by the meter when the cells are right |
| `huginn:{m}:cell:<kind>:<id>:<window>:<start>` | hash | `settled`, `held`. `<kind>` is a subject kind or `provider`; `<id>` is `-` for the installation; `<start>` is `YYYYMMDD` of the window's first day. Life: to the window's end plus 2 days |
| `huginn:{m}:hld:<hold id>` | hash | `amount`, `gw`, `cells` (the cell keys, joined by a space), `call`. Life: 10 minutes, renewed |
| `huginn:{m}:holds` | sorted set | hold ids by expiry time |
| `huginn:{m}:gw:<gwi>` | set | the hold ids of one gateway copy |
| `huginn:{m}:gws` | sorted set | gateway copies by the time of their last heartbeat (every 10 seconds) |
| `huginn:{m}:rate:<kind>:<id>:<minute>` | hash | `r` requests, `t` tokens. Life 2 minutes |
| `huginn:{m}:open:<kind>:<id>` | sorted set | call ids in flight, by the time they must have ended |
| `huginn:{m}:warned:<cell>:<level>` | string | a warning was sent for this window |

**Which cells apply** (`meterkeys.Cells(cat, caller, provider, now)`): the list of `30-huginn.md` section 7.1, each for every window it has, in a fixed order (installation, groups by id, user, key, provider), with its limit. A subject with no ceiling contributes no cell. Window starts are computed in `huginn.meter.timezone`.

**Scripts** (Lua, loaded with `cache.Script`). All amounts are integers.

`reserve(KEYS: ready, holds, gw set, hold, cells...; ARGV: hold id, amount, now, ttl, gwi, call, limit per cell...)`
1. `ready` missing: return `{-1}`.
2. For each cell `i`: if `settled + held + amount > limit[i]`, return `{0, i}`.
3. For each cell: `HINCRBY held amount`; set its expiry if it has none.
4. Write the hold, add it to `holds` (score `now + ttl`) and to the gateway's set. Return `{1}`.

`adjust(KEYS: hold, cells...; ARGV: delta, limit per cell...)`: for a top-up and for moving to a candidate with another price. Hold missing: `{-2}`. If `delta > 0`, check every cell as in step 2 with `delta`; then `HINCRBY held delta` on every cell and on the hold's `amount`. Return `{1}` or `{0, i}`.

`settle(KEYS: holds, gw set, hold, cells...; ARGV: hold id, cost)`: read the hold's `amount` (0 if the hold is gone); for each cell `HINCRBY held -amount` (never below 0) and `HINCRBY settled cost`; delete the hold and its entries. Return `{1}` if the hold existed, else `{2}`: the meter had already released it, and the cost is still counted.

`release` is `settle` with cost 0. `renew(KEYS: holds, hold; ARGV: id, now, ttl)` moves the expiry.

`rate(KEYS: rate keys..., open keys...; ARGV: now, minute end, tokens, call, must-end time, rpm/tpm/concurrent per subject...)`: drop expired members of each `open` set; if any `r + 1 > rpm`, `t + tokens > tpm`, or `ZCARD >= concurrent`, return `{0, i, which}`; else increment all, add the call to each `open` set, return `{1}`. The gateway removes the call from the `open` sets when it ends, and adds the real output tokens to `t` at settlement.

A refused `rate` answers `429 rate_limited` with `Retry-After` = seconds to the minute's end (1 for `concurrent`) and `details: {"subject_kind","limit": "rpm" | "tpm" | "concurrent"}`.

**Warnings.** After `settle`, the gateway reads each cell; if `settled >= limit × warn_percent / 100` and `SET warned:<cell>:warn NX` succeeds, it raises `huginn.ceiling.warn` with `data: {"subject_kind","subject_id","window","percent"}`; the same at 100 percent with `huginn.ceiling.reached`.

## 6. The gateway's path, in code

`gateway/call.go` holds one function per step of `30-huginn.md` section 6.2, called in order by `Handle`. A step returns an `*errs.E` to stop. Whatever happens after step 10, a deferred function settles or releases the hold exactly once.

1. **Credential**: `httpx` with `authz.Rule{AllowUser: true, Scope: "huginn.call"}`. `x-api-key` is read as a bearer key. The caller kind is `user` (a token), `user_key` (a key with an owner), or `key`.
2. **Read**: the body is read up to `huginn.call.max_body_mb` (`413 body_too_large`). The door comes from the path. The name is the body's `model`. `driver.Estimate` for the door comes from any driver that serves that door natively (the estimate of input does not depend on the provider; `ceil(characters / 3)` where no counter exists).
3. **Rate**: the script of section 5, for the user, the key and the installation, with the limits of `huginn_limit` (a user without a row uses `user_default`, a key `key_default`).
4. **Rules**: section 7.
5. **Wishes**: parse the headers of section 6.5; a caller without the right that sends `odin-policy`, `odin-model`, `odin-provider` or `odin-no-fallback` gets `403 override_not_allowed`.
6. **Name**: `byName[name]`, or `bySlug` as a name of one model when the setting is on. Visible if `visible_to` is `all` or shares a group with the caller; an installation key without a named user sees every name.
7. **Input guards**: section 8.
8. **Cache**: section 9.
9. **Candidates**: section 6.1 below.
10. **Reserve**: `Cells` for the first candidate's provider; amount = the estimate at that candidate's prices. `{-1}` or a cache error: `503 meter_unavailable`. `{0, i}`: `429 ceiling_reached` with that cell's subject kind, window and `resets_at`.
11. **Call**: for each candidate: if its price differs, `adjust` the hold (a refusal ends the call with `ceiling_reached`); `Build`; send with a client whose time-out to the first byte is `huginn.call.timeout_first_byte_seconds` and whose whole life is `huginn.call.timeout_seconds`; `Classify`. `RetrySameRoute`: up to the model's `retries` more times, waiting 200 ms, 400, 800 and so on (with up to 20 percent random added), then the next candidate. `NextCandidate`: move on. `ReturnToCaller`: answer the provider's own status and body. Each try reports to `health` (section 6.2). The provider's budget cells differ per provider, so moving to another provider is `release` then `reserve` rather than `adjust`.
12. **Pass through**: copy `Answer.Next()` to the caller, flushing each event; a ticker renews the hold every 2 minutes; when the counted output reaches the held output, `adjust` by the first estimate's output part, and on refusal write the door's error event with `ceiling_reached` and stop reading. If the caller goes away, the provider's request is cancelled and what was produced is settled.
13. **Output guards**: section 8, between `Next()` and the caller.
14. **Settle**: `settle` with the cost of section 4.4; publish `odin.huginn.call.settled` (the row of section 2); send the trace (`40-saga.md` section 5.2) unless `odin-trace: off`; write the cache entry.

When the queue does not answer, settlements wait in a list in memory (at most 10,000); while the list is full, step 1 answers `503 queue_unavailable`.

### 6.1 Candidates (`choose.Candidates`)

```go
type Candidate struct{ Model *Model; Route *Route; Provider *Provider; EstCredits int64 }
func Candidates(cat *Catalogue, name *Name, door Door, est Estimate, w Wishes, h health.View, rnd *rand.Rand) []Candidate
```

1. Eligible routes of each model: enabled, the provider enabled, the breaker not open (or it is this copy's turn to probe), the provider's `rpm` and `tpm` have room (read from the provider's rate keys), the provider's budget cell has room for the estimate, a price exists for every unit the call needs. Apply `odin-provider`.
2. Order each model's routes by its policy; order the name's models by the name's policy, a model's value being that of its first route. Apply `odin-model`, `odin-policy`, and `odin-no-fallback` (keep the first only).
3. Empty list: `503 model_unavailable` (or `503 price_missing` when routes were dropped only for a missing price; raise `huginn.price.missing`).

| Policy | Key to sort by, ascending |
|---|---|
| `priority` | (`priority`, id) |
| `split` | first the route with the least `served / weight` among those with `weight > 0`, then the rest by (`priority`, id). `served` is read from `huginn:split:<model or name id>:<weights_version>` (a hash of route or model id to credits). When a candidate is chosen first, its estimate is added (`HINCRBY`); at settlement the difference to the real cost is added |
| `cheapest` | (`EstCredits`, `priority`, id) |
| `fastest` | (measured?, average, `priority`): an unmeasured route first; the average is time to the first byte for a stream and the whole time otherwise. With probability 0.1, by `priority` instead |
| `stable` | (failure share of the last 10 one-minute buckets, 0 if fewer than 20 calls; `priority`; id) |

### 6.2 Health and the breaker (`health`)

| Key | Holds |
|---|---|
| `huginn:route:{<route id>}` | hash: `ttfb_ms`, `total_ms` (moving averages, new = 0.8 × old + 0.2 × sample), `fails_in_row`, `state` (`closed`, `open`), `open_until`, `open_seconds` |
| `huginn:route:{<route id>}:b:<minute>` | hash: `ok`, `fail`. Life 11 minutes |
| `huginn:route:{<route id>}:probe` | string, `SET NX EX 30`: the one call let through an open breaker |

After each try one script updates the route's keys (the braces are a hash tag, so the three are in one slot): on success, the averages, `fails_in_row = 0`, and if the state was `open`, `closed` with `open_seconds = 30`. On failure, `fails_in_row += 1`; open if `fails_in_row >= 5`, or the present minute has at least 20 calls with more than half failed; opening sets `open_until = now + open_seconds` and doubles `open_seconds` for the next time, up to 600. A route is eligible when `state = closed`, or `now >= open_until` and this copy won `probe`.

Each gateway copy reads the health of every route with one pipeline every 2 seconds into memory (`health.View`); a call never waits for it. Opening raises `huginn.route.unhealthy` (`data: {"route","provider","model"}`), closing clears it.

## 7. Rules (`rules`)

```go
type Facts map[string]any     // "name","door","stream","has_tools","has_images","input_tokens","caller","user.role","user.groups","user.attr.<n>","key.id","tag.<n>"
func Match(r Rule, f Facts) bool
```

`eq`, `ne`: equal as JSON values. `in`, `not_in`: `value` is a list; a fact that is a list matches if any member is in it. `gt`, `lt`: numbers only. `exists`: `value` is `true` or `false`. A missing fact makes every condition false except `exists: false`. A type that does not fit the operator is false. `use_name` replaces the name for steps 6 onward; the answer's `model` is still the name the caller asked. The matched rule's id goes into the header `odin-rule` and the usage row.

`POST /huginn/v1/admin/rules/try` `{"name","door","stream","has_tools","has_images","input_tokens","caller","user":{"role","groups","attrs"},"key":"...","tags":{}}` answers `{"matched": "rul_..." or null, "then": {...}, "checked": [{"rule","matched","failed_condition": 0}]}`.

## 8. Guards (`guards`)

A guard applies when it is enabled, its stage fits, and `names` is empty or holds the name after rules.

**Pattern guard, input.** `TextParts` of the body; for each part run the guard's detectors (`odin/pkg/detect`). `flag`: record. `refuse`: `400 guard_refused` with `details: {"guard","detector"}`. `mask`: replace finds with `[<detector>]`, and `ReplaceText` builds the body that is sent on. Guards run in order of position; a later guard sees the text as masked by an earlier one.

**Pattern guard, output.** `hold`: read the whole answer into memory (at most 8 MB, else `502 upstream_error` with `details.reason = "answer_too_large"`), run the detectors on the text, then send it. For a stream held back, the caller receives the events at the end, with masks applied to the text of each event. `chunk`: a buffer of text per answer; of each new text keep back the last 64 characters; run the detectors on what is released together with the kept-back tail; `mask` rewrites the event's text; `refuse` writes the door's error event and stops. A find longer than 64 characters that straddles two events can be missed in `chunk`; the panel says so beside the choice.

**Model guard.** The gateway builds a call in the door `openai_chat` to the guard's name:

```json
{ "model": "<guard name>", "temperature": 0, "max_tokens": 100,
  "messages": [ { "role": "system", "content": "<the guard's instruction>\nAnswer with one JSON object and nothing else: {\"allow\": true or false, \"reason\": \"<one short word>\"}" },
                { "role": "user", "content": "<the text to judge>" } ] }
```

It runs through steps 9 to 14 with: the same caller (so the same ceilings), no rules, no guards, no cache, no trace of its own, and its cost added to the guarded call's `guard_credits`. The answer is read by finding the first `{` to the matching `}` and parsing it; `reason` is cut to 32 characters of `a-z0-9_`. Anything else is an error, decided by `on_error`. Time-out 15 seconds. On output with `chunk`, it runs each time `huginn.guards.chunk_chars` more characters have arrived, on all the text so far (at most the last 20,000 characters).

A guard that fired is listed in the usage event's trace part (`guards: [{"guard","action","detector" or "reason"}]`), never with the text.

`POST /huginn/v1/admin/guards/{id}/try` `{"text"}` answers `{"fired": true, "finds": [{"detector","count"}], "masked": "..."}`; for a model guard `{"allow","reason","credits"}`. The text is not stored or logged.

## 9. The response cache (`respcache`)

- Key: `huginn:resp:<scope>:<hex SHA-256>` of the catalogue-independent parts: name id after rules, the name's `weights_version` and the catalogue's guards hash, the door, whether a stream was asked, and the body in canonical form (object keys sorted, no white space, the fields `user` and `metadata` removed). `<scope>` is the user's id, the key's id when there is no user, or `shared`.
- Value: `{"status","content_type","body" (base64; for a stream the bytes exactly as they were sent),"usage","model","provider","credits"}`. At most 1 MB; larger answers are not stored. Life: the name's `cache_ttl_seconds`.
- A stream and a plain answer are stored apart, because the key holds the stream flag. A hit is written back as stored, with the present call's headers and `odin-cache: hit`.
- A hit skips steps 9 to 13 and is settled with `credits = 0`, `cached = 1`, `saved_credits` = the stored credits. It still passes rate limits, rules and input guards.
- Deleting a user: the meter removes `huginn:resp:<user id>:*` by scanning.

## 10. The catalog service's routes

All under `/huginn/v1/admin/`. Lists are not paged unless said (an installation has tens of each); `prices` and `routes` take `cursor` and `limit`. An object's fields are its table's columns, with these differences: a provider never shows `secret_sealed` and shows `"has_secret": true`; `doors`, `visible_to`, `names`, `options`, `when`, `then`, `config` are JSON values, not strings.

| Route | Request | Rules |
|---|---|---|
| `GET /drivers` | | `{"drivers":[{"name","doors","base_url":{"fixed": "..."} or {"free": true},"options":[{"name","label","type","required"}],"models":[{"upstream_model","doors","context_tokens","output_tokens","prices":{...}}]}]}` |
| `POST /providers` | `{"driver","name","base_url"?,"secret","options"?,"rpm"?,"tpm"?,"budget_credits"?,"budget_window"?}` | `base_url` must pass `netguard`; seals the secret (aad `huginn/provider/<id>`) |
| `PATCH /providers/{id}` | `version` and any field but `driver`; `secret` to replace | |
| `POST /providers/{id}/test` | `{"upstream_model"?}` | one call of at most 8 output tokens with the saved secret; `{"ok","status","duration_ms","code"}`. Its cost is settled against the installation's ceiling with the caller as the user |
| `POST /providers/{id}/models` | `{"models":["<upstream>"...]}` | a help for the panel: makes, in one `Exec`, a model (slug = the upstream name, limits from the driver's known list), a route and the list prices for each |
| `POST`, `PATCH`, `DELETE /models[/{id}]`, `/routes[/{id}]`, `/prices[/{id}]` | the columns | a price is never changed, only added with a new `valid_from`; `DELETE /prices/{id}` only while `valid_from` is in the future |
| `POST`, `PATCH`, `DELETE /names[/{id}]` | the columns and `"models":[{"model","priority","weight"}]` | |
| `POST`, `PATCH`, `DELETE /rules[/{id}]`, `POST /rules/order` `{"ids":[...]}` | | positions are rewritten as 10, 20, 30 in one `Exec` |
| `POST`, `PATCH`, `DELETE /guards[/{id}]`, `POST /guards/order` | | |
| `GET /health` | | `{"routes":[{"route","model","provider","state","open_until","ttfb_ms","total_ms","ok_10m","fail_10m"}]}` |

Every write: validate the whole catalogue as it would be (load, apply, `Validate`), write with the version bump, rebuild and publish the document, publish `odin.huginn.catalogue.changed` with `{"version","kind","id","by"}`. A `DELETE` of a provider with routes, a model with routes or in a name, or a name used by a rule or a guard answers `409 in_use` with `details.used_by: [{"kind","id"}]`.

## 11. The meter's routes and work

**`GET /huginn/v1/usage`** `?from=&to=&group_by=day,model&user=&group=&key=&name=&model=&provider=&tag.<n>=&tz=`: `{"rows":[{"day","model",...,"calls","credits","guard_credits","saved_credits","input_token","output_token",...}],"totals":{...},"behind_seconds": 0}`. `group_by` takes up to three of `day`, `hour`, `user`, `group`, `key`, `name`, `model`, `provider`, `door`, `status`, `tag.<n>`; at most 10,000 rows, else `400 invalid_request` asking for a narrower question. The range is at most 400 days. `behind_seconds` is the age of the oldest usage message not yet written.

**`GET /huginn/v1/usage/calls`**: the rows, with the same filters, `cursor`, `limit`.

**`GET /huginn/v1/usage/me`** (a user's token or a user's own key): `{"today":{"credits","calls"},"month":{...},"ceilings":[{"subject_kind","window","limit_credits","used_credits","resets_at"}]}`. `used_credits` is `settled + held` of the cell. With `group_by` (only `day` and `name`), `from` and `to`, it also answers `"rows"` as `GET /huginn/v1/usage` does, limited to the caller's own calls.

**Ceilings and limits**: `Ceiling` and `Limit` are their rows. `GET /huginn/v1/ceilings/state?subject_kind=&subject_id=`: `{"cells":[{"ceiling","window","start","settled","held","limit_credits"}]}`.

**Writing usage**: a consumer `huginn-meter-usage` on `odin.huginn.call.settled`, batches of one second or 1,000 rows, acknowledged after the insert (as Odin's record of events).

**The reaper** (one copy, lock `huginn:lock:reaper`, every 15 seconds): `release` every hold of `holds` whose score is past; for every member of `gws` whose heartbeat is older than 30 seconds, `release` every hold of its set and remove it. A released hold's call, if it later settles, is still counted (`settle` returns 2).

**The rebuild** (when `ready` is missing; one copy, lock `huginn:lock:rebuild`): raise `huginn.meter.rebuilding`; wait until the usage consumer has no message older than 5 seconds waiting; for every ceiling and provider budget and every present window, `SELECT sum(credits + guard_credits)` from `huginn.usage FINAL` for that subject and window, and write `settled` (with `held = 0`); set `ready`; clear the alert. While ClickHouse is down the rebuild waits and calls stay refused; the panel says so.

**The daily comparison** (03:00 in the meter's time zone): the same sums compared with each cell; a difference is written into the cell and published as `odin.huginn.meter.corrected` with `{"cell","was","is"}`.

**Deleted subjects**: the consumers of `30-huginn.md` section 13.

## 12. Jobs and files

A driver may also implement:

```go
type JobDriver interface {
    JobKinds() []string                                    // for example "batch", "video", "transcription"
    JobStart(ctx context.Context, kind string, body []byte, t Target) (upstreamID string, err error)
    JobPoll(ctx context.Context, upstreamID string, t Target) (state string, result io.ReadCloser, mediaType string, u Usage, err error)
    JobCancel(ctx context.Context, upstreamID string, t Target) error
}
```

| Route | Request | Answer |
|---|---|---|
| `POST /huginn/v1/jobs` | `{"name","kind","body":{...}}` (scope `huginn.jobs.write`, or a user's token) | `202 Job`. Steps 1 to 10 of the path as for a call, with the candidates limited to drivers that have the kind; no retry on another candidate after `JobStart` succeeded |
| `GET /huginn/v1/jobs`, `GET .../{id}` | | `Job`: `{"id","name","kind","state","model","provider","result_file","error_code","credits","created_at","finished_at","expires_at"}`. A caller sees its own; `huginn.jobs.read` sees all |
| `DELETE /huginn/v1/jobs/{id}` | | `204` |
| `POST /huginn/v1/files` | `{"purpose","media_type","bytes"}` | `201 {"file": File, "upload": {"url","method":"PUT","headers":{...},"expires_at"}}`; the address is signed for 15 minutes; at most `huginn.files.max_mb` (default 512) |
| `POST /huginn/v1/files/{id}/complete` | | `File` with `state = ready`; the service reads the object's size and refuses a mismatch |
| `GET /huginn/v1/files/{id}`, `GET .../content`, `DELETE` | | `content` answers `{"url","expires_at"}` (5 minutes) |

**Polling** (`jobs/poll.go`; one copy per job by an optimistic claim: `UPDATE huginn_job SET next_poll_at = ? WHERE id = ? AND next_poll_at = ?`): the wait is 5 seconds doubling to 300. On an end state: store the result as a file owned by the job's caller, `settle` the hold with the real usage, write the usage row with `job` set, publish `odin.huginn.job.finished` `{"job","state"}`. A job past `expires_at` (default 7 days) becomes `expired` and its hold is released. The jobs service renews its holds every 2 minutes and registers in `gws` like a gateway copy.

A timer removes files past `expires_at` and files of deleted users.

## 13. Tasks

Each card follows `01-engineering.md` section 9. Cards that list only tests follow the full form: the files are those of section 1 named after the sections under "Read", and "Do" is to build those sections in the order written.

### G.1 Skeleton and tables
- **Needs:** H.0, O.1, O.3.
- **Read:** this file sections 1, 2; `30-huginn.md` sections 3, 14.
- **Tests:** `TestMigrate_TwiceIsSame`; `TestMigrate_ClickHouseTwice` (integration); `TestSettings_MatchSpec`; `TestEveryWriteBumpsCatalogueVersion` (added to as G.2 adds writes).

### G.2 The catalog service
- **Needs:** G.1, O.4 (`netguard`).
- **Read:** `30-huginn.md` sections 5.1, 5.2, 11.1; this file sections 3, 10 (not rules, guards, `health`, `test`).
- **Tests:** one per route; `TestValidate_<rule>` for each rule of section 3; `TestInUse_<kind>`; `TestSecret_NeverReturned`; `TestPublish_ReachesReaderWithin2s` (integration); `TestPublish_InvalidKeepsOld`; `TestPrices_NewestNotInFuture`; `TestDocument_Over64KBIsCompressed`; `TestStaleVersion`.

### G.3 The driver interface and `openai`
- **Needs:** G.1.
- **Read:** this file section 4; the provider's documentation.
- **Files:** `driver/*`, `driver/openai/*`, `driver/fake/*`.
- **Tests:** `TestBuild_BodyUnchangedButModel` (byte comparison); `TestBuild_DropsOdinHeadersAndCallerCredential`; `TestRead_Plain_Usage`; `TestRead_Stream_Usage`; `TestRead_Stream_UsageEventDroppedWhenNotAsked`; `TestRead_NoUsage_Estimated`; `TestModelNameReplaced_OtherBytesKept`; `TestClassify_<each row of 6.4>`; `TestErrorBody_Shape_<door>`; `TestTextParts_RoundTrip_<door>`; `TestEstimate_<door>`.
- **Stop if:** the documentation cannot be reached, or a field's meaning is unclear.

### G.4 The drivers `anthropic`, `gemini`, `minimax`, and `xlate`
- **Needs:** G.3.
- **Tests:** the tests of G.3 per driver; `TestFromChat_<driver>` and `TestMessagesToChat`: table tests over `testdata/` pairs covering text, system text, a picture, a tool call and its result, each stop reason, usage, a stream; `TestTranslation_UnsupportedFeatureRefused`.
- **Stop if:** the same as G.3.

### G.5 Cells, holds and the scripts
- **Needs:** G.1.
- **Read:** `30-huginn.md` section 7; this file section 5.
- **Tests:** unit tests of each script's branches against the real cache (integration); `TestProperty_NoCellPassesItsLimit` (integration: 8 goroutines as gateway copies, 2,000 random operations of reserve, adjust, settle, release; at every step `settled + held <= limit + (top-up step × calls in flight)`, and at the end `held = 0`); `TestReserve_RefusedChangesNothing`; `TestSettle_AfterRelease_StillCounts`; `TestReadyMissing_Refuses`; `TestCells_WindowsInTimezone` (a day, a week from Monday, a month, across a daylight-saving change); `TestKeys_ShareOneSlot`.
- **Stop if:** a path would run a call without a hold.

### G.6 The gateway's path with `priority`
- **Needs:** G.2, G.3, G.5.
- **Read:** `30-huginn.md` section 6; this file section 6.
- **Tests:** `TestCall_EndToEnd_<door>` against `fake` (integration); `TestCall_Stream_FlushesEachEvent`; `TestCall_CacheStopped_503` (integration); `TestCall_RetryThenNextCandidate`; `TestCall_NoRetryAfterFirstByte`; `TestCall_ProviderRefusal_ReturnedAsIs`; `TestCall_AllFailed_502_504`; `TestCall_TopUp_RefusedEndsStream`; `TestCall_CallerGone_SettlesWhatWasProduced`; `TestCall_SettlesExactlyOnce` (every exit path); `TestName_NotVisible_404SameAsMissing`; `TestThreeCallers`; `TestHeaders_Answer`; `TestBodyTooLarge`; `TestQueueDown_BuffersThenRefuses` (integration); `TestNoTableReadOnThePath` (the gateway runs with no rqlite address).

### G.7 Health, the breaker, the other policies
- **Needs:** G.6.
- **Read:** `30-huginn.md` sections 6.3, 6.4; this file sections 6.1, 6.2.
- **Tests:** `TestPolicy_<each>_Order` with fixed numbers, at both levels; `TestSplit_ShareWithinBound` (10,000 simulated calls of random cost over weights 70/20/10: each share within one largest call of its weight); `TestSplit_NewEpochOnWeightChange`; `TestFastest_UnmeasuredFirst_OneInTenByPriority` (seeded); `TestStable_Under20CallsIsZero`; `TestBreaker_OpensAfter5`; `TestBreaker_OpensOnHalfOf20`; `TestBreaker_OneProbe_ClosesOrDoubles`; `TestBreaker_MaxTenMinutes`; `TestAlerts_RouteAndModel`.

### G.8 The meter service
- **Needs:** G.5, G.6, O.4.
- **Read:** `30-huginn.md` sections 7.5, 7.6, 11.2; this file section 11.
- **Tests:** `TestUsage_EventTwice_OneRow` (integration); `TestReaper_DeadGatewayWithinAMinute` (integration); `TestReaper_ExpiredHold`; `TestRebuild_RefusesUntilCellsEqualSums` (integration); `TestRebuild_WaitsWhileClickHouseDown` (integration); `TestCompare_Corrects`; one test per route; `TestUsage_GroupBy_<each>`; `TestUsageMe_OnlyOwn`; `TestDeletedUser_Cleanup`.

### G.9 Rate limits and ceiling alerts
- **Needs:** G.6.
- **Tests:** `TestRate_Rpm`, `_Tpm`, `_Concurrent`; `TestRate_DefaultsForUserAndKey`; `TestRate_ConcurrentHealsAfterCrash`; `TestRate_RetryAfter`; `TestWarn_OncePerWindow`; `TestReached_OncePerWindow`.

### G.10 Rules
- **Needs:** G.6.
- **Read:** `30-huginn.md` section 8; this file section 7.
- **Tests:** `TestMatch_<field>` and `TestMatch_<operator>` for each; `TestFirstMatchWins`; `TestMissingFieldIsFalse_ExceptExists`; `TestUseName_NotRuledAgain`; `TestRefuse_403`; `TestTry_ShowsFailedCondition`; `TestAnswerKeepsAskedName`.

### G.11 Per-call wishes and tags
- **Needs:** G.7.
- **Tests:** `TestWish_WithoutRight_403`; one per header; `TestAnyModel_NeedsSecondScope`; `TestTags_Max8_ValueMax64`; `TestTraceHeaders_NeverReachProvider`; `TestInvalidTraceHeaderIgnored`.

### G.12 Pattern guards
- **Needs:** G.6; `odin/pkg/detect`.
- **Read:** `30-huginn.md` sections 9.1, 9.3; this file section 8.
- **Tests:** per detector `TestDetect_<name>_Finds` and `_NearMisses` (in `odin`); `TestInput_Mask_BodySentIsMasked`; `TestInput_Refuse`; `TestOutput_Hold`; `TestOutput_Chunk_FindAcrossTwoEvents`; `TestOutput_Chunk_RefuseEndsStream`; `TestFoundTextNowhere` (log, event, error, trace); `TestGuardOrder_LaterSeesMasked`; `TestGuardNames_Filter`.

### G.13 Model guards
- **Needs:** G.12.
- **Tests:** `TestModelGuard_Allow`, `_Refuse`, `_Flag`; `TestModelGuard_CostReservedAndInGuardCredits`; `TestModelGuard_OnError_<allow|refuse>`; `TestModelGuard_UnreadableAnswer`; `TestModelGuard_RunsNoGuardNoCacheNoRule`; `TestModelGuard_Chunk_EveryNChars`.

### G.14 The response cache
- **Needs:** G.6.
- **Tests:** `TestHit_CostsNothing_RecordsSaved`; `TestScopeUser_NeverServesAnother`; `TestScopeShared`; `TestStreamAndPlainApart`; `TestCanonical_KeyOrderAndIgnoredFields`; `TestChangedName_Misses`; `TestNotCached_<each case of section 10 point 4>`; `TestOver1MB_NotStored`; `TestDeletedUser_EntriesGone`; `TestContentNeverLogged`.

### G.15 Jobs and files
- **Needs:** G.6, O.4 (the object store).
- **Tests:** `TestJob_<each end state>_SettlesOnce`; `TestJob_Cancel_ReleasesHold`; `TestJob_Expired`; `TestJob_PollBackoff`; `TestJob_TwoCopies_OnePolls` (integration); `TestFile_UploadDirect_Complete` (integration); `TestFile_OnlyOwner`; `TestFile_Removed_AfterKeepDays_AndWithOwner`.

### G.16 The failure table
- **Needs:** all above.
- **Do:** one integration test per row of `30-huginn.md` section 15.

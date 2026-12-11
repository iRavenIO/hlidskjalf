# Odin specification, 41: Saga, the build file

`40-saga.md` says what Saga is and why. This file says exactly what to build: files, tables in both stores, the record on the queue, each algorithm, every route's request and answer, and the tasks as cards.

Read `00-foundations.md`, `01-engineering.md` and `40-saga.md` first. Where this file and `40-saga.md` differ, stop and ask.

## 1. Files

```
saga/
  cmd/saga/main.go
  settings.go
  internal/
    app/app.go
    domain/         ids.go, span.go (the record and its validation), level.go, filter.go (the filter language of section 6.1), score.go, prompt.go
    chq/            every ClickHouse statement, one function each; filter.go turns a Filter into SQL with bound values
    store/          rqlite: mask.go, view.go, alert_rule.go, score_config.go, review.go, dataset.go, experiment.go, judge.go, prompt.go, export.go
    ingest/         routes.go, consume.go (the queue to ClickHouse), spans.go, scores.go, media.go, otlp/ (decode.go, mapping.go)
    content/        cut.go, mask.go
    query/          routes.go, traces.go, sessions.go, users.go, search.go, views.go, live.go, overview.go, export.go,
                    masks.go, alert_rules.go, alerts_run.go, share.go, media.go, prompts_read.go
    evals/          routes.go, score_configs.go, review.go, datasets.go, experiments.go, run.go, judges.go, judge_run.go, prompts.go, huginn.go (the client of Huginn's doors)
    retention/      media.go, user.go
  migrations/0001_init.sql
  migrations/clickhouse/0001_init.sql, 0002_users.sql
  dashboards/*.json, grafana/provisioning/*.yaml
  openapi.yaml
```

Task S.4 is built in the repository `huginn`, in `internal/gateway/trace.go` and `internal/gateway/media.go`.

## 2. ClickHouse

```sql
CREATE TABLE saga.span (
  tenant String, trace String, span String, parent String, session String,
  kind LowCardinality(String), name String, source LowCardinality(String),
  at DateTime64(3,'UTC'), ms UInt32, first_ms UInt32, status LowCardinality(String), code LowCardinality(String),
  user String, groups Array(String), key String, client String, caller LowCardinality(String),
  model_name LowCardinality(String), model LowCardinality(String), provider LowCardinality(String), route String,
  door LowCardinality(String), rule String, policy LowCardinality(String), cached UInt8, stream UInt8,
  tries String, guards String, prompt_name String, prompt_version UInt32,
  input_token UInt64, cached_input_token UInt64, cache_write_token UInt64, output_token UInt64, reasoning_token UInt64,
  image UInt32, audio_second Float32, video_second Float32, character UInt64, request UInt32,
  credits UInt64, guard_credits UInt64,
  tags Map(String,String), meta Map(String,String),
  input String TTL toDateTime(content_until), output String TTL toDateTime(content_until),
  media Array(String) TTL toDateTime(content_until), cut Array(String),
  level LowCardinality(String), written_at DateTime64(3,'UTC'), content_until DateTime, row_until DateTime,
  INDEX ix_in lower(input) TYPE tokenbf_v1(32768, 3, 0) GRANULARITY 4,
  INDEX ix_out lower(output) TYPE tokenbf_v1(32768, 3, 0) GRANULARITY 4
) ENGINE = ReplacingMergeTree(written_at) PARTITION BY toYYYYMM(at) ORDER BY (trace, span) TTL row_until;

CREATE VIEW saga.span_facts AS SELECT * EXCEPT (input, output, media) FROM saga.span;

CREATE TABLE saga.trace (
  tenant String, trace String, first_at DateTime64(3,'UTC'), last_at DateTime64(3,'UTC'), root_name String, root_kind LowCardinality(String),
  user String, session String, spans UInt32, calls UInt32, errors UInt32, ms UInt32,
  input_token UInt64, output_token UInt64, credits UInt64,
  names Array(String), models Array(String), providers Array(String), tags Map(String,String),
  written_at DateTime64(3,'UTC'), row_until DateTime,
  INDEX ix_first first_at TYPE minmax GRANULARITY 1
) ENGINE = ReplacingMergeTree(written_at) ORDER BY trace TTL row_until;

CREATE TABLE saga.score (
  tenant String, id String, trace String, span String, config String, name LowCardinality(String),
  value_number Float64, value_text String, source LowCardinality(String), author String, judge String, comment String,
  at DateTime64(3,'UTC'), removed UInt8
) ENGINE = ReplacingMergeTree(at) ORDER BY (trace, id);

CREATE TABLE saga.media (sha String, type LowCardinality(String), bytes UInt64, until DateTime)
  ENGINE = ReplacingMergeTree ORDER BY (sha, until);

CREATE TABLE saga.dataset_item (
  tenant String, dataset String, item String, version UInt32, input String, expected String, meta String,
  from_trace String, from_span String, added_at DateTime64(3,'UTC'), removed_at Nullable(DateTime64(3,'UTC'))
) ENGINE = ReplacingMergeTree(version) ORDER BY (dataset, item);

CREATE TABLE saga.experiment_row (
  tenant String, experiment String, item String, trace String, output String, ms UInt32, credits UInt64, error String, at DateTime64(3,'UTC')
) ENGINE = ReplacingMergeTree(at) ORDER BY (experiment, item);
```

Rules that follow from this form:

- A span sent again must carry the same `at`; it then replaces the earlier row. Reads of one trace use `FINAL`.
- **`saga.trace` is written by the ingest service**, not by a materialised view (a view would count a repeated message twice). After each batch of spans, for the distinct traces of the batch: `INSERT INTO saga.trace SELECT ... FROM saga.span FINAL WHERE trace IN (...) GROUP BY trace`.
- The token index serves whole words in lower case. The builder checks the index type against the ClickHouse release in `dev/compose.yaml` and stops if it is not offered.
- `content_until = at + saga.keep.content_days`, `row_until = at + saga.keep.facts_days`, both set when the row is written. Changing a setting changes new rows only.
- `saga.media` gets one row per reference with the span's `content_until`.

`0002_users.sql` makes the read-only user for Grafana (name `odin_grafana`; its password is the secret setting `saga.grafana.clickhouse_password`, made by the migration runner the first time and saved through the config service) with `GRANT SELECT` on `saga.span_facts`, `saga.trace`, `huginn.usage`, `odin.event`, and on the columns of `saga.score` except `comment`. Nothing on `saga.span`.

## 3. Tables in rqlite

Every table is `STRICT` with `tenant_id`, `created_at`, `updated_at`, and `version` where it is changed with `PATCH`.

```sql
CREATE TABLE saga_mask (id TEXT PRIMARY KEY, position INTEGER NOT NULL UNIQUE, detector TEXT NOT NULL, config TEXT NOT NULL DEFAULT '{}', enabled INTEGER NOT NULL DEFAULT 1) STRICT;
CREATE TABLE saga_view (id TEXT PRIMARY KEY, name TEXT NOT NULL, owner TEXT NOT NULL, shared INTEGER NOT NULL DEFAULT 0, page TEXT NOT NULL, filter TEXT NOT NULL) STRICT;
CREATE TABLE saga_alert_rule (id TEXT PRIMARY KEY, title TEXT NOT NULL, measure TEXT NOT NULL, filter TEXT NOT NULL DEFAULT '{}', window_minutes INTEGER NOT NULL,
  op TEXT NOT NULL CHECK (op IN ('above','below')), threshold REAL NOT NULL, severity TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1, firing INTEGER NOT NULL DEFAULT 0) STRICT;
CREATE TABLE saga_score_config (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, type TEXT NOT NULL CHECK (type IN ('number','category','boolean')),
  min REAL, max REAL, categories TEXT NOT NULL DEFAULT '[]', description TEXT NOT NULL DEFAULT '') STRICT;
CREATE TABLE saga_review_queue (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, configs TEXT NOT NULL, filter TEXT NOT NULL DEFAULT '{}', sample_percent INTEGER NOT NULL DEFAULT 100, position INTEGER NOT NULL DEFAULT 0, enabled INTEGER NOT NULL DEFAULT 1) STRICT;
CREATE TABLE saga_review_item (id TEXT PRIMARY KEY, queue TEXT NOT NULL, trace TEXT NOT NULL, span TEXT NOT NULL DEFAULT '',
  state TEXT NOT NULL CHECK (state IN ('open','done','skipped')), assignee TEXT, claimed_at INTEGER, done_by TEXT, done_at INTEGER, UNIQUE (queue, trace, span)) STRICT;
CREATE INDEX saga_review_item_open ON saga_review_item (queue, state, id);
CREATE TABLE saga_dataset (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, description TEXT NOT NULL DEFAULT '', item_version INTEGER NOT NULL DEFAULT 0, items INTEGER NOT NULL DEFAULT 0) STRICT;
CREATE TABLE saga_experiment (id TEXT PRIMARY KEY, name TEXT NOT NULL, dataset TEXT NOT NULL, dataset_version INTEGER NOT NULL, target TEXT NOT NULL, settings TEXT NOT NULL DEFAULT '{}',
  judges TEXT NOT NULL DEFAULT '[]', state TEXT NOT NULL CHECK (state IN ('queued','running','stopped','finished','failed')), total INTEGER NOT NULL DEFAULT 0, done INTEGER NOT NULL DEFAULT 0, failed INTEGER NOT NULL DEFAULT 0, made_by TEXT NOT NULL) STRICT;
CREATE TABLE saga_judge (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, model_name TEXT NOT NULL, instruction TEXT NOT NULL, config TEXT NOT NULL, filter TEXT NOT NULL DEFAULT '{}',
  sample_percent INTEGER NOT NULL DEFAULT 100, enabled INTEGER NOT NULL DEFAULT 0, paused_until INTEGER) STRICT;
CREATE TABLE saga_prompt (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, kind TEXT NOT NULL CHECK (kind IN ('text','chat'))) STRICT;
CREATE TABLE saga_prompt_version (prompt TEXT NOT NULL, version INTEGER NOT NULL, body TEXT NOT NULL, variables TEXT NOT NULL, config TEXT NOT NULL DEFAULT '{}', note TEXT NOT NULL DEFAULT '', made_by TEXT NOT NULL, made_at INTEGER NOT NULL, PRIMARY KEY (prompt, version)) STRICT;
CREATE TABLE saga_prompt_label (prompt TEXT NOT NULL, label TEXT NOT NULL, version INTEGER NOT NULL, PRIMARY KEY (prompt, label)) STRICT;
CREATE TABLE saga_export (id TEXT PRIMARY KEY, made_by TEXT NOT NULL, filter TEXT NOT NULL, format TEXT NOT NULL, with_content INTEGER NOT NULL, state TEXT NOT NULL, rows INTEGER NOT NULL DEFAULT 0, expires_at INTEGER NOT NULL) STRICT;
```

## 4. Capture

### 4.1 The record

The `data` of `odin.cmd.saga.trace`, and each span of `POST /saga/v1/spans`, is one `domain.Span`: the fields of `40-saga.md` sections 5.2 and 5.3 under the column names of section 2. `usage` is an object of the unit columns. `input` and `output` are strings (a JSON body is kept as its text). `media` is a list of references.

Validation (`400 span_invalid` with `details: {"index","field","rule"}`; from the queue, a bad record is dropped and counted):

| Field | Rule |
|---|---|
| `trace`, `span` | 1 to 64 of `A-Z a-z 0-9 . _ : -`; `span` differs from `parent` |
| `kind` | from a program: one of the six of section 5.3; `call` only from Huginn |
| `name` | 1 to 200 characters |
| `at` | not more than 5 minutes in the future, not older than `saga.keep.facts_days` |
| `ms` | 0 to 86,400,000 |
| `status` | `ok` or `error` |
| `tags`, `meta` | at most 16 pairs each; a name 1 to 32 of `a-z0-9_`, a value at most 256 characters |
| `media` | at most 16; each a well-formed reference whose object exists |

### 4.2 The level (`domain.Level`)

```go
func Level(base string, perName map[string]string, name string, header string) string // "content", "facts" or "off"
```

Start from `saga.capture`; if `saga.capture.names` has the name, take that; the header `odin-trace` may lower it (`content` > `facts` > `off`), never raise it. A span from a program has no name and no header: the base level. The gateway uses it to decide what to send; the ingest service applies it again and empties `input`, `output` and `media` at `facts`, so that a mistake upstream cannot store content.

### 4.3 One way in

`POST /saga/v1/spans` and the OTLP route validate, set `user` and `key` from the caller, and publish each span on the stream `TRACE` (subject `odin.cmd.saga.trace`, dedupe id `<trace>:<span>`). They answer `202 {"accepted": n}`. So there is one writer.

**The writer** (`ingest/consume.go`; consumer `saga-ingest`, any number of copies): for each record: validate; level; cut each side at `saga.content.max_kb` at a rune boundary, adding `input` or `output` to `cut`; run the masks in order of position on both sides (`odin/pkg/detect`); set `written_at`, `content_until`, `row_until`. Batches of one second or 2,000 rows: insert into `saga.span`, then `saga.media`, then the `saga.trace` statement of section 2, then publish each row's facts on the plain subject `odin.live.saga.spans` (not kept by any stream; add `PublishPlain` and `SubscribePlain` to the shared `queue` package if it lacks them), then acknowledge. A failed insert acknowledges nothing.

A timer raises `saga.ingest.behind` when the consumer's oldest waiting message is older than 5 minutes, and `saga.ingest.dropped` when the stream reports messages removed by age.

### 4.4 The OpenTelemetry route

`POST /saga/v1/otlp/v1/traces`, `Content-Type: application/x-protobuf` or `application/json`, optionally gzip; at most 4 MB. Decoded with `go.opentelemetry.io/proto/otlp`. Answer: the protocol's `ExportTraceServiceResponse`, with `partial_success` naming how many spans were refused.

Mapping, in `otlp/mapping.go`: trace and span ids as lower-case hex; `at` and `ms` from the start and end times; `status` from the span's status code; `kind = call` is never set (a span that carries a model's name is `kind = custom` with the model columns filled); `session` from `session.id`; the attributes of the generative-AI semantic conventions go to `model_name`, `provider`, the token columns, `input` and `output`; every other attribute goes to `meta` (the first 16, by name). The exact attribute names are taken from the OpenTelemetry semantic conventions as published on the day of the build; their address and version are written at the top of the file. A builder who cannot reach them stops and asks.

### 4.5 In Huginn's gateway (task S.4)

After settlement, in a goroutine with a time-out of 30 seconds, never on the call's path:

1. `Level(...)`. `off`: nothing. `facts`: the record without `input`, `output`, `media`.
2. `content`: `input` is the body as it arrived, `output` the bytes sent (the events of a stream joined as they were sent), each at most `saga.content.max_kb` after lifting.
3. **Lifting** (`media.go`), in a JSON text: walk every string value; one that begins `data:<type>;base64,` with a kept type is decoded, hashed, stored and replaced by `odin-media://<sha256>/<type>`. A binary answer: the whole body. A multipart request: each file part; the content becomes a JSON object of the form's fields. A streamed sound: the decoded pieces joined (for types that can be joined byte after byte; otherwise the pieces are kept as separate files, up to 16).
4. **Storing**: `HEAD <tenant>/saga/media/<sha256>`; if absent, `PUT` with the type. A file over `saga.media.max_mb`, a type outside the list, the seventeenth file, or a store that does not answer: the value is replaced by `"[media not kept]"` and `media:<reason>` is added to `cut`.
5. Publish the record. If the publish fails, add one to `huginn_trace_dropped_total` and stop.

The gateway reads `saga.capture`, `saga.capture.names`, `saga.content.max_kb` and `saga.media.max_mb` from Saga's published settings entry (read only; a published entry may be read by another product, `00-foundations.md` section 8).

## 5. Media routes

**`POST /saga/v1/media`** `{"sha256","type","bytes"}` → `{"reference","upload": null}` if the object exists, else `{"reference","upload":{"url","method":"PUT","headers":{"content-type","x-amz-checksum-sha256"},"expires_at"}}` (10 minutes). `415 media_type_refused`, `413 media_too_large`. The checksum header makes the store refuse bytes that do not match the name.

**`GET /saga/v1/media/{sha256}`** (`saga.content.read`): `404` unless `saga.media` has the hash. Streams the object; honours `Range` (answers `206` with `Content-Range`); headers: the stored type, `X-Content-Type-Options: nosniff`, `Content-Security-Policy: sandbox; default-src 'none'`, `Content-Disposition: inline`, `Cache-Control: private, no-store`.

**`POST /saga/v1/media/{sha256}/ticket`** (`saga.content.read`) → `{"url": "/saga/v1/media/<sha256>?t=<ticket>", "expires_at"}`. A page's picture, sound or film element cannot send a token, so it is given this address. The ticket is 32 random bytes; `saga:ticket:<hex SHA-256>` = the file's hash, for 5 minutes. `GET /saga/v1/media/{sha256}?t=` accepts a live ticket of that hash in place of a credential; it is not used up, so that the player's range requests all pass.

## 6. Reading

### 6.1 The filter

One `domain.Filter` serves lists, search, the live page, saved views, exports, alert rules, review queues and judges:

```json
{ "from": "...", "to": "...", "user": "usr_...", "session": "...", "name": ["..."], "model": ["..."], "provider": ["..."],
  "status": "ok", "kind": "call", "tags": {"env": "prod"}, "min_credits": 0, "max_credits": 0, "min_ms": 0, "max_ms": 0,
  "score": {"name": "quality", "op": "below", "value": 0.5}, "q": "" }
```

In a query string the same names are used, lists as repeated parameters, `tags` as `tag.<name>=`, `score` as `score.<name>.below=`. `chq.Where(f)` builds the SQL with bound values only; no value is ever placed in the statement's text. The default range is the last 24 hours; the longest is `saga.keep.facts_days`.

### 6.2 Routes of the query service

| Route | Answer |
|---|---|
| `GET /saga/v1/traces?<filter>&cursor=&limit=` | `{"traces":[{"trace","first_at","last_at","root_name","root_kind","user","session","spans","calls","errors","ms","input_token","output_token","credits","names","models","tags","scores":[{"name","value"}]}],"next_cursor"}` from `saga.trace FINAL`, newest first |
| `GET /saga/v1/traces/{id}` | `{"trace": {...as above}, "spans":[Span], "scores":[Score], "content": true or false}`. `Span` is every fact column; with `saga.content.read` also `input`, `output`, `media`, `cut`. Without it those four fields are absent, not empty. At most 2,000 spans; more sets `"truncated": true`. `404 trace_not_found` |
| `GET /saga/v1/sessions?<filter>`, `GET /saga/v1/sessions/{id}` | `{"sessions":[{"session","user","first_at","last_at","traces","credits"}]}`; one: the session and its traces in order of time |
| `GET /saga/v1/users?<filter>`, `GET /saga/v1/users/{id}` | `{"users":[{"user","traces","credits","last_at","scores":[{"name","average","count"}]}]}` |
| `GET /saga/v1/search?q=&<filter>` | as the list of traces, each with `"hits":[{"span","side","snippet"}]`. `q` is split into words (lower case, letters and digits); every word must be in `input` or `output` of one span (`hasToken(lower(input), ?)`). A snippet is 80 characters around the first word. `409 content_not_kept` when the base level is `facts` and no name has `content` |
| `GET /saga/v1/overview?from=&to=&step=` | `{"series":[{"t","calls","credits","errors","p50_ms","p95_ms","first_p95_ms"}],"totals":{...},"top":{"names":[...],"models":[...],"users":[...]}}`; `step` is `minute`, `hour` or `day`, chosen by the service when absent so that there are at most 200 points |
| `GET`, `POST`, `DELETE /saga/v1/views[/{id}]` | `{"id","name","page","filter","shared","owner"}`. A caller lists their own and the shared ones; only the owner deletes |
| `GET /saga/v1/live?<filter>` | `text/event-stream`. Each event `span` is the facts of one span that passes the filter (checked in memory by `domain.Filter.Match`); a comment line every 15 seconds keeps the connection; at most 50 events a second, the rest counted in an event `skipped`. The service holds one `SubscribePlain` and fans out to its open streams |
| `POST /saga/v1/export` `{"filter","format":"jsonl" or "csv","content": false}` | `202 {"id","state"}`. `content: true` needs `saga.content.read` too. A background worker (claimed like a job of `31-huginn-build.md` section 12) streams the rows to `<tenant>/saga/export/<id>`, at most 1,000,000 spans. `GET /saga/v1/export/{id}`: `{"state","rows","download":{"url","expires_at"}}` (15 minutes). The file is removed after 24 hours. Publishes `odin.saga.export.made` |
| `GET`, `POST`, `PATCH`, `DELETE /saga/v1/masks[/{id}]`, `POST /saga/v1/masks/try` `{"text"}` | the mask; `try` answers the masked text and is not stored. At most 50 |
| `GET`, `POST`, `PATCH`, `DELETE /saga/v1/alert-rules[/{id}]` | the rule |

### 6.3 Alert rules

One copy (lock `saga:lock:rules`), every minute, for each enabled rule: compute the measure over the last `window_minutes` from `saga.span FINAL` with the rule's filter and `kind = 'call'`:

| Measure | Value |
|---|---|
| `error_rate` | `countIf(status = 'error') / count()`; no rows: no value |
| `latency_p95`, `first_byte_p95` | `quantile(0.95)(ms)`, `quantile(0.95)(first_ms)` |
| `cost_per_hour` | `sum(credits + guard_credits) × 60 / window_minutes` |
| `calls_per_minute` | `count() / window_minutes` |
| `score_average` | `avg(value_number)` of `saga.score FINAL` for the config, over the window |

If the comparison holds and `firing = 0`: set `firing = 1`, publish `odin.saga.alert.raised` with `key = "saga.rule.<id>"`, the rule's severity and `data: {"rule","value","threshold"}`. If it does not hold (or there is no value) and `firing = 1`: clear.

### 6.4 Share links

`POST /saga/v1/traces/{id}/share` `{"hours"?}` → `{"url": "<base>/saga/shared/<token>", "expires_at"}`. The token is 32 random bytes in base64url. `saga:share:<hex SHA-256>` = `{"trace","content": <whether the maker holds saga.content.read>,"expires_at"}`, with that life; `saga:share_of:<trace>` = the hash, so that `DELETE` finds it. `GET /saga/shared/{token}` answers the body of `GET /saga/v1/traces/{id}` with `user`, `key`, `groups`, `client` and score authors removed from every span and score. `GET /saga/shared/{token}/media/{sha256}` serves a file only if that trace refers to it. An unknown or ended token: `404 trace_not_found`. Both public routes are limited to 60 requests a minute per network address.

### 6.5 Prompts for programs

`GET /saga/v1/prompts/{name}?label=production` or `?version=3` → `{"name","kind","version","label","body","variables","config"}` with `Cache-Control: private, max-age=60`. Read from `saga:prompt:<name>:<label>` (or `saga:prompt:<name>:v<n>`); on a miss, from rqlite at level `None`, then written to the cache. The evals service rewrites the entries of a prompt on every change and all of them every 60 seconds (one copy). `404 prompt_not_found`.

## 7. Scores and review

`Score`: `{"id","trace","span","config","name","value","source","author","judge","comment","at"}`; `value` is a number, a category's text, or a boolean.

**`POST /saga/v1/scores`** `{"scores":[{"trace","span"?,"config"? or "name","value","comment"?}]}` → `201 {"ids":[...]}`. With a config: the value must fit it (`400 invalid_request` naming the index). Without: `name` (1 to 60 characters) and a number. The source is `api` for an installation key, `user` for a user's token or own key (the trace must be that user's: one `SELECT` on `saga.trace`), `review` when a member calls with `saga.scores.write`. Written straight to `saga.score` (a score's id makes a repeat harmless).

`DELETE /saga/v1/scores/{id}?trace=` (`saga.scores.write`): writes the row again with `removed = 1`; reads skip removed rows.

`GET`, `POST`, `PATCH`, `DELETE /saga/v1/score-configs[/{id}]`. A config with scores cannot change its type.

**Review queues.** `GET`, `POST`, `PATCH`, `DELETE /saga/v1/review-queues[/{id}]`.
- **Filling** (one copy, every minute, per enabled queue): traces of `saga.trace` with `written_at` after the queue's `position` and older than 3 minutes, passing the filter, kept when `cityHash64(trace) % 100 < sample_percent`; inserted as `open` items (`INSERT OR IGNORE`); `position` moves on.
- `POST /saga/v1/review-queues/{id}/items` `{"trace","span"?}` adds one by hand.
- **`POST /saga/v1/review-queues/{id}/next`** → the item with the trace's body, or `204` when none is open. Claim in one statement: `UPDATE saga_review_item SET assignee = ?, claimed_at = ? WHERE id = (SELECT id FROM saga_review_item WHERE queue = ? AND state = 'open' AND (assignee IS NULL OR assignee = ? OR claimed_at < ?) ORDER BY id LIMIT 1) RETURNING id`. A claim lapses after 15 minutes.
- `POST .../items/{id}/done` `{"scores":[...]}` writes the scores with the source `review` and closes the item; `POST .../items/{id}/skip`.

Needs `saga.content.read` and `saga.scores.write`.

## 8. Prompts (panel)

Under `/saga/v1/admin/prompts`: `GET` (list with each label's version); `POST` `{"name","kind"}`; `GET /{name}` (all versions); `POST /{name}/versions` `{"body","config"?,"note"?}` → the version: the number is `max + 1` taken in the same statement (`INSERT ... SELECT COALESCE(MAX(version),0)+1`), `variables` is every distinct `{{name}}` (`[a-z][a-z0-9_]{0,31}`) found in the body, and the label `latest` moves; `PUT /{name}/labels/{label}` `{"version"}` (a label is 1 to 32 of `a-z0-9-`; `latest` cannot be set by hand); `DELETE /{name}/labels/{label}`; `GET /{name}/compare?a=&b=` → both versions and, per score name, the average and count of scores on spans recorded with each version. A version is never changed or deleted. Permission `saga.evals.write` to write, `saga.config.read` to read.

## 9. Datasets, experiments, judges

### 9.1 The client of Huginn (`evals/huginn.go`)

`POST <ODIN_BASE_URL>/huginn/v1/chat/completions` with `Authorization: Bearer <saga.evals.key>`, the headers `odin-tag-saga: experiment` or `judge`, and where a model or provider is fixed, `odin-model` and `odin-provider`. Time-out 120 seconds. `409 evals_key_missing` when the setting is unset; a `401` from Huginn is reported the same way with `details.reason = "refused"`. A `429 ceiling_reached` returns a typed error carrying `resets_at`.

### 9.2 Datasets

`GET`, `POST`, `PATCH`, `DELETE /saga/v1/datasets[/{id}]`; `GET /saga/v1/datasets/{id}/items?cursor=&limit=`.

- `POST .../items` `{"items":[{"input","expected"?,"meta"?}]}` (at most 1,000 a request): each gets an id `dsi_...`; `item_version` grows by one for the request and every new row carries it.
- `DELETE .../items/{item}`: writes the row again with `removed_at` and the new version.
- `POST .../items/from-traces` `{"filter","limit"}` (at most 10,000): one `INSERT INTO saga.dataset_item SELECT ... FROM saga.span FINAL WHERE <filter> AND kind = 'call' AND input != ''`. The item id is `dsi_` and the lower-case hex of `cityHash64(trace, span)` padded to 26 characters, so adding the same span twice is one item. Answers the number added.
- The items of version `n` are the rows with `version <= n` and (`removed_at` is null or the removing row's version is above `n`).
- `GET .../export?format=jsonl` streams `{"input","expected","meta"}` per line; `format=finetune` streams `{"messages":[...]}`: the input's `messages` (when the input is a chat body) plus the expected answer as the last assistant message. Items whose input is not a chat body are skipped, and the header `odin-skipped` says how many.

### 9.3 Experiments

`POST /saga/v1/experiments` `{"name","dataset","target":{"name" or "model"+"provider","prompt":{"name","version"}?},"settings":{"temperature"?,"max_tokens"?},"judges":["jdg_..."]}` → the experiment, `queued`, with the dataset's present version. `GET` (list, one with `?rows=1&cursor=`), `POST .../{id}/stop`, `POST .../{id}/continue`, `DELETE`. `GET /saga/v1/experiments/compare?ids=a,b` → per experiment the averages of each score, cost and time, and the items whose scores differ.

**The runner** (`evals/run.go`; one copy per experiment, by the lock `saga:lock:exp:<id>`): set `running`; read the items of the version; skip items that already have a row without an error; with `saga.evals.parallel` workers, for each item: build the request (with a prompt: put the item's input object into the prompt's variables, a missing variable is an error of that row; without: the item's input is the chat body, or a string that becomes one user message), call, insert the `experiment_row` with the trace id from the header `odin-call-id`, run each judge of the experiment on (input, output, expected) and write its score on that trace; update `done` and `failed` every 10 items. Between items it reads the state: `stopped` ends the run. A ceiling error sets `stopped` and raises `saga.evals.budget`. At the end: `finished`, and `odin.saga.experiment.finished`.

### 9.4 Judges

`GET`, `POST`, `PATCH`, `DELETE /saga/v1/judges[/{id}]`; `POST /saga/v1/judges/{id}/try` `{"trace","span"}` → the score it would give, not stored.

The call a judge makes:

```json
{ "model": "<model_name>", "temperature": 0, "max_tokens": 300,
  "messages": [ { "role": "system", "content": "<instruction>\nThe score is <the config: its type, its range or its categories>.\nAnswer with one JSON object and nothing else: {\"value\": <value>, \"reason\": \"<one sentence>\"}" },
                { "role": "user", "content": "INPUT:\n<input>\n\nOUTPUT:\n<output>\n\nEXPECTED:\n<expected, or 'none'>" } ] }
```

Each side is cut to 20,000 characters. The answer is read as in `31-huginn-build.md` section 8; a value that does not fit the config is an error (counted, no score).

**The live run** (one copy per judge, every minute, when enabled and not paused): spans with `written_at` in (position, now minus 3 minutes], `kind = 'call'`, passing the filter, with no tag `saga`, `input != ''`, kept when `cityHash64(span) % 100 < sample_percent`, at most 200 a round; the position (`saga:judge:<id>:pos`, also written to the judge's row every round) moves to the last span handled. A ceiling error sets `paused_until` to the window's end and raises `saga.evals.budget`; the round after that time clears it. A judge needs content: enabling one while nothing is kept at the level `content` answers `409 content_not_kept`.

## 10. Retention and deletion

- Rows and content leave by the table's own `TTL`.
- **Media** (one copy, daily): `SELECT sha FROM saga.media GROUP BY sha HAVING max(until) < now()`; delete each object, then its rows.
- **A deleted user** (`odin.heimdall.user.deleted`): collect the user's media hashes; `ALTER TABLE saga.span UPDATE input = '', output = '', media = [], user = '' WHERE user = ?`; the same `user = ''` on `saga.trace`; mark the user's scores of the source `user` removed; for each collected hash no other span refers to, delete the object. The handler waits for the mutations to finish (`mutations_sync = 2`) before it acknowledges, so a failure is tried again.

## 11. Grafana

`grafana/provisioning/datasources/clickhouse.yaml` (the read-only user), `grafana/provisioning/dashboards/odin.yaml`, and one JSON file per dashboard of `40-saga.md` section 13. The chart mounts them; Grafana signs members in through Heimdall as the tool client `cli_grafana`, declared by the deployment (`11-heimdall-build.md` section 12): generic OAuth with PKCE, the role from the claim `role`, strict, its own sign-in form off. Saga makes no client and holds no secret for it.

## 12. Tasks

Each card follows `01-engineering.md` section 9. Cards that list only tests follow the full form: the files are those of section 1 named after the sections under "Read", and "Do" is to build those sections in the order written.

### S.1 Skeleton, tables, the two ClickHouse users
- **Needs:** H.0, O.3, O.4.
- **Read:** this file sections 1 to 3.
- **Tests:** `TestMigrate_TwiceIsSame` (both stores, integration); `TestGrafanaUser_CannotSelectInputOutputMediaComment` (integration); `TestGrafanaUser_CanSelectFacts`; `TestSettings_MatchSpec`.
- **Stop if:** the token index is not offered by the stack's ClickHouse.

### S.2 Ingest from the queue: facts
- **Needs:** S.1.
- **Read:** `40-saga.md` section 5.2; this file sections 4.1, 4.3.
- **Tests:** `TestSpan_Validate_<each rule>`; `TestIngest_MessageTwice_OneRow` (integration); `TestIngest_10000_InBatches` (integration); `TestIngest_StoreStopped_NothingLost` (integration); `TestTraceRow_SumsAndRoot`; `TestTraceRow_RepeatDoesNotDoubleCount`; `TestBadRecord_DroppedAndCounted`; `TestBehindAlert`.

### S.3 Content, the cut, the masks
- **Needs:** S.2; `odin/pkg/detect`.
- **Tests:** `TestLevel_Table` (base, per name, header lowers, header never raises); `TestFacts_NoContentColumnEverFilled`; `TestCut_AtRuneBoundary_NamesSide`; `TestMask_<detector>_InputAndOutput`; `TestMask_Order`; `TestMaskedValue_InNoTableNoLog`; `TestMasksTry_NotStored`.

### S.4 In Huginn's gateway
- **Needs:** G.6, S.2.
- **Read:** `40-saga.md` sections 5.2, 6; this file section 4.5; `30-huginn.md` section 6.5.
- **Files (repository `huginn`):** `internal/gateway/trace.go`, `media.go`.
- **Tests:** `TestLift_DataAddressInJSON`; `TestLift_BinaryAnswer`; `TestLift_Multipart`; `TestLift_StreamedSound`; `TestLift_JobResult`; `TestLift_SameFileStoredOnce`; `TestLift_TooLarge_OrRefusedType_NoteInCut`; `TestAnswer_ByteForByte_CaptureOnAndOff`; `TestQueueStopped_NoCallFails_Counted` (integration); `TestTrace_NeverHoldsCredentialOrAddress`; `TestTraceOff_SendsNothing`; `TestTraceIsOffThePath` (the answer ends before the trace is sent).
- **Stop if:** the trace could delay or fail a call.

### S.5 A program's spans, scores, media
- **Needs:** S.3.
- **Read:** `40-saga.md` sections 5.3, 6, 9; this file sections 4.3, 5, 7.
- **Tests:** `TestSpans_UserSetFromCaller`; `TestSpans_UserTokenCannotWriteAnother`; `TestSpans_AtFacts_ContentDropped`; `TestSpans_Limits` (100 spans, 4 MB); `TestScores_FitConfig`; `TestScores_UserOnlyOwnTrace`; `TestMediaUpload_ChecksumEnforced` (integration); `TestMedia_TypeRefused`, `_TooLarge`.

### S.6 The OpenTelemetry route
- **Needs:** S.5.
- **Tests:** `TestOTLP_Protobuf`, `TestOTLP_JSON`, `TestOTLP_Gzip`; `TestOTLP_StandardLibraryExport` (integration: the OpenTelemetry Go exporter sends a trace with model, tokens and messages; they land in the right columns); `TestOTLP_OtherAttributesToMeta`; `TestOTLP_PartialSuccess`.
- **Stop if:** the conventions cannot be reached.

### S.7 Reading
- **Needs:** S.3.
- **Read:** `40-saga.md` sections 8.1, 8.2; this file section 6.1, 6.2.
- **Tests:** `TestFilter_<each field>`; `TestFilter_OnlyBoundValues` (a value with a quote changes no statement); `TestTrace_WithoutContentRead_FieldsAbsent`; `TestTrace_Tree_2000Limit`; `TestSessions`, `TestUsers`; `TestViews_OwnAndShared`; `TestList_OneMillionTraces_Time` (integration; the time is written to `docs/measurements.md` and told to the owner, whatever it is).

### S.8 Search
- **Tests:** `TestSearch_WordOfOutput_WithinAMinute` (integration); `TestSearch_MaskedWordFindsNothing`; `TestSearch_AllWordsInOneSpan`; `TestSearch_NeedsContentRead`; `TestSearch_AtFacts_409`.

### S.9 Serving media
- **Tests:** `TestMedia_Range_206`; `TestMedia_Headers`; `TestMedia_UnknownHash_404`; `TestMedia_NeedsContentRead`; `TestTicket_ServesRangesUntilExpiry`; `TestTicket_OnlyItsOwnFile`; `TestTicket_NeedsContentReadToMake`.

### S.10 The live stream and the overview
- **Tests:** `TestLive_SpanWithin2s` (integration); `TestLive_NeverCarriesContent`; `TestLive_FilterApplied`; `TestLive_RateCap_Skipped`; `TestOverview_Series_StepChosen`.

### S.11 Alert rules
- **Tests:** `TestRule_<measure>_RaisesAndClears` against prepared rows (integration); `TestRule_NoRows_NoValue_Clears`; `TestRule_Limit100`.

### S.12 Share links
- **Tests:** `TestShare_EndsAtTime`; `TestShare_EndedByHand`; `TestShare_NoUserOrKeyId` (the answer is searched for every id of the trace); `TestShare_ContentOnlyIfMakerHadIt`; `TestShare_MediaOnlyOfThatTrace`; `TestShare_RateLimited`.

### S.13 Score configs, scores, review queues
- **Tests:** `TestConfig_ValueOutsideRefused` (each type); `TestScore_Sources`; `TestScore_Remove`; `TestQueue_Fill_SampleAndFilter`; `TestQueue_Next_OneReviewerPerItem` (20 goroutines, no item given twice); `TestQueue_ClaimLapses`; `TestQueue_Done_WritesScores`.

### S.14 Prompts
- **Tests:** `TestVersion_NeverChanges`; `TestVersion_NumbersUnderRace`; `TestVariables_Found`; `TestLabel_MovedServedWithin60s` (integration); `TestLatest_NotSetByHand`; `TestPromptHeader_RecordedOnSpan`; `TestCompare`.

### S.15 Datasets
- **Tests:** `TestItems_VersionView` (add, remove, read an old version); `TestFromTraces_InsideTheStore` (integration: the service's memory never holds the content; checked by a fake that fails on any `SELECT` of `input`); `TestFromTraces_SameSpanOnce`; `TestExport_Jsonl`; `TestExport_Finetune_ShapeAndSkipped`.

### S.16 Experiments
- **Needs:** S.15, S.17's `try` function, G.6 (a running Huginn with the fake provider, integration).
- **Tests:** `TestRun_FillsEveryRow`; `TestRun_StopAndContinue_NoItemTwice`; `TestRun_CallsCarryTag`; `TestRun_PromptVariables_MissingIsRowError`; `TestRun_CeilingStops_RaisesAlert`; `TestRun_KeyMissing_409`; `TestCompare_Differences`.

### S.17 Judges
- **Tests:** `TestJudge_SampleRate` (seeded, 1,000 spans); `TestJudge_NeverScoresTaggedSpan`; `TestJudge_PausesAtCeiling_ContinuesFromPosition`; `TestJudge_ValueMustFitConfig`; `TestJudge_Try_NotStored`; `TestJudge_NeedsContent_409`.

### S.18 Grafana
- **Tests:** `TestDashboards_ParseAndUseOnlyAllowedTables` (every query of every file names only the granted tables and no content column); `TestDashboards_QueriesRun` (integration, as the read-only user, against prepared rows).
- **Not exercised by tests:** Grafana itself is not started; say so in the report.

### S.19 Retention and the deletion of a user
- **Tests:** `TestContent_GoneAtContentUntil` (integration, with a short life); `TestMedia_RemovedWithNewestReference` (integration); `TestDeletedUser_ContentMediaIdGone_EveryTable` (integration); `TestDeletedUser_MediaSharedWithAnotherUserStays`.

### S.20 The failure table
- **Do:** one integration test per row of `40-saga.md` section 16.

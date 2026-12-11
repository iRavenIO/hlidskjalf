# Odin specification, 30: Huginn

Huginn is the model side of an installation: one address for every model, a choice of provider by policy at the moment of the call, a ceiling on spending that is reserved before each call, guards, a response cache, and the record of usage.

It rests on `00-foundations.md`. Decided with the owner on 2026-12-11; section 18 lists what the designer chose alone and the owner may change.

The exact tables, the catalogue document, the driver interface, the scripts, the algorithms, requests, answers and task cards are in `31-huginn-build.md`. A builder reads both.

## 1. Goal and limits

Huginn does:

- take calls in the formats applications already speak, and pass them to a provider;
- let a program ask for a **name**; choose the model and the provider behind it by a policy the owner sets, with retries and failover;
- change the route of a call by rules on who calls and what is called;
- reserve the estimated cost of every call against every ceiling that applies, before the call runs;
- guard input and output by patterns and by a model;
- answer a repeated call from a cache, where the owner switched it on;
- record the usage of every call.

Huginn does not:

- store or log the content of a call. The one exception is the response cache, for the life the owner sets (section 10). Traces are Saga's;
- limit how many providers, models or names an installation has;
- call another product. Who the caller is comes from the token or the key.

## 2. Words

| Word | Meaning |
|---|---|
| Driver | code that speaks one provider's protocol: `openai` (and every provider compatible with it), `anthropic`, `gemini`, `minimax` |
| Provider | one configured account at an outside service: a driver, an address, a secret |
| Model | one model with one canonical name, such as `claude-sonnet` |
| Route | "this provider serves this model", with the model's name at that provider |
| Name | what a program asks for. It points to one model or to a chain of models |
| Door | a format a program speaks: `openai_chat`, `openai_responses`, `anthropic_messages`, `embeddings`, or a provider's own |
| Candidate | one (model, route) pair that could serve a call |
| Call | one request that can cost |
| Credit | one millionth of a US dollar |
| Hold | credits set aside for a call that has not finished |

## 3. Services

One program, `huginn`, with four run modes.

| Service | Run as | Duty | Load |
|---|---|---|---|
| gateway | `huginn gateway` | the path of a call. Reads no table while serving | every call |
| catalog | `huginn catalog` | providers, models, routes, names, rules, guards, prices; publishes the catalogue | the panel |
| meter | `huginn meter` | writes the record of usage, answers usage questions, holds ceilings and limits, releases dead holds, rebuilds counters | every call's settlement, off the call's path |
| jobs | `huginn jobs` | calls that finish later, and files | by use |

| Path prefix | Service |
|---|---|
| `/huginn/v1/chat/completions`, `/huginn/v1/responses`, `/huginn/v1/messages`, `/huginn/v1/embeddings`, `/huginn/v1/models`, `/huginn/p/` | gateway |
| `/huginn/v1/admin/` | catalog |
| `/huginn/v1/usage`, `/huginn/v1/ceilings`, `/huginn/v1/limits` | meter |
| `/huginn/v1/jobs`, `/huginn/v1/files` | jobs |

A library written for the OpenAI API is pointed at `<base>/huginn/v1`. A library written for the Anthropic API is pointed at `<base>/huginn`.

## 4. Ids

`prv` provider, `mdl` model, `rte` route, `nam` name, `rul` rule, `grd` guard, `cel` ceiling, `lim` rate limit, `cal` call, `hld` hold, `job` job, `fil` file, `gwi` one running copy of the gateway.

## 5. Data

### 5.1 Tables in rqlite

Every table also has `tenant_id`, `created_at`, `updated_at`, `updated_by`; they are left out below.

**`huginn_provider`**

| Column | Note |
|---|---|
| `id` | `prv_...` |
| `driver` | the driver's name |
| `name` | unique; shown in the panel and in answers' headers |
| `base_url` | the provider's address; fixed for the named services of a driver, free for `openai` compatible ones |
| `secret_sealed` | sealed with `odin-huginn-providers` |
| `options` | JSON the driver understands (an organisation id, an API version) |
| `rpm`, `tpm` | the provider's own limits of requests and tokens a minute, or null |
| `budget_credits`, `budget_window` | an optional ceiling on what this provider may cost, per `day`, `week` or `month` |
| `enabled` | |

**`huginn_model`**

| Column | Note |
|---|---|
| `id`, `slug` | `slug` is the canonical name, unique |
| `doors` | JSON list of the doors it can serve |
| `context_tokens`, `output_tokens` | the model's limits |
| `policy` | over its routes: `priority`, `split`, `cheapest`, `fastest`, `stable`. Default `priority` |
| `retries` | how often the same route is tried again before the next: 0 to 5, default 1 |
| `enabled` | |

**`huginn_route`**: `id`, `model_id`, `provider_id`, `upstream_model` (the model's name at that provider), `priority` (a number; lower first), `weight` (0 to 100; 0 serves no call), `enabled`. Unique on (`model_id`, `provider_id`, `upstream_model`).

**`huginn_price`**: `provider_id`, `upstream_model`, `unit`, `credits`, `per` (so the price is `credits / per`), `tier_from` (tokens from which this row applies; 0 for the base), `valid_from`. Units: `input_token`, `cached_input_token`, `cache_write_token`, `output_token`, `reasoning_token`, `image`, `audio_second`, `video_second`, `character`, `request`.

**`huginn_name`**

| Column | Note |
|---|---|
| `id`, `name` | `name` is unique: `^[a-z0-9][a-z0-9._:-]{0,62}$` |
| `policy` | over its models; default `priority` |
| `visible_to` | `all`, or a JSON list of group ids |
| `cache_enabled`, `cache_ttl_seconds`, `cache_scope` | section 10; scope is `user` or `shared` |
| `enabled` | |

**`huginn_name_model`**: `name_id`, `model_id`, `priority`, `weight`. A model's slug is also usable as a name when `huginn.names.model_slugs` is on (default on).

**`huginn_rule`**: `id`, `position` (unique; lower first), `title`, `when` (JSON, section 8), `then` (JSON), `enabled`.

**`huginn_guard`**: `id`, `position`, `title`, `kind` (`pattern` or `model`), `stage` (`input` or `output`), `action` (`mask`, `refuse` or `flag`), `config` (JSON, section 9), `stream_mode` (`hold` or `chunk`; output only), `names` (a JSON list of name ids, or empty for all), `on_error` (`allow` or `refuse`), `enabled`.

**`huginn_ceiling`**: `id`, `subject_kind` (`installation`, `group`, `user`, `user_default`, `key`, `key_default`), `subject_id` (empty for `installation` and the defaults), `window` (`day`, `week`, `month`), `limit_credits`, `warn_percent` (default 80), `enabled`. Unique on subject and window.

**`huginn_limit`**: `id`, `subject_kind` (as above), `subject_id`, `rpm`, `tpm`, `concurrent`.

**`huginn_job`**, **`huginn_file`**: section 12.

### 5.2 The catalogue, published

The catalog service publishes the whole of section 5.1, except jobs and files, as the cache entry `huginn:catalogue`: one document with a `version` number, each provider's secret still sealed. On each change it writes the entry and publishes `odin.huginn.catalogue.changed`. It rewrites the entry every 60 seconds.

A gateway reads it at start (`/readyz` fails until it has), opens each provider's secret through the key service into its memory, follows the changes, and reads again every 60 seconds. A change of policy, route, rule or ceiling therefore takes effect within a second or two.

A catalogue that fails validation is not published; the present one stays. A catalogue larger than 8 MB raises the alert `huginn.catalogue.large`.

### 5.3 Entries in the cache

All under `huginn:`. Section 7 says how the counters are used.

| Key | Holds |
|---|---|
| `catalogue` | section 5.2 |
| `cell:<subject>:<window start>` | `settled` and `held`, in credits |
| `hld:<id>` | the cells and amounts of one hold, its gateway copy, its expiry |
| `gwi:<id>` | the heartbeat of a gateway copy; life 30 seconds |
| `rate:<subject>:<minute>` | requests and tokens of that minute |
| `open:<subject>` | calls in flight |
| `route:<route id>` | health: a moving average of time, counts of the last ten minutes, the breaker's state (section 6.4) |
| `split:<model or name id>:<epoch>` | credits served per route, for the policy `split` |
| `resp:<scope>:<hash>` | a cached answer (section 10) |
| `counters_ready` | set by the meter when the cells are known to be right (section 7.6) |

### 5.4 ClickHouse

Database `huginn`, table `usage`: one row per settled call. Columns: `call`, `at`, `user`, `groups`, `key`, `client`, `name`, `model`, `provider`, `route`, `door`, `rule`, `policy`, `tries`, `cached`, `status`, `duration_ms`, `first_byte_ms`, one column per unit of section 5.1, `credits`, `guard_credits`. No content.

## 6. The path of a call

### 6.1 Who may call

| Caller | Presents | Counted against |
|---|---|---|
| A signed-in user | the access token (`Authorization: Bearer`) | the user |
| A user's own key | the key (`Authorization: Bearer odk_...`, or `x-api-key`) | that user |
| An installation key | the key; optionally `odin-user: usr_...` with the scope `act_for_user` | the named user and the key; or the key alone |

A key needs the scope `huginn.call`. A user needs no permission to call, only a name that is visible to them. `x-api-key` is accepted so that libraries written for the Messages format work unchanged.

### 6.2 The steps

In this order. Nothing in steps 1 to 8 reads a table or calls a service.

1. **Credential** (`00-foundations.md` section 6). A suspended user is refused.
2. **Read the request**: the name asked, the door, whether it streams, an estimate of input tokens (section 7.2).
3. **Rate limits** for the user, the key and the installation: requests a minute, tokens a minute, calls in flight. Refusal: `429 rate_limited`.
4. **Rules** (section 8). The first rule that matches may replace the name, replace the policy, or refuse.
5. **Per-call wishes**: the headers of section 6.5, only for a key with the scope `huginn.route.override`.
6. **The name** exists, is enabled, is visible to the caller, and one of its models serves this door. Else `404 name_not_found` (the same answer for "not visible").
7. **Input guards** (section 9).
8. **The cache** (section 10). A hit is answered at once; it is settled with zero credits and `cached = true`.
9. **Candidates** (section 6.3): the ordered list of (model, route).
10. **Reserve** the estimate for the first candidate against every ceiling that applies (section 7). Refusal: `429 ceiling_reached`, with the subject kind and the window's end in `details`.
11. **Call the provider.** On a failure that may be tried again (section 6.4): the same route up to the model's `retries` times, 200 ms apart and then doubling; then the next candidate. Before moving to a candidate with another price, the hold is changed to that candidate's estimate. Once a byte of the answer has been sent to the caller, nothing is tried again.
12. **Pass the answer through**, unchanged except the model's name (the caller sees the name it asked for). The provider's own ids stay; the call's id is in the header `odin-call-id`. While a stream runs, the hold is raised when the stream passes its estimate (section 7.4).
13. **Output guards** (section 9).
14. **Settle** (section 7.5): the real usage becomes credits, the hold is replaced by the real cost, the usage event is published, and the trace is handed to Saga (`40-saga.md`).

Every answer has the headers `odin-request-id`, `odin-call-id`, `odin-served-model`, `odin-served-provider`, `odin-cache` (`hit`, `miss` or `off`) and, when a rule matched, `odin-rule`.

### 6.3 Choosing

Two levels, the same five policies at each.

- **Level 1, the name's policy over its models.** Only models that are enabled, serve the door, and have at least one eligible route.
- **Level 2, the model's policy over its routes.** Only routes that are enabled, have weight above 0 where the policy is `split`, belong to an enabled provider, and are **eligible**: the breaker is not open (section 6.4), the provider's own limits and budget have room.

The candidate list is: the models in the order level 1 gives, and inside each the routes in the order level 2 gives.

| Policy | Order |
|---|---|
| `priority` | by `priority`, lowest first; ties by id |
| `split` | the one with the smallest `served / weight`, where `served` is credits in the present epoch (the algorithm keeps the real share of cost within about one large call of the weights). The rest follow by `priority`. An epoch starts when the weights change |
| `cheapest` | by the estimated cost of this call (its estimated input and output at each one's price), lowest first; one with no price is last |
| `fastest` | by the moving average of time to the first byte for a stream, of the whole call otherwise; lowest first. One not yet measured is tried first. One call in ten is ordered by `priority` instead, so that a slow one is measured again |
| `stable` | by the share of failed calls in the last ten minutes, lowest first; ties by `priority`. Fewer than 20 calls in ten minutes counts as no failures |

At level 1, the value of a model is the value of its best eligible route.

Health and `split` counters are shared in the cache by every copy of the gateway. A copy may use a value up to 2 seconds old.

### 6.4 Failure, retry and the breaker

| What happened | Tried again? | Counts against the route's health? |
|---|---|---|
| Could not connect, timed out before the first byte, status 500 to 599, status 429 from the provider | yes | yes |
| The provider refused its key (401, 403) | no on this route; the next candidate, yes | yes, and the alert `huginn.provider.auth` |
| The provider refused the request (400, 404, 422) | no | no; the caller gets the provider's error |
| The stream broke after the first byte | no | yes |

**The breaker**, per route: it opens after 5 failures in a row, or when more than half of at least 20 calls in the last minute failed. An open route is not eligible. After 30 seconds one call is let through; success closes it, failure opens it again for twice as long, up to 10 minutes. Opening raises `huginn.route.unhealthy`; a model with no eligible route raises `huginn.model.unavailable`.

When no candidate is left the answer is `503 model_unavailable`. When every candidate was tried and failed, the answer is the last failure, as `502 upstream_error` or `504 upstream_timeout`.

### 6.5 Per-call wishes

For a key with the scope `huginn.route.override`, and for a member whose role holds the permission of the same name (the playground of `40-saga.md` section 11.4), only. Any other caller that sends one is refused (`403 override_not_allowed`).

| Header | Effect |
|---|---|
| `odin-policy: <policy>` | replaces the policy at both levels for this call |
| `odin-model: <slug>` | only this model of the name's chain; or any enabled model when the key also holds `huginn.route.any_model` |
| `odin-provider: <name>` | only this provider's routes |
| `odin-no-fallback: 1` | one candidate, no failover |

Any caller may send `odin-cache: no-store` (do not read or write the cache) and up to 8 tags `odin-tag-<name>: <value>` (rules and usage see them; a tag's value is at most 64 characters).

Any caller may also send the trace headers, which never reach a provider and are never used for a decision: `odin-trace-id`, `odin-parent-id`, `odin-session-id` (each 1 to 64 of `A-Z a-z 0-9 . _ : -`), `odin-prompt: <name>@<version>`, and `odin-trace: facts` or `off` to lower what is kept of this call. A header that is not valid is ignored. What the gateway sends to Saga, and how it lifts pictures, sound and video out of a call, is `40-saga.md` sections 5.2 and 6.

## 7. Ceilings and the reservation

### 7.1 The rule

**Every call that can cost is reserved against every ceiling that applies before it runs.** If the gateway cannot reserve (the cache does not answer, or `counters_ready` is not set), it refuses the call with `503 meter_unavailable`. It never runs a call unreserved.

Ceilings that apply to a call: the installation's; each of the user's groups'; the user's own, or `user_default` if the user has none; the key's own, or `key_default`; and the provider's budget. Each for every window it has.

A window is a calendar day, week (from Monday) or month, in the time zone `huginn.meter.timezone`.

### 7.2 The estimate

- Input tokens: counted from the request with the driver's counter where it has one, else `ceil(characters / 3)`.
- Output tokens: the request's own limit if it sets one, else `huginn.meter.default_output_tokens` (default 1024), never more than the model's `output_tokens`.
- Other units (an image, seconds of audio) from the request's fields, as the driver says.
- The estimate in credits is these at the candidate's prices, rounded up. A candidate with no price for a unit the call needs is refused: `503 price_missing`, with the alert `huginn.price.missing`.

### 7.3 Reserving

One script in the cache, so that it is all or nothing:

1. For each cell: if `settled + held + estimate > limit`, stop and name that cell.
2. Otherwise add the estimate to `held` of every cell, and write `hld:<id>` with the cells, the amount, the gateway copy and an expiry of 10 minutes.

A long call renews its hold's expiry every 2 minutes.

### 7.4 A stream that passes its estimate

When the output of a stream reaches its held amount, the gateway asks for a **top-up** of the same size as the first estimate's output part, by the same script. If the top-up is refused, the stream is ended with the format's own error event and the code `ceiling_reached`, and what was produced is settled.

So a ceiling can be passed by at most one top-up step per call in flight.

### 7.5 Settling

One script: for each cell of the hold, `held -= amount held` and `settled += real cost`; delete the hold. A call that failed with nothing used settles at zero.

Then the gateway publishes `odin.huginn.call.settled` with the row of section 5.4. The meter writes it to ClickHouse once (the call's id is the key). Usage questions are answered from ClickHouse; the cells are only for the ceilings.

When a cell crosses its `warn_percent`, and when it is full, the gateway publishes `huginn.ceiling.warn` or `huginn.ceiling.reached` as an alert, once per window (a marker in the cache).

### 7.6 When things are lost

| Lost | What the meter does |
|---|---|
| A gateway copy died with holds | its heartbeat `gwi:<id>` ends; within a minute the meter releases the holds of a copy with no heartbeat, and any hold past its expiry |
| The cache was emptied | `counters_ready` is gone, so every gateway refuses calls. The meter rebuilds `settled` of every cell of every present window from ClickHouse, then sets `counters_ready`. Calls in flight at the loss are settled from their usage events |
| ClickHouse is down | calls go on. Usage events wait in the queue (kept 14 days). Usage pages say they are behind. A rebuild of counters is not possible meanwhile |

Once a day the meter compares each cell's `settled` with the sum in ClickHouse and corrects a difference, with the event `odin.huginn.meter.corrected`.

## 8. Rules

Checked in step 4, in order of `position`. The first enabled rule whose `when` is true is applied; the rest are skipped.

**`when`** is a list of conditions, all of which must hold. One condition is `{ "field": ..., "op": ..., "value": ... }`.

| Field | Meaning |
|---|---|
| `name` | the name asked |
| `door`, `stream`, `has_tools`, `has_images` | of the request |
| `input_tokens` | the estimate |
| `caller` | `user`, `user_key` or `key` |
| `user.role`, `user.groups` | from the token |
| `user.attr.<name>` | an attribute in the token (`10-heimdall.md` section 5.1) |
| `key.id` | |
| `tag.<name>` | a tag the caller sent |

Operators: `eq`, `ne`, `in`, `not_in` (for lists: any member matches), `gt`, `lt`, `exists`. There is no scripting, no pattern matching and no reference to anything outside the request and the caller.

**`then`** is one of: `{ "use_name": "<name>" }`, `{ "use_policy": "<policy>" }`, `{ "refuse": "<a short reason code>" }` (answered `403 rule_refused`). A rule may hold `use_name` and `use_policy` together.

A rule's `use_name` is not checked against the rules again. At most 200 rules. A call for a user's own key or an installation key with no named user has no `user.*` fields; a condition on a missing field is false, except `exists`.

## 9. Guards

Input guards run in step 7, output guards in step 13, each kind in order of `position`. A guard applies to the names it lists, or to all.

### 9.1 Pattern guards

`config` holds a list of detectors:

| Detector | Finds |
|---|---|
| `email`, `phone`, `card` (checked by the Luhn sum), `iban`, `ip_address` | built in |
| `words` | a list of words or phrases, matched whole, without regard to case |
| `regex` | patterns in RE2 syntax, which runs in time linear to the text; at most 20 a guard, each at most 500 characters |
| `max_chars` | the text is longer than a number |

Actions: `mask` replaces each find with `[<detector>]` and lets the call go on; `refuse` answers `400 guard_refused` with the guard's id and the detector's name, never the text found; `flag` only records that it fired.

They look at the text parts of the messages a caller sends (input) and of the answer (output). They do not look inside images, audio or files.

### 9.2 Model guards

`config`: the **name** of the guard model, an instruction, and what to send (`last_user_message`, `all_messages`, or `answer`).

1. The gateway makes a call of its own to that name, through steps 9 to 14, asking for the answer `{"allow": true|false, "reason": "<code>"}`.
2. Its cost is reserved and settled like any call, against the same ceilings as the call it guards, and recorded in that call's `guard_credits`.
3. `allow: false` is `refuse` (`400 guard_refused` with the guard's id and the reason code) or `flag`, as the guard says. A model guard never masks.
4. If the guard call fails or its answer cannot be read, `on_error` decides: `allow` or `refuse`.
5. A guard call is never itself guarded, cached or ruled, and never runs another guard.

### 9.3 Output guards and streams

- `hold`: the whole answer is kept back, guarded, then sent. The caller does not see it arrive piece by piece.
- `chunk`: pattern guards run on a sliding window that holds back the last 64 characters; a model guard runs every `huginn.guards.chunk_chars` (default 2000) on what has arrived. A refusal ends the stream with the format's error event; what was already sent stays sent.

A model guard on output with a stream is `hold` unless the owner chose `chunk`.

## 10. The response cache

Exact matches only. Off unless the name has `cache_enabled`.

1. The key: SHA-256 of the name after rules, the door, whether a stream was asked, and the request's body in a canonical form (keys sorted; the fields `user` and `metadata` removed), under the scope: the user's id for `cache_scope = user` (a call with no user uses the key's id), or `shared`.
2. Stored: a complete, successful answer of at most 1 MB, after the output guards, with its usage. Life: `cache_ttl_seconds` (60 to 604800).
3. A hit is answered exactly as the first answer was sent, with `odin-cache: hit`. A stream and a plain answer are kept apart. It costs zero credits and is recorded with `cached = true` and the usage it saved.
4. Not cached: a call with tools that the caller must run, a call sent with `odin-cache: no-store`, a guard call, a call with a per-call wish of section 6.5.
5. Changing the name's models, policy or guards empties that name's entries (the catalogue's version is part of the key).
6. When a user is deleted (`odin.heimdall.user.deleted`), that user's entries are removed.

This is the one place where Huginn keeps content. It is kept only in the cache, only for the life set, and never logged.

## 11. Routes of the panel and of usage

### 11.1 Catalog

Each is `GET` (list, one), `POST`, `PATCH`, `DELETE` under `/huginn/v1/admin/`.

| Path | Read | Write |
|---|---|---|
| `providers`; `providers/{id}/test` (one small call); `providers/{id}/secret` | `huginn.catalog.read` | `huginn.providers.write` |
| `drivers` (read only: each driver's fields, doors and known models) | `huginn.catalog.read` | |
| `models`, `routes`, `prices` | `huginn.catalog.read` | `huginn.models.write` |
| `names`, `rules`; `rules/try` (which rule would match a described call) | `huginn.catalog.read` | `huginn.names.write` |
| `guards`; `guards/{id}/try` (runs a guard on a text the caller gives) | `huginn.catalog.read` | `huginn.guards.write` |
| `health` (each route's state and numbers) | `huginn.catalog.read` | |

A provider's secret is never returned. Deleting a provider, a model or a name that something still uses answers `409 in_use` and lists what uses it.

### 11.2 Meter

| Route | Permission | Does |
|---|---|---|
| `GET /huginn/v1/usage` | `huginn.usage.read` | sums by any of: day, user, group, key, name, model, provider, tag; filters by the same; `from`, `to` |
| `GET /huginn/v1/usage/calls` | `huginn.usage.read` | the rows themselves, newest first |
| `GET /huginn/v1/usage/me` | a signed-in user | the user's own sums, and what is left under each ceiling that applies |
| `GET`, `POST`, `PATCH`, `DELETE /huginn/v1/ceilings[/{id}]` | `huginn.ceilings.read`, `.write` | |
| `GET /huginn/v1/ceilings/state` | `huginn.ceilings.read` | each cell's `settled`, `held` and limit |
| `GET`, `POST`, `PATCH`, `DELETE /huginn/v1/limits[/{id}]` | `huginn.ceilings.read`, `.write` | |

### 11.3 Gateway

Besides the doors: `GET /huginn/v1/models` lists the names visible to the caller, in the OpenAI list format.

### 11.4 What each role holds

| Permission | owner | admin | developer | reader |
|---|---|---|---|---|
| `huginn.catalog.read`, `huginn.usage.read`, `huginn.ceilings.read`, `huginn.jobs.read` | yes | yes | yes | yes |
| `huginn.names.write`, `huginn.route.override`, `huginn.route.any_model` | yes | yes | yes | no |
| `huginn.providers.write`, `huginn.models.write`, `huginn.guards.write`, `huginn.ceilings.write` | yes | yes | no | no |

Key scopes: `huginn.call`, `huginn.route.override`, `huginn.route.any_model`, `huginn.usage.read`, `huginn.jobs.read`, `huginn.jobs.write`. Of these, a user's own key may hold `huginn.call` only.

## 12. Jobs and files

A **job** is a call whose result comes later: a batch, a generated video, a long transcription.

- `POST /huginn/v1/jobs` with a name and the door's body. The estimate is reserved as for any call; the hold is held by the jobs service, not by a gateway copy, and renewed while the job lives.
- **`huginn_job`** (rqlite): `id`, `user`, `key`, `name`, `model`, `provider`, `route`, `upstream_id`, `state` (`queued`, `running`, `succeeded`, `failed`, `cancelled`, `expired`), `hold`, `result_file`, `error_code`, `created_at`, `finished_at`, `expires_at`.
- The jobs service asks the provider for the job's state on a schedule that slows down (5 seconds, then doubling to 5 minutes), settles when it ends, and publishes `odin.huginn.job.finished`. A program learns of it by `GET /huginn/v1/jobs/{id}` or by a webhook of Odin.
- `DELETE /huginn/v1/jobs/{id}` cancels at the provider where the provider can, and releases the hold.

A **file** is something a caller gives a model or receives from one.

- `POST /huginn/v1/files` answers with an address in the object store to which the caller uploads directly; no byte passes through Huginn. Path: `<tenant>/huginn/files/<user or key>/<file id>`.
- **`huginn_file`**: `id`, `owner_user`, `owner_key`, `purpose`, `media_type`, `bytes`, `state`, `created_at`, `expires_at`.
- A file is readable only by its owner and by members with `huginn.jobs.read`. `GET /huginn/v1/files/{id}/content` answers with a signed address that lives 5 minutes.
- Files are kept `huginn.files.keep_days` (default 30) and removed with their owner.

Which media a driver's own door serves, and the limits of each, are in that driver's table in the code, published at `/huginn/v1/admin/drivers`.

## 13. The queue

Published by Huginn (`data` holds ids and numbers, never content):

| Subject | When |
|---|---|
| `odin.huginn.settings.declared` | at start |
| `odin.huginn.catalogue.changed` | any change of section 5.1; `data`: what changed, the version |
| `odin.huginn.call.settled` | every call; the row of section 5.4 |
| `odin.huginn.job.finished` | section 12 |
| `odin.huginn.meter.corrected` | section 7.6 |
| `odin.huginn.alert.raised`, `.cleared` | keys: `huginn.ceiling.warn`, `huginn.ceiling.reached`, `huginn.route.unhealthy`, `huginn.model.unavailable`, `huginn.provider.auth`, `huginn.price.missing`, `huginn.catalogue.large`, `huginn.meter.rebuilding` |

Listened to: `odin.odin.setting.changed`; `odin.heimdall.user.deleted` (remove the user's ceilings, limits, cache entries, files and jobs; usage rows keep the id, which now names a deleted user); `odin.heimdall.key.revoked` (remove that key's ceilings and limits); `odin.heimdall.group.deleted` (remove that group's ceilings and limits, and take it out of every name's `visible_to`).

Sent: the command `odin.cmd.saga.trace` after each call (`40-saga.md` section 5.2), unless the caller asked for `odin-trace: off`.

## 14. Settings

| Name | Type | Default | Limits |
|---|---|---|---|
| `huginn.meter.timezone` | text | `UTC` | a zone name |
| `huginn.meter.default_output_tokens` | number | 1024 | 16 to 65536 |
| `huginn.names.model_slugs` | bool | true | |
| `huginn.call.timeout_first_byte_seconds` | number | 60 | 5 to 600 |
| `huginn.call.timeout_seconds` | number | 600 | 30 to 3600 |
| `huginn.call.max_body_mb` | number | 20 | 1 to 100 |
| `huginn.guards.chunk_chars` | number | 2000 | 200 to 20000 |
| `huginn.files.keep_days` | number | 30 | 1 to 365 |
| `huginn.files.max_mb` | number | 512 | 1 to 5120 |
| `huginn.usage.keep_days` | number | 730 | 30 to 3650 |

## 15. Limits and failure

| If | Then |
|---|---|
| The cache does not answer | `503 meter_unavailable` on every call that can cost. Nothing runs unreserved |
| The cache was emptied | section 7.6; calls are refused until the counters are rebuilt, and the alert `huginn.meter.rebuilding` is raised |
| rqlite has no leader | calls go on with the present catalogue; the panel cannot change it |
| The key service is down | a running gateway keeps the secrets it holds; a new copy cannot start serving; a new provider cannot be saved |
| The queue is down | calls go on; settlements are kept in the gateway's memory (at most 10,000) and published when it returns; past that, calls are refused with `503 queue_unavailable` |
| ClickHouse is down | section 7.6 |
| A provider is down | its routes open their breakers; other candidates serve |

No limit on the number of providers, models, routes or names. 200 rules, 50 guards.

## 16. Error codes

Made by Huginn. An error is always in the door's own error shape, so that a provider's library reads it; the code of this table is in it.

| Code | Status | Meaning |
|---|---|---|
| `name_not_found` | 404 | no such name, or not visible to the caller, or none of its models serves this door |
| `model_unavailable` | 503 | no eligible candidate |
| `upstream_error` | 502 | every candidate failed; `details.tries` |
| `upstream_timeout` | 504 | |
| `ceiling_reached` | 429 | `details`: `subject_kind`, `window`, `resets_at` |
| `rate_limited` | 429 | with `Retry-After` |
| `meter_unavailable` | 503 | section 7.1 |
| `price_missing` | 503 | section 7.2 |
| `guard_refused` | 400 | `details`: `guard`, and `detector` or `reason` |
| `rule_refused` | 403 | `details.reason` |
| `override_not_allowed` | 403 | section 6.5 |
| `body_too_large` | 413 | |
| `in_use` | 409 | section 11.1 |
| `catalogue_invalid` | 400 | a write that would leave the catalogue inconsistent; `details` says why |

## 17. Tasks

All in the repository `huginn`. They rest on the shared packages of `odin` (H.0, O.1, O.3). Each task's full card is in `31-huginn-build.md` section 13; this table is the summary.

| # | Task | Read | Done when |
|---|---|---|---|
| G.1 | The program's skeleton, four run modes, the tables | 3, 5.1 | migrations run twice leave the same tables |
| G.2 | The catalog service: the routes of 11.1 except rules and guards; validation; publishing | 5.2, 11.1 | an inconsistent write is refused; a change reaches a gateway stub within 2 seconds; a deleted thing in use answers `in_use` |
| G.3 | The driver interface and the `openai` driver with the doors `openai_chat`, `openai_responses`, `embeddings` | 2, 6.2 | a request passes byte for byte except the model's name; usage is read from a stream and from a plain answer; tested against a fake provider |
| G.4 | The drivers `anthropic`, `gemini`, `minimax` | the same | the same tests per driver; a call in one door to a model of another driver that serves that door works |
| G.5 | Cells, holds, the three scripts, top-ups | 7 | a property test: with any interleaving of reserve, top-up, settle and release across 8 copies, no cell ends above its limit by more than one top-up per call in flight; a refused reserve changes nothing |
| G.6 | The gateway's path, steps 1 to 3, 6, 9 to 12 and 14, with the policy `priority` | 6 | one call end to end against the fake provider; a call with the cache stopped is refused; retries and failover follow the table of 6.4 |
| G.7 | Health, the breaker, and the policies `split`, `cheapest`, `fastest`, `stable` at both levels | 6.3, 6.4 | each policy has a test that fixes the order for given numbers; `split` keeps the share within the bound over 10,000 simulated calls; the breaker opens, lets one through and closes |
| G.8 | The meter service: writing usage once, the routes of 11.2, releasing dead holds, the rebuild, the daily comparison | 7.5, 7.6, 11.2 | an event delivered twice is one row; a killed gateway's holds are released within a minute; after emptying the cache, calls are refused until the cells equal the sums of ClickHouse |
| G.9 | Rate limits and the alerts of ceilings | 6.2 step 3, 7.5 | each limit refuses at its number; a warning is raised once per window |
| G.10 | Rules and `rules/try` | 8 | every field and operator is tested; the first match wins; a missing field is false |
| G.11 | Per-call wishes and tags | 6.5 | a key without the scope is refused; each header has its effect |
| G.12 | Pattern guards, input and output, `hold` and `chunk` | 9.1, 9.3 | each detector finds its cases and not its near misses; a pattern cut across two chunks of a stream is still found; no found text is in any log, event or error |
| G.13 | Model guards | 9.2 | the guard call is reserved and recorded; `on_error` is followed; a guard call runs no guard |
| G.14 | The response cache | 10 | a second equal call is a hit and costs nothing; scope `user` never serves another user; a deleted user's entries are gone; a changed name misses |
| G.15 | Jobs and files | 12 | a job against the fake provider runs to each end state and settles once; a file is readable only by its owner |
| G.16 | The failure table | 15 | each row is reproduced in a test |

Stop and ask the owner if a task would run a call that is not reserved, write content anywhere but the response cache, or need a table or a service of another product.

## 18. Chosen by the designer, open to the owner

1. Ceilings are counted in the cache, with the record in ClickHouse as the truth to rebuild from. An emptied cache stops calls until the rebuild is done.
2. A ceiling can be passed by at most one top-up per call in flight.
3. A refused ceiling is status 429, as providers' libraries expect for a quota.
4. The numbers of the breaker, the retries and the timeouts.
5. The headers that name the provider and the model that served. An installation owns its providers, so there is nothing to hide.
6. A guard model's cost counts against the caller's own ceilings.
7. `cheapest` compares the estimated cost of this call, not a list price.
8. Rules cannot call anything or match patterns.
9. Jobs and files are specified at the level of section 12; the media of each driver are in the driver's own table.
10. A user's own key may only call models.

## 19. Later

- A semantic response cache.
- A guard that asks the customer's own server.
- Rules that change the request (a system message, a limit on output).
- A provider's prepaid plan as a pool with its own units.
- A ceiling that lowers the model instead of refusing.

# Odin specification, 40: Saga

Saga is the memory of what an installation's models and programs did: the trace of every call and of every step a program reports, with search, scores, datasets, experiments, judges, prompts and dashboards.

It rests on `00-foundations.md` and on `30-huginn.md`. Decided with the owner on 2026-12-11; section 19 lists what the designer chose alone and the owner may change.

The exact tables, the record on the queue, the algorithms, requests, answers and task cards are in `41-saga-build.md`. A builder reads both.

## 1. Goal and limits

Saga does:

- keep the trace of every call Huginn serves, as facts, and as content when the installation chose so;
- take the spans a program reports itself (the steps of an agent, tools, retrieval), by its own routes and by OpenTelemetry;
- keep pictures, sound and video of a call, both those sent to a model and those a model made;
- show a trace as a tree, list and search traces, sessions and users;
- take scores from programs, from users, from reviewers and from judge models;
- keep datasets, run experiments, keep prompts in versions, offer a playground;
- raise alerts on numbers, and feed dashboards.

Saga does not:

- stand in the path of a call. A call is never slowed or failed because Saga is slow or down;
- draw free dashboards itself. That is Grafana's part (section 13);
- keep content the installation did not choose to keep.

## 2. Words

| Word | Meaning |
|---|---|
| Span | one piece of work with a start and an end: a model call, a tool, a retrieval, a step |
| Trace | the spans that share one trace id; a tree |
| Session | the traces that share one session id: one conversation |
| Facts | everything about a span except what was said: times, names, numbers, ids, tags |
| Content | what was said: the input and the output of a span, and its media |
| Score | a judgement of a trace or a span: a number, a category or yes/no |

## 3. Services

One program, `saga`, with three run modes.

| Service | Run as | Duty | Load |
|---|---|---|---|
| ingest | `saga ingest` | takes traces from the queue and from programs, masks, writes to ClickHouse in batches | every call and every reported span |
| query | `saga query` | everything the panel reads; search; share links; export; the live page; alert rules; prompts for programs | the panel, and programs that fetch prompts |
| evals | `saga evals` | score configs, review queues, datasets, experiments, judges, prompts | the panel, and background runs |

| Path prefix | Service |
|---|---|
| `/saga/v1/spans`, `/saga/v1/otlp/`, `/saga/v1/scores`, `/saga/v1/media` (`POST`) | ingest |
| `/saga/v1/overview`, `/saga/v1/traces`, `/saga/v1/sessions`, `/saga/v1/users`, `/saga/v1/search`, `/saga/v1/media` (`GET`), `/saga/v1/views`, `/saga/v1/live`, `/saga/v1/export`, `/saga/v1/alert-rules`, `/saga/v1/masks`, `/saga/shared/`, `/saga/v1/prompts/` (`GET` by name) | query |
| `/saga/v1/score-configs`, `/saga/v1/review-queues`, `/saga/v1/datasets`, `/saga/v1/experiments`, `/saga/v1/judges`, `/saga/v1/admin/prompts` | evals |

## 4. Ids

A trace id and a span id are the caller's own when it sends them (1 to 64 of `A-Z a-z 0-9 . _ : -`), else made by Huginn: the trace id is the call's id. Saga's own: `scr` score, `scc` score config, `rvq` review queue, `dst` dataset, `dsi` dataset item, `exp` experiment, `jdg` judge, `pmt` prompt, `viw` saved view, `arl` alert rule.

## 5. What is captured

### 5.1 Two levels

`saga.capture` is `facts` or `content`. The installer asks; there is no silent default (`20-odin.md` section 6.2). `saga.capture.names` may set the other level for chosen names.

A caller may lower the level for one call with the header `odin-trace: facts` or `odin-trace: off`. It can never raise it.

### 5.2 From Huginn

After a call is settled, and off the call's path, the gateway sends its trace with the command `odin.cmd.saga.trace`:

| Field | Meaning |
|---|---|
| `trace`, `span`, `parent` | the caller's `odin-trace-id` and `odin-parent-id` if sent; `span` is the call's id |
| `session` | the caller's `odin-session-id` if sent |
| `at`, `ms`, `first_ms` | start, duration, time to the first byte |
| `caller`, `user`, `groups`, `key`, `client` | ids only |
| `name`, `door`, `stream` | what was asked |
| `model`, `provider`, `route` | what served |
| `rule`, `policy`, `cached` | how it was chosen |
| `tries[]` | each candidate tried: model, provider, route, status, error class, duration |
| `guards[]` | each guard that fired: id, action, detector or reason |
| `status`, `code` | what the caller got |
| `usage`, `credits`, `guard_credits` | as in the usage record |
| `tags` | the caller's `odin-tag-*` |
| `input`, `output`, `cut`, `media[]` | only at the level `content`; section 5.4 and 6 |

Never in a trace: a key, a token, a header of credentials, a provider's secret, an email address.

The stream of this command keeps a message until it is written and at most 24 hours. If the queue cannot take a trace, the gateway drops it, counts it, and the call is unaffected.

### 5.3 From a program

| Route | Takes |
|---|---|
| `POST /saga/v1/spans` | 1 to 100 spans, at most 4 MB: `trace`, `span`, `parent`, `kind` (`agent`, `tool`, `retrieval`, `step`, `event`, `custom`), `name`, `at`, `ms`, `status`, `session`, `tags`, `meta` (16 pairs at most), `input`, `output`, `media[]` |
| `POST /saga/v1/otlp/v1/traces` | the OpenTelemetry protocol over HTTP, protobuf or JSON. The attributes of the generative-AI conventions become the columns of section 7; the rest go to `meta` |
| `POST /saga/v1/scores` | 1 to 50 scores (section 9) |
| `POST /saga/v1/media` | section 6 |

Who may call: a key with the scope `saga.ingest`; a signed-in user or a user's own key, for spans and scores of that user only (the `user` field is set from the caller, never from the body). A span from a program is content of that program's making: at the level `facts` its `input`, `output` and `media` are dropped on arrival.

A model call inside a program's trace is joined to it by the headers `odin-trace-id` and `odin-parent-id` on the call to Huginn.

### 5.4 Content rules

1. `input` is the caller's own body as it arrived; `output` is the bytes the caller got. For a stream, the pieces are joined.
2. Media are lifted out first (section 6), so that content holds a reference in their place.
3. Each side is cut at `saga.content.max_kb` (default 256), at a character boundary. `cut` names the sides that were cut.
4. Then the masks run (section 5.5).
5. A span whose user is deleted later loses its content and its `user` (section 14).

### 5.5 Masks

`saga_mask` (rqlite): `id`, `position`, `detector` and its settings, `enabled`. The detectors are those of Huginn's pattern guards (`30-huginn.md` section 9.1), from the same shared package. Each find is replaced by `[<detector>]` before anything is written. Masks run in the ingest service on every `input` and `output`, whatever the source.

Masking in Saga does not change what the model saw. To keep something from the model, use a guard in Huginn.

## 6. Media

Pictures, sound and video, whether sent to a model or made by one, are part of a call's content.

1. **The reference.** `odin-media://<sha256>/<type>`. The object is `<tenant>/saga/media/<sha256>` in the object store, so the same file is kept once.
2. **Types kept:** `image/png`, `image/jpeg`, `image/gif`, `image/webp`, `audio/mpeg`, `audio/wav`, `audio/ogg`, `audio/mp4`, `video/mp4`, `video/webm`, `application/pdf`. A type a browser would run as a page is never kept.
3. **Lifted by the gateway**, after the call ended, off its path, only at the level `content`:

   | Where | What | The content then holds |
   |---|---|---|
   | a JSON request or answer | a data address `data:<type>;base64,...` | the reference in its place |
   | a binary answer (a made picture, speech, a film) | the whole answer | the reference as `output` |
   | a multipart upload (speech to text, a picture to edit) | the file part | the form's fields with the reference in the file's place |
   | a streamed sound | all the pieces, joined into one file where the type allows | one reference |
   | a job's result (`30-huginn.md` section 12) | the result file, copied when the job ends | the reference |

   The gateway may write under `<tenant>/saga/media/` and nowhere else in Saga's part of the store. This is the one path two products share.
4. **Sent by a program:** `POST /saga/v1/media` with `{"sha256", "type", "bytes"}` answers a signed address to upload to, good for 10 minutes, and the reference to put in the span. No byte passes through Saga.
5. **Limits:** `saga.media.max_mb` a file (default 64), 16 files a span. A file that cannot be kept leaves a note in `cut`; the trace is still written.
6. **Shown:** `GET /saga/v1/media/{sha256}` answers the bytes to a caller with `saga.content.read`, with byte ranges so that a film can be sought, and with headers that stop a browser from running it (`X-Content-Type-Options: nosniff`, a sandboxing content policy, `Cache-Control: private, no-store`). The panel shows a picture, and plays a sound or a film in the page.
7. **Life:** a media file lives as long as the newest content that refers to it, and is removed with it.

## 7. Data

### 7.1 ClickHouse, database `saga`

**`span`**: one row per span. A row with the same trace and span replaces the earlier one, so a repeated message is one row.

| Columns | |
|---|---|
| `trace`, `span`, `parent`, `session` | |
| `kind`, `name`, `source` | `kind` is `call` for a model call; `source` is `huginn`, `api` or `otlp` |
| `at`, `ms`, `first_ms`, `status`, `code` | |
| `user`, `groups`, `key`, `client` | |
| `model_name`, `model`, `provider`, `route`, `door`, `rule`, `policy`, `cached`, `tries`, `guards` | for a call |
| one column per usage unit, `credits`, `guard_credits` | |
| `tags`, `meta` | |
| `input`, `output`, `cut`, `media` | content |
| `level`, `written_at`, `content_until`, `row_until` | |

Ordered by day and trace. A text index on `input` and `output` serves search. `input`, `output` and `media` are emptied at `content_until`; the row is removed at `row_until`.

**`span_facts`**: a view of `span` without `input`, `output` and `media`.

**`trace`**: kept up to date from `span`, one row per trace: first and last time, the root span's name, user, session, number of spans, sums of tokens and credits, whether any span failed, the tags.

**`score`**: `id`, `trace`, `span`, `config`, `name`, `value_number`, `value_text`, `source` (`api`, `user`, `review`, `judge`), `author`, `judge`, `comment`, `at`.

**`dataset_item`**: `dataset`, `item`, `version`, `input`, `expected`, `meta`, `from_trace`, `from_span`, `added_at`, `removed_at`.

**`experiment_row`**: `experiment`, `item`, `trace`, `output`, `ms`, `credits`, `error`.

Two ClickHouse users: one for Saga's services, and a read-only one, for Grafana, that can read only `span_facts`, `trace`, `score` without `comment`, `huginn.usage` and `odin.event`. Content is not reachable through Grafana.

### 7.2 rqlite

`saga_mask`, `saga_view` (a saved filter with a name and its owner), `saga_alert_rule`, `saga_score_config`, `saga_review_queue`, `saga_review_item`, `saga_dataset`, `saga_experiment`, `saga_judge`, `saga_prompt`, `saga_prompt_version`, `saga_prompt_label`. Their columns are in the sections that use them.

### 7.3 Cache

`saga:share:<SHA-256 of a link's token>` (section 8.4); `saga:prompt:<name>:<label>` (section 12); `saga:live` counters; the write position of each judge.

## 8. Reading

### 8.1 Routes

| Route | Permission | Does |
|---|---|---|
| `GET /saga/v1/traces` | `saga.traces.read` | list, newest first; filters: time, user, session, name, model, provider, status, tag, a score's value, cost and duration ranges, has an error, kind of root |
| `GET /saga/v1/traces/{id}` | `saga.traces.read` | the tree of spans with facts; with `saga.content.read`, also content and media references |
| `GET /saga/v1/sessions`, `GET .../{id}` | `saga.traces.read` | a session's traces in order, with sums |
| `GET /saga/v1/users`, `GET .../{id}` | `saga.traces.read` | per user: traces, cost, last seen, average of each score |
| `GET /saga/v1/search?q=` | `saga.content.read` | words in `input` and `output`, with the filters above |
| `GET`, `POST`, `DELETE /saga/v1/views[/{id}]` | `saga.traces.read` | saved filters; private or shared with the panel |
| `GET /saga/v1/live` | `saga.traces.read` | a server-sent stream of the facts of spans as they are written, for the present filter; it never carries content |
| `POST /saga/v1/export` | `saga.export` | a file of traces by a filter, as JSON lines or CSV, with or without content; made in the background, fetched by a signed address |
| `GET`, `POST`, `PATCH`, `DELETE /saga/v1/masks[/{id}]` | `saga.config.read`, `.write` | |
| `GET`, `POST`, `PATCH`, `DELETE /saga/v1/alert-rules[/{id}]` | `saga.config.read`, `.write` | |

A user asking for their own data (Draupnir) is section 20.

### 8.2 The page of a trace

The page that matters most. It must show, from one answer of `GET /saga/v1/traces/{id}`:

- the tree of spans, with a time line beside it;
- for a model call: what was asked and what served it, each try and why it moved on, the rule and the policy, the guards that fired, the cache state, tokens and cost;
- content as a conversation (roles, tool calls and their results), with a switch to the raw JSON;
- media in place: a picture shown, a sound or a film played;
- the scores of the trace and of each span, with a way to add one;
- links: to the session, to the user, "open in the playground", "add to a dataset", "share".

Its layout is in `60-yggdrasil.md`.

### 8.3 Alert rules

`saga_alert_rule`: `id`, `title`, `measure` (`error_rate`, `latency_p95`, `first_byte_p95`, `cost_per_hour`, `calls_per_minute`, `score_average`), `filter` (name, model, provider, tag; for a score, its config), `window_minutes`, `op` (`above`, `below`), `threshold`, `severity`, `enabled`.

The query service checks each rule every minute and raises or clears the alert `saga.rule.<rule id>` through Odin (`20-odin.md` section 9). At most 100 rules.

### 8.4 A link to one trace

`POST /saga/v1/traces/{id}/share` (permission `saga.share`) makes a token of 256 bits and keeps only its hash, in the cache, for `saga.share.hours` (default 24, at most 168). `GET /saga/shared/{token}` is public and answers that one trace as its maker could see it, media included through `GET /saga/shared/{token}/media/{sha256}`. The link can be ended early (`DELETE /saga/v1/traces/{id}/share`). A shared page names no user id and no key id.

## 9. Scores

`saga_score_config`: `id`, `name` (unique), `type` (`number` with least and most, `category` with its values, `boolean`), `description`.

A score names a config, or is free (`name` and a number). Sources:

| Source | How |
|---|---|
| `api` | a program: `POST /saga/v1/scores` |
| `user` | the same route with a user's token: feedback on that user's own trace |
| `review` | a member, on the trace's page or in a review queue |
| `judge` | section 11.3 |

`saga_review_queue`: `id`, `name`, `configs` (which scores to give), `filter` (which traces enter by themselves, with a sample rate). `saga_review_item`: `queue`, `trace`, `span`, `state` (`open`, `done`, `skipped`), `assignee`, `done_by`, `done_at`. A member with `saga.scores.write` takes the next open item, sees the content, gives the scores.

## 10. Prompts

`saga_prompt`: `id`, `name` (unique), `kind` (`text` or `chat`). `saga_prompt_version`: `prompt`, `version` (1, 2, 3 ...; never changed once made), `body` (a text, or a list of messages), `variables` (found in the body as `{{name}}`), `config` (a suggested name and settings for the call), `note`, `made_by`, `made_at`. `saga_prompt_label`: `prompt`, `label`, `version`; the label `latest` always points at the newest; `production` is moved by hand.

- A program reads one: `GET /saga/v1/prompts/{name}?label=production` (or `?version=3`), with a key holding `saga.prompts.read` or any signed-in user. The answer is served from the published entry `saga:prompt:<name>:<label>` and may be kept by the caller for 60 seconds.
- A call to Huginn may name the prompt it used with `odin-prompt: <name>@<version>`; it is recorded on the span, so that scores can be compared across versions.
- Panel routes under `/saga/v1/admin/prompts`: list, make a version, move a label, compare two versions.

## 11. Datasets, experiments and judges

### 11.1 How Saga calls a model

Saga's own calls (experiments, judges) go through Huginn's public doors like any program's, with one installation key the owner makes for it and saves as the secret setting `saga.evals.key`. The key needs the scopes `huginn.call`, `huginn.route.override` and `huginn.route.any_model`. The owner puts a ceiling on that key; that ceiling is the budget of all evaluation. Without the key, experiments and judges are off and the panel says so.

Each such call carries the tag `saga` with the value `experiment` or `judge`, and is traced like any call.

### 11.2 Datasets and experiments

`saga_dataset`: `id`, `name`, `description`, `version` (grows when items change). Items are in ClickHouse.

| Route | Does |
|---|---|
| `POST /saga/v1/datasets/{id}/items` | adds items given in the body |
| `POST /saga/v1/datasets/{id}/items/from-traces` | adds the spans a filter selects (their `input` becomes `input`, their `output` becomes `expected`), inside the store, without the content passing through the service; needs `saga.content.read` |
| `GET /saga/v1/datasets/{id}/export` | JSON lines; with `?format=finetune` in the chat format model providers take for training |

`saga_experiment`: `id`, `name`, `dataset` and its version, `target` (a name, or a model and provider; and a prompt version or none), `settings`, `judges`, `state`, `progress`, `made_by`.

Running one: for each item, call the target through Huginn with the item's input (placed in the prompt's variables when a prompt is named), write an `experiment_row`, then run the experiment's judges on the output against `expected`. It runs in the background, `saga.evals.parallel` calls at once (default 4), can be stopped, and can be continued. The page compares runs side by side: each score's average, cost, time, and the rows where they differ.

### 11.3 Judges

`saga_judge`: `id`, `name`, `model_name` (the name it calls), `instruction`, `config` (the score it gives), `filter` (which spans), `sample_percent`, `enabled`.

A judge that is enabled scores new spans that pass its filter, at its sample rate, a few minutes after they are written (so that a trace is complete). It asks its model for `{"value": ..., "reason": "..."}` and writes a score with the source `judge` and the reason as the comment. A judge never scores a span that carries the tag `saga`.

If the ceiling of `saga.evals.key` is reached, judges pause, the alert `saga.evals.budget` is raised, and they continue in the next window from where they stopped.

### 11.4 The playground

A page of the panel. The browser calls Huginn's doors itself with the member's own token, so the cost is the member's and their ceilings apply. Choosing a model or a provider there uses the per-call wishes of `30-huginn.md` section 6.5, which a member's role may hold. "Open in the playground" on a trace fills it with that call's input.

## 12. Permissions

| Permission | owner | admin | developer | reader |
|---|---|---|---|---|
| `saga.traces.read`, `saga.config.read` | yes | yes | yes | yes |
| `saga.content.read` | yes | yes | yes | no |
| `saga.scores.write` | yes | yes | yes | no |
| `saga.evals.write` (datasets, experiments, judges, prompts, score configs, queues) | yes | yes | yes | no |
| `saga.share` | yes | yes | yes | no |
| `saga.config.write` (masks, alert rules) | yes | yes | no | no |
| `saga.export` | yes | yes | no | no |

Key scopes: `saga.ingest`, `saga.prompts.read`, `saga.traces.read`, `saga.content.read`.

## 13. Dashboards

Free dashboards are Grafana's, as a separate, unchanged service the chart may add (`saga.grafana.enabled`).

- It signs members in through Heimdall, as a tool client the deployment declares (`11-heimdall-build.md` section 12); Grafana has no accounts of its own. Roles map: `owner` and `admin` to Grafana's admin, `developer` to editor, `reader` to viewer. A user with no role is refused.
- Its one data source is ClickHouse with the read-only user of section 7.1. No content is reachable.
- Saga ships dashboards as files in its repository (`dashboards/`): cost, calls, tokens, latency, time to first byte and error rate, each by name, model, provider, user, group, key and tag; cache hits; guards fired; scores over time; the state of routes.
- The panel links to it. Without Grafana, the panel's overview page still shows four fixed charts from `GET /saga/v1/overview`: calls, cost, error rate and latency over the chosen time.

## 14. The queue

Published by Saga: `odin.saga.settings.declared`; `odin.saga.alert.raised` and `.cleared` (keys: `saga.rule.<id>`, `saga.evals.budget`, `saga.ingest.behind`, `saga.ingest.dropped`); `odin.saga.experiment.finished`; `odin.saga.share.created` and `.ended`; `odin.saga.export.made`.

Listened to: the command `odin.cmd.saga.trace`; `odin.odin.setting.changed`; `odin.heimdall.group.deleted` (the group leaves the filters of review queues); `odin.heimdall.user.deleted`, on which the content, the media and the `user` of every span of that user are removed, and that user's scores of the source `user`.

## 15. Settings

| Name | Type | Default | Limits |
|---|---|---|---|
| `saga.capture` | text | none; the installer asks | `facts`, `content` |
| `saga.capture.names` | list | empty | pairs of a name and a level |
| `saga.content.max_kb` | number | 256 | 16 to 4096 |
| `saga.media.max_mb` | number | 64 | 1 to 1024 |
| `saga.keep.content_days` | number | 90 | 1 to 3650 |
| `saga.keep.facts_days` | number | 400 | at least `content_days` |
| `saga.share.hours` | number | 24 | 1 to 168 |
| `saga.evals.key` | secret | unset | |
| `saga.evals.parallel` | number | 4 | 1 to 64 |
| `saga.grafana.enabled` | bool | false | |

## 16. Limits and failure

| If | Then |
|---|---|
| ClickHouse is down | traces wait in the queue up to 24 hours, then are dropped and counted (`saga.ingest.dropped`); reading answers `503 store_unavailable`; calls to models are unaffected |
| The ingest service is behind | the alert `saga.ingest.behind` when the oldest waiting trace is older than 5 minutes; more copies of the service catch up |
| The queue is down | the gateway drops traces and counts them; calls are unaffected |
| The object store is down | media are not kept; the trace is written with a note in `cut` |
| The cache is emptied | share links end; published prompts are rewritten within 60 seconds |
| `saga.evals.key` is unset, refused or at its ceiling | experiments and judges stop; everything else works |

## 17. Error codes

| Code | Status | Meaning |
|---|---|---|
| `store_unavailable` | 503 | `90-errors.md`; here the trace store |
| `trace_not_found` | 404 | also for a trace the caller may not see, and for an ended link |
| `content_not_kept` | 409 | the action needs content and the level is `facts` |
| `evals_key_missing` | 409 | section 11.1 |
| `media_type_refused` | 415 | section 6 |
| `media_too_large` | 413 | |
| `span_invalid` | 400 | `details` names the span and the field |
| `prompt_not_found` | 404 | |

## 18. Tasks

All in the repository `saga`. Each task's full card is in `41-saga-build.md` section 12; this table is the summary.

| # | Task | Read | Done when |
|---|---|---|---|
| S.1 | The skeleton, the tables of both stores, the two ClickHouse users | 3, 7 | migrations run twice change nothing; the read-only user cannot select `input` |
| S.2 | Ingest from the queue: facts, replacing repeats, batches | 5.2, 7.1 | a message delivered twice is one row; 10,000 traces are written in batches; a stopped store loses nothing within 24 hours |
| S.3 | Content, the cut and the masks | 5.4, 5.5 | each mask detector is tested on input and output; a masked value is in no table and no log; at the level `facts` no content column is ever filled |
| S.4 | In Huginn's gateway: the trace command, the trace headers, lifting media | 5.2, 6 point 3; `30-huginn.md` | each row of the lifting table is tested; a call's answer is byte for byte the same with capture on and off; a stopped queue fails no call |
| S.5 | A program's spans, scores and media upload | 5.3, 6 point 4 | a user's token cannot write another user's span; at `facts`, content from a program is dropped |
| S.6 | The OpenTelemetry route | 5.3 | traces sent by a standard OpenTelemetry library appear with model, tokens and messages in the right columns; protobuf and JSON both |
| S.7 | Reading: traces, the tree, sessions, users, views | 8.1, 8.2 | a caller without `saga.content.read` gets no content field at all; every filter is tested |
| S.8 | Search | 8.1 | a word of an output finds its trace within a minute of writing; a masked word finds nothing |
| S.9 | Serving media | 6 point 6 | a film can be sought by ranges; the headers are present; a type outside the list is refused |
| S.10 | The live stream and the overview | 8.1, 13 | a span appears on the stream within 2 seconds; the stream never carries content |
| S.11 | Alert rules | 8.3 | each measure raises and clears against prepared rows |
| S.12 | Share links | 8.4 | a link ends at its time and when ended by hand; a shared page holds no user id and no key id |
| S.13 | Score configs, scores from every source, review queues | 9 | a value outside a config's range is refused; a queue hands each item to one reviewer |
| S.14 | Prompts | 10 | a version never changes; a moved label is served within 60 seconds; the span records the prompt used |
| S.15 | Datasets and the export for training | 11.2 | items from traces are added without content passing through the service; the training export is accepted by a format checker |
| S.16 | Experiments | 11.1, 11.2 | a run against a fake provider fills every row, can be stopped and continued, and its calls carry the tag |
| S.17 | Judges | 11.3 | a judge scores at its sample rate, never scores a tagged span, pauses at the ceiling and continues |
| S.18 | Grafana: the client, the data source, the dashboards | 13 | each shipped dashboard loads against prepared rows; a query for `input` through the data source is refused |
| S.19 | Retention and the deletion of a user | 5.4, 6 point 7, 14 | content and media are gone at their time; a deleted user's content, media and id are gone from every table |
| S.20 | The failure table | 16 | each row is reproduced in a test |

Stop and ask the owner if a task would keep content at the level `facts`, slow or fail a call for the sake of a trace, or let content be read without `saga.content.read`.

## 19. Chosen by the designer, open to the owner

1. Saga's ingest speaks the OpenTelemetry protocol itself, using the OpenTelemetry project's own Go packages, instead of running a separate Collector in front. A Collector cannot check Odin's keys or apply the masks. An installation may still place its own Collector before it.
2. Content travels from the gateway to Saga on the queue, kept at most 24 hours. This and the mail command are the only messages that may hold content.
3. The gateway writes media straight to Saga's path in the object store.
4. Saga calls models through Huginn's public doors with a key the owner makes; that key's ceiling is the evaluation budget.
5. The playground runs in the member's browser on the member's own token.
6. Grafana reads through a user that cannot see content.
7. Prompts are in rqlite, published in the cache.
8. The defaults of retention, cuts and limits.
9. A reader sees facts and never content.

## 20. Later

- A user's own traces and feedback in Draupnir.
- Judges that compare two answers; human comparison of two runs.
- Annotation of a part of an answer.
- Sampling of traces at very high volume.
- A separate Collector in the chart.

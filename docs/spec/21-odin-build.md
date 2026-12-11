# Odin specification, 21: Odin, the build file

`20-odin.md` says what the product Odin is and why. This file says exactly what to build: files, tables, cache values, every route with its request and answer, the background work, and the tasks as cards.

Read `00-foundations.md`, `01-engineering.md` and `20-odin.md` first. Where this file and `20-odin.md` differ, stop and ask.

## 1. Files

The repository `odin` holds two things: the shared packages of `01-engineering.md` section 5 under `pkg/`, and the product Odin.

```
odin/
  pkg/                              ids, errs, httpx, credential, authz, rq, migrate, cache, queue, ch, blob,
                                    sealer, settings, logx, testkit, netguard, install, version, detect
  cmd/odin/main.go
  settings.go                       the settings of 20-odin.md section 13, the resource fields, and odin.portal.*
  internal/
    app/app.go
    domain/                         ids.go, setting.go (types, limits, validation), resource.go, alert.go, webhook.go
    store/                          setting.go, setting_def.go, constraint.go, install.go, webhook.go, alert.go, recipient.go
    publish/                        the cache entries odin:settings:<product>, odin:install, and their upkeep
    resources/                      one tester per resource: objectstore.go, tracestore.go, mail.go, keyservice.go, boot.go
    config/                         the service `config`: routes.go, settings.go, resources.go, install.go, public.go
    events/                         the service `events`: routes.go, record.go, webhooks.go, deliver.go, alerts.go
    mail/                           the service `mail`: consume.go, template.go, smtp.go, builtin.go
  migrations/0001_init.sql
  migrations/clickhouse/0001_event.sql
  openapi.yaml
```

Three shared packages are defined here because Odin's tasks build them:

- **`netguard`**: `Check(ctx, rawURL string, allowPrivate bool) error` and `Dialer(allowPrivate bool) *net.Dialer`. `Check` parses the address, requires `https` (or `http` when `allowPrivate` and the host is private), resolves the host, and refuses if **any** resolved address is: loopback, link-local (`169.254.0.0/16`, `fe80::/10`), the metadata addresses `169.254.169.254` and `fd00:ec2::254`, unspecified, multicast, or, unless `allowPrivate`, private (`10/8`, `172.16/12`, `192.168/16`, `fc00::/7`, `100.64/10`). `Dialer` makes the same check on the address actually connected to, so that a name that resolves differently the second time is still refused. Every outgoing request to an address a member typed (a webhook, a provider, an issuer, a resource) uses an HTTP client built on `Dialer`. Redirects are not followed.
- **`install`**: `State(ctx) (State, error)` reads `odin:install` from the cache with a memory copy of 5 seconds; the `Installed` middleware of `httpx` uses it; `CheckSetupCode(ctx, code string) bool` compares in constant time with the published hash.
- **`detect`**: the detectors `email`, `phone`, `card`, `iban`, `ip_address`, `words`, `regex`, `max_chars` of `30-huginn.md` section 9.1, used by Huginn's guards and Saga's masks. `Find(text string, d Detector) []Span`, `Mask(text string, ds []Detector) string`. Regular expressions are Go's `regexp` (RE2 syntax, linear time).

## 2. Tables

`migrations/0001_init.sql`; every table `STRICT`, with `tenant_id TEXT NOT NULL` (left out below).

```sql
CREATE TABLE odin_setting_def (
  name TEXT PRIMARY KEY, product TEXT NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('bool','number','text','list','map','secret')),
  default_value TEXT NOT NULL, limits TEXT NOT NULL DEFAULT '{}',
  write_role TEXT NOT NULL CHECK (write_role IN ('admin','owner')),
  public INTEGER NOT NULL DEFAULT 0, declared_at INTEGER NOT NULL
) STRICT;
CREATE INDEX odin_setting_def_product ON odin_setting_def (product);

CREATE TABLE odin_setting (
  name TEXT PRIMARY KEY, value TEXT NOT NULL, version INTEGER NOT NULL,
  updated_by TEXT NOT NULL, updated_at INTEGER NOT NULL, created_at INTEGER NOT NULL
) STRICT;

CREATE TABLE odin_constraint (product TEXT NOT NULL, kind TEXT NOT NULL, names TEXT NOT NULL, PRIMARY KEY (product, kind, names)) STRICT;

CREATE TABLE odin_product_need (product TEXT NOT NULL, resource TEXT NOT NULL, PRIMARY KEY (product, resource)) STRICT;

CREATE TABLE odin_install (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  state TEXT NOT NULL CHECK (state IN ('fresh','setup','installed')),
  setup_code_hash TEXT, setup_code_used_at INTEGER,
  steps TEXT NOT NULL DEFAULT '{}',
  version TEXT NOT NULL, upgrading_to TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, installed_at INTEGER
) STRICT;

CREATE TABLE odin_webhook (
  id TEXT PRIMARY KEY, url TEXT NOT NULL, secret_sealed TEXT NOT NULL, types TEXT NOT NULL DEFAULT '[]',
  enabled INTEGER NOT NULL DEFAULT 1, failing_since INTEGER, version INTEGER NOT NULL DEFAULT 1,
  created_by TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
) STRICT;

CREATE TABLE odin_alert (
  id TEXT PRIMARY KEY, key TEXT NOT NULL UNIQUE, product TEXT NOT NULL,
  severity TEXT NOT NULL CHECK (severity IN ('info','warning','critical')),
  state TEXT NOT NULL CHECK (state IN ('open','acknowledged','closed')),
  first_at INTEGER NOT NULL, last_at INTEGER NOT NULL, last_sent_at INTEGER, count INTEGER NOT NULL DEFAULT 1,
  data TEXT NOT NULL DEFAULT '{}', acknowledged_by TEXT, closed_at INTEGER,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
) STRICT;
CREATE INDEX odin_alert_state ON odin_alert (state, last_at DESC);

CREATE TABLE odin_alert_recipient (user_id TEXT PRIMARY KEY, role TEXT NOT NULL, updated_at INTEGER NOT NULL) STRICT;
```

`map` is a type this file adds to `20-odin.md` section 5.2: a JSON object of text to text, used for a text per language (`70-draupnir.md` section 4). `public` marks a setting that the routes `brand` and `portal` may answer without a credential. `odin_product_need` records which resources a product declared it needs.

`migrations/clickhouse/0001_event.sql`:

```sql
CREATE TABLE IF NOT EXISTS odin.event (
  id String, at DateTime64(3, 'UTC'), type LowCardinality(String), product LowCardinality(String),
  actor_kind LowCardinality(String), actor_id String, ids Array(String), data String, tenant String
) ENGINE = ReplacingMergeTree ORDER BY (toDate(at), type, id) TTL toDateTime(at) + INTERVAL 400 DAY;
```

`ids` holds every string value found anywhere in `data` that has the form of an id (`^[a-z]{3}_[0-9a-hjkmnp-tv-z]{26}$`); the filter "subject id" is `has(ids, ?)`. A repeated message has the same `id` and is merged away; reads use `FINAL`. The `TTL` is set again when `odin.events.keep_days` changes (`ALTER TABLE ... MODIFY TTL`).

## 3. Values in the cache

| Key | Value | Life |
|---|---|---|
| `odin:settings:<product>` | `{"v":1,"version":<the highest setting version in it>,"values":{"<name>":{"value":...,"version":n}}}`. A `secret` value is `{"sealed":"..."}` or `null` when unset | none; rewritten every 60 seconds |
| `odin:install` | `{"v":1,"state","setup_code_hash","version","upgrading_to","tenant"}`; `setup_code_hash` is absent once the code is used | none; rewritten every 60 seconds |
| `odin:brand`, `odin:portal` | the bodies of the two public routes | none; rewritten on change and every 60 seconds |
| `odin:whd:<webhook id>` | a list of the last 100 deliveries, each `{"id","event","type","at","status","duration_ms","try"}` | 30 days |
| `odin:mail_seen:<request id>` | 1 | 2 hours |
| `odin:mail_rate:<hex SHA-256 of the address>:<hour>` | a counter | 2 hours |
| `odin:lock:<name>` | a holder's id, for work only one copy should do | 60 seconds, renewed |
| `odin:service:<product>:<service>:<copy>` | the release that copy runs (`80-migrations.md` section 3) | 30 seconds |

## 4. Settings

### 4.1 Declaring

At start `settings.Start` publishes `odin.<product>.settings.declared` with:

```json
{ "product": "huginn", "release": "0.2.1",
  "settings": [ { "name": "huginn.call.timeout_seconds", "type": "number", "default": 600, "min": 30, "max": 3600, "write_role": "admin" } ],
  "constraints": [ { "kind": "at_least_one_true", "names": ["..."] } ],
  "resources": ["object_store", "trace_store"] }
```

The config service, on each declaration (in one `Exec`): replaces the rows of `odin_setting_def`, `odin_constraint` and `odin_product_need` of that product; keeps rows of `odin_setting` whose definition disappeared (they are ignored and listed to the owner as "no longer used"); then republishes the product's entry. A declaration from an older release than the one last seen for that product is ignored, so that old and new copies during an upgrade do not fight; the release is kept in the cache under `odin:declared:<product>`.

### 4.2 Validating a value (`domain.Validate(def, value)`)

| Type | Rule |
|---|---|
| `bool` | JSON `true` or `false` |
| `number` | an integer within `min` and `max` |
| `text` | a string of at most 2000 characters; if `allowed` is set, one of it; if `format` is set (`url`, `hex_color`, `timezone`, `bcp47`, `name`), it fits |
| `list` | an array of at most `max_items` (default 50) strings, each as `text` |
| `map` | an object of at most 50 keys, keys and values as `text` |
| `secret` | a string of 1 to 8192 bytes |

Then every constraint of the product is checked against the values as they would be after the write. A failure is `400 setting_invalid` with `details: {"name","rule"}`.

### 4.3 Which value wins, and the entry

`publish.Entry(product)` builds the entry: for each definition of the product, the locked value if the locked file has the name, else the row of `odin_setting`, else the default. The locked file (`ODIN_LOCKED_SETTINGS_FILE`) is a JSON object of names to values, read at start and validated like a write; a wrong value stops the config service with a message that names it.

For each resource the product needs, the resource's settings (`odin.resource.<name>.<field>`) are added to the entry under their own names.

**Secrets.** A secret is kept in `odin_setting` sealed with `odin-odin-settings` (aad `odin/setting/<name>`). To publish it for a product, the config service opens it and seals it again with that product's key `odin-<product>-settings` (aad `settings/<name>`). The key service's policy therefore gives Odin's config service `encrypt` on every `odin-<product>-settings` key, and `encrypt` and `decrypt` on `odin-odin-settings`; each product has `decrypt` on its own. The plain value exists only in the config service's memory during that step. The re-sealed value is kept in the config service's memory per (name, version), so that the 60-second rewrite does not call the key service.

### 4.4 Routes of settings

`Setting`: `{"name","product","type","value","default","limits":{"min","max","allowed","format","max_items"},"write_role","locked","is_set","version","updated_by","updated_at"}`. For a `secret`, `value` and `default` are always `null` and `is_set` says whether one is stored.

| Route | Request | Answer and rules |
|---|---|---|
| `GET /odin/v1/settings` | `?product=` | `{"settings":[Setting]}`; not paged (a product has tens of settings) |
| `GET /odin/v1/settings/{name}` | | `Setting`; `404 setting_unknown` |
| `PUT /odin/v1/settings/{name}` | `{"value","if_version"}` | `Setting`. Steps: the definition exists (`404 setting_unknown`); not locked (`409 setting_locked`); the caller's role is at least `write_role` (`403 forbidden`); validate; write `INSERT ... ON CONFLICT(name) DO UPDATE SET value=?, version=version+1 WHERE version = ?` (`if_version` 0 means "no row yet"); no row changed: `409 version_conflict` with `details.version`; republish the entry; publish `odin.odin.setting.changed` with `old` and `new` (left out for a `secret`) |
| `DELETE /odin/v1/settings/{name}` | `?if_version=` | `Setting` at its default. Validates the constraints with the default in place |

## 5. Resources

`Resource`: `{"name","kind":"boot" or "setting","fields":{...},"status":"ok","unset","failing","last_test":{"at","ok","cause"}}`. A secret field is answered as `{"is_set": true}`.

| Resource | Fields (settings `odin.resource.<name>.<field>`) | Test |
|---|---|---|
| `object_store` | `endpoint`, `region`, `bucket`, `access_key`, `secret_key` (secret), `path_style` (bool), `conditional_writes` (bool, set by the test) | put, get, conditional put of the same name (records whether the store refused it), delete, under `<tenant>/odin/selftest/<random>` |
| `trace_store` | `endpoint`, `database`, `user`, `password` (secret), `secure` (bool) | `CREATE TABLE`, insert, select, `DROP TABLE` on a table `odin_selftest_<random>` |
| `mail` | `host`, `port`, `user`, `password` (secret), `encryption` (`starttls`, `tls`, `none`), `from_address`, `from_name` | connects, signs in, and sends the mail `yggdrasil/test` to the caller's own address |
| `key_service` | boot: address and role shown | seals and opens a random value with `odin-odin-settings` |
| `rqlite`, `cache`, `queue` | boot: addresses shown without credentials | reads and writes one value under a self-test name |

| Route | Request | Answer |
|---|---|---|
| `GET /odin/v1/resources` | | `{"resources":[Resource]}` |
| `POST /odin/v1/resources/{name}/test` | the fields to try; a secret field left out means "the stored one" | `{"ok": true, "notes": {...}}`, or `422 resource_test_failed` with `details.cause` |
| `PUT /odin/v1/resources/{name}` | all fields | `Resource`. Runs the test first; on success writes every field's setting in one `Exec`, republishes the entries of every product that needs the resource, publishes `odin.odin.resource.changed` |

Causes: `no_address` (the name does not resolve or nothing listens), `refused` (the service answered with a refusal that is not about credentials), `wrong_credentials`, `timeout` (10 seconds), `not_allowed` (`netguard`). A test never returns the service's own error text.

A product reads a resource through `settings`: `Text("odin.resource.object_store.endpoint")` and `Secret(ctx, "odin.resource.object_store.secret_key")`. The shared packages `blob` and `ch` are opened from these and reopened when one changes (`OnChange`). While a needed resource is unset, the product's `/readyz` is true and the routes that need it answer `503 store_unavailable`.

## 6. The installer

`steps` in `odin_install` is a JSON object: for each step of `20-odin.md` section 6.2 its status `{"done": true, "at": ..., "locked": false}`.

**The setup code.** When the config service starts and finds no row in `odin_install`, it inserts the row with `state = 'fresh'`, a code of 20 characters from the alphabet `23456789ABCDEFGHJKLMNPQRSTUVWXYZ` shown as five groups of four, and its hex SHA-256. The code is printed once to standard output as the single line `odin setup code: XXXX-XXXX-XXXX-XXXX-XXXX`, outside `logx`. This is the one secret the system ever prints, by design; it is useless once used. Two copies starting at once: the insert has `id = 1`, so one wins and only that one prints. If the row exists in the state `fresh` and the code was never used, `odin config --new-setup-code` (run by an operator) replaces it and prints the new one.

| Route | Rule | Request | Answer |
|---|---|---|---|
| `GET /odin/v1/install` | public | | `{"state","version"}`; for the owner also `"steps": {...}` and `"required_missing": ["object_store", ...]` |
| `POST /odin/v1/install/check-address` | owner | | `{"ok": true}` or `422 resource_test_failed`. The service makes a random value, keeps it in the cache for 30 seconds, requests `<ODIN_BASE_URL>/odin/v1/install/ping?n=<value>` through the public address, and compares the answer |
| `GET /odin/v1/install/ping` | public, open during installation | `?n=` | the value kept for `n`, or `404` |
| `POST /odin/v1/install/steps/{step}` | owner | `{"done": true}` | the steps. For the steps that are only a confirmation: `key_service_warning`, `brand` |
| `POST /odin/v1/install/finish` | owner | | `{"state": "installed"}`, or `409 install_step_missing` with `details.missing` |

How each step becomes done: `owner` when `odin.heimdall.member.changed` arrives with the role `owner` (the state then moves from `fresh` to `setup`, and the setup code is marked used); `base_address` by a passed check; `key_service` by a passed test and the ticked warning; `object_store` and `trace_store` by a saved resource; `capture` when `saga.capture` has a value; `brand` by its confirmation; `mail` and `first_provider` are optional and never block.

Routes open while not installed (registered with `httpx.OpenDuringInstall()`): everything under `/odin/v1/install`, `/odin/v1/brand`, `/odin/v1/portal`, `/odin/v1/resources`, `/odin/v1/settings`; Heimdall's sign-in routes, `first-owner`, the OpenID Connect routes and `/heimdall/v1/me`. Each product marks its own in its `routes.go`.

**Public routes.** `GET /odin/v1/brand`: `{"name","logo_url","color"}`. `GET /odin/v1/portal`: an object of every setting declared `public` under `odin.portal.`, by its name without the prefix. Both are served from the cache entry with `Cache-Control: public, max-age=60`.

## 7. The record of events

One consumer, `odin-events-record`, on the stream `EVENTS`, all subjects. Its handler adds the message to a batch; a batch is inserted into `odin.event` after one second or 1,000 rows, and only then are its messages acknowledged. If the insert fails, none is acknowledged and all come again. A message whose envelope does not parse is dropped and counted (`odin_events_malformed_total`).

`GET /odin/v1/events?type=&actor=&id=&from=&to=&cursor=&limit=`: `{"events":[{"id","at","type","actor":{"kind","id"},"data"}],"next_cursor"}`, newest first; `type` is a prefix; the default range is the last 24 hours and the longest 31 days. `503 store_unavailable` when the trace store does not answer.

## 8. Webhooks

`Webhook`: `{"id","url","types","enabled","failing_since","version","created_by","created_at"}`.

| Route | Request | Answer and rules |
|---|---|---|
| `GET /odin/v1/webhooks` | | `{"webhooks":[Webhook]}` |
| `POST /odin/v1/webhooks` | `{"url","types"}` | `201 Webhook` and `"secret"` once (32 random bytes, base64url, with the prefix `whs_`). `netguard.Check`; at most 20; `types` are prefixes of event types, each at least a product's name |
| `PATCH /odin/v1/webhooks/{id}` | `{"version","url"?,"types"?,"enabled"?}` | `Webhook`. Enabling clears `failing_since` |
| `DELETE /odin/v1/webhooks/{id}` | | `204` |
| `POST /odin/v1/webhooks/{id}/secret` | | `{"secret"}` once; the old one stops at once |
| `POST /odin/v1/webhooks/{id}/test` | | `{"status","duration_ms"}`: sends an event of the type `odin.webhook.test` now, once, and answers what came back |
| `GET /odin/v1/webhooks/{id}/deliveries` | | `{"deliveries":[...]}` from the cache |

**Delivering.** A second consumer on `EVENTS`, `odin-events-webhooks`: for each message and each enabled endpoint whose `types` contains a prefix of the message's type, it publishes one work item on the stream `WEBHOOK` (subject `odin.cmd.odin.webhook`, kept 5 days): `{"delivery":"whd_...","webhook","event": <the envelope>}`. The item's dedupe id is `<event id>:<webhook id>`.

A third consumer, `odin-events-deliver`, handles one item: load the endpoint (skip if missing or disabled); open the secret; `POST` the envelope with the three headers of `20-odin.md` section 8 through a `netguard` client, time-out 10 seconds; record the delivery in `odin:whd:<id>`. On failure it asks the queue to redeliver after the next wait of 1 minute, 5, 30, 2 hours, 6, 12, 24 (the try number is the queue's delivery count); after the eighth try the item is dropped. On the first failure it sets `failing_since` if empty; on a success it clears it. A timer (one copy, under a lock) switches off every endpoint whose `failing_since` is more than 3 days old, publishes `odin.odin.webhook.disabled` and raises the alert.

The body is exactly the bytes that were signed. A receiver verifies by computing the HMAC over `<timestamp>.<body>` and refusing a timestamp more than 5 minutes old; this is written in the product's documentation with sample code.

## 9. Alerts

`Alert`: `{"id","key","product","severity","state","first_at","last_at","count","data","acknowledged_by"}`.

A consumer, `odin-events-alerts`, on every `odin.*.alert.raised` and `.cleared`:

- **raised**, `data: {"key","severity","data"}`: `INSERT ... ON CONFLICT(key) DO UPDATE` setting `count = count + 1`, `last_at`, `severity`, `data`, and `state = 'open'` (with `first_at` reset and `count = 1`) if it was `closed`. Deliver if the row is new, or was closed, or `last_sent_at` is older than `odin.alerts.repeat_hours`; then set `last_sent_at`. The message's id is recorded in the cache so that a repeat does not count twice.
- **cleared**: `state = 'closed'`, `closed_at`.
- **Deliver**: for each row of `odin_alert_recipient` whose role is in `odin.alerts.mail_roles`, publish a mail request with the template `yggdrasil/alert`, `to.user`, and `data: {"alert_key","severity","link": "<base>/console/alerts"}`. The alert's own message is already on `EVENTS`, so webhooks get it without more work.

`GET /odin/v1/alerts?state=&cursor=&limit=`: open first, then newest. `POST /odin/v1/alerts/{id}/acknowledge`: sets `acknowledged` and the caller's id; an acknowledged alert is not mailed again until it was closed and raised anew.

`odin_alert_recipient` is kept by a consumer of `odin.heimdall.member.changed` (upsert, or delete when `role` is empty) and of `odin.heimdall.user.deleted`.

## 10. Mail

One consumer, `odin-mail-send`, on the stream `MAIL`. For one request:

1. Past `expires_at`: drop, count. `SET odin:mail_seen:<id> NX`: if it existed, acknowledge and stop.
2. Resolve the address and the language: for `to.user`, read `heimdall:mail:<user>` (missing: drop, publish `mail.failed` with `reason = "no_address"`) and open `address_sealed`; for `to.address_sealed`, open it; the language is the record's `locale`, else the request's `lang`, else `odin.portal.default_language`.
3. The hourly limit per address (`odin:mail_rate:`): over it, drop, count, publish `mail.failed` with `reason = "rate"`.
4. Fetch the template: `GET <internal address of the front end>/_mail/<mail>?lang=<tag>` with `If-None-Match`; time-out 3 seconds; the answer is kept in memory by (front end, mail, language) with its `ETag`. The internal addresses are the boot settings `ODIN_DRAUPNIR_INTERNAL_URL` and `ODIN_YGGDRASIL_INTERNAL_URL`.
5. Render: replace `{{name}}` with the value from `data` plus `brand_name`, `brand_logo_url`, `brand_color`, `base_url`. In `html` a value is HTML-escaped; in `subject` line breaks are removed. An unknown `{{name}}` is left out. Check the mail's required variables (`builtin.go` holds, per mail, the required names and a plain text per shipped language); if the template is missing, invalid or lacks a required variable in both parts: use the built-in text and raise `odin.mail.template_broken` with the template's name.
6. Send by SMTP (`net/smtp` with `crypto/tls`; `multipart/alternative` with the text part first), time-out 20 seconds. Headers: `From`, `To`, `Subject`, `Date`, `Message-ID` (`<request id>@<host of the base address>`), `Auto-Submitted: auto-generated`.
7. A temporary failure (a network fault, or an SMTP answer of class 4): delete `odin:mail_seen`, ask for redelivery after 1, 5, then 15 minutes while `expires_at` allows. A permanent failure (class 5): publish `mail.failed` with `reason = "refused"`.
8. Publish `odin.odin.mail.sent`.

The mail resource unset: drop, count (`odin_mail_dropped_total{reason="not_set_up"}`).

Nothing in a log, an event or a metric names an address, a subject or a value of `data`.

## 11. Background work, one copy at a time

Each takes `odin:lock:<name>` with `SET NX EX 60` and renews it; a copy that does not hold the lock skips.

| Name | Every | Does |
|---|---|---|
| `publish` (config) | 60 s | rewrites every `odin:settings:<product>`, `odin:install`, `odin:brand`, `odin:portal` |
| `webhook-disable` (events) | 10 min | section 8 |
| `event-ttl` (events) | on change of `odin.events.keep_days` | the `TTL` of `odin.event` |
| `keyservice-backup-check` (config) | 1 h | raises `odin.key_service.backup_failed` when the newest backup object of the bundled key service is older than 26 hours; skipped for a customer's own key service |

## 12. Tasks

Each card follows `01-engineering.md` section 9.

### O.1 `sealer` and the development key service
- **Needs:** H.0.
- **Read:** `20-odin.md` section 4; `01-engineering.md` section 5.7.
- **Files:** `pkg/sealer/*`; in the workspace, `dev/keyservice/init.sh`, which enables transit and makes every key and policy of `20-odin.md` section 4 point 4 and of section 4.3 here.
- **Do:** 1. Sign-in by service account, and by token file for development. 2. `Seal` and `Open` over the transit routes, with the `aad` rule. 3. The token is renewed before it ends.
- **Tests:** `TestSealOpen_RoundTrip`; `TestOpen_WrongAAD_Fails`; `TestOpen_OtherProductsKey_Refused` (integration: Heimdall's policy cannot open `odin-huginn-providers`); `TestMailAddress_EncryptOnly` (integration); `TestKeyServiceDown_503_NoFallback`; `TestNoKeyMaterialInLogs`.
- **Stop if:** any code path would hold a sealing key.

### O.2 The config service: settings
- **Needs:** H.0, O.1.
- **Read:** `20-odin.md` section 5; this file sections 2, 3, 4.
- **Tests:** `TestValidate_<type>` for each row of 4.2; `TestConstraint_AtLeastOneTrue`; `TestDeclare_ReplacesDefs_KeepsValues`; `TestDeclare_OlderReleaseIgnored`; `TestPut_StaleVersion`; `TestPut_Locked`; `TestPut_OwnerOnly`; `TestPut_PublishesChange_WithoutSecretValues`; `TestEntry_Precedence` (locked, row, default); `TestSecret_ResealedForProduct` (integration: Huginn's policy opens it, Saga's does not); `TestSecret_NeverInAnswerLogOrEvent`; `TestLockedFile_WrongValueStopsStart`; `TestDelete_BackToDefault`.

### O.3 The shared package `settings`
- **Needs:** O.2.
- **Read:** `20-odin.md` section 5.5; `01-engineering.md` section 5.8.
- **Tests:** `TestChange_ReachesServiceWithin2s` (integration); `TestQueueStopped_Within60s` (integration); `TestCacheEmptied_KeepsValues` (integration); `TestNotReadyBeforeFirstRead`; `TestOnChange_Called`; `TestSecret_OpenedAndHeld60s`; `TestUndeclaredName_PanicsInTests`.

### O.4 Resources and `netguard`
- **Needs:** O.2.
- **Read:** `20-odin.md` section 6.1; this file sections 1 and 5.
- **Tests:** `TestNetguard_<each refused range>`; `TestNetguard_RebindRefusedAtDial`; `TestNetguard_NoRedirects`; per resource, `TestResource_<name>_OK` (integration) and one test per cause; `TestPut_SavesOnlyAfterPassingTest`; `TestSecretField_NeverAnswered`; `TestNeed_CopiedIntoProductEntry`; `TestObjectStore_RecordsConditionalWrites` (integration: the result is written to `docs/measurements.md` in the workspace, and told to the owner).

### O.5 The installer
- **Needs:** O.2, O.4; H.9 for the end-to-end test.
- **Read:** `20-odin.md` section 6.2; this file section 6; foundations section 6.5.
- **Tests:** `TestFresh_EveryOtherRouteIs503` (walks every registered route of the product); `TestSetupCode_PrintedOnce_TwoCopies` (integration); `TestSetupCode_WorksOnce`; `TestOwnerEvent_MovesToSetup`; `TestFinish_RefusesWhileRequiredMissing` (one case per required step); `TestLockedStep_ShownDone`; `TestCheckAddress`; `TestInstallState_PublishedAndRefilled` (integration).

### O.6 The record of events
- **Needs:** O.4 (the trace store).
- **Read:** `20-odin.md` section 7; this file sections 2 and 7.
- **Tests:** `TestRecord_RepeatedMessageOnce` (integration); `TestRecord_BatchAckOnlyAfterInsert`; `TestRecord_StoreDown_NothingLost` (integration: stop ClickHouse, publish, start, all rows present); `TestEvents_FilterByIdInData`; `TestEvents_RangeLimits`; `TestCommandsAreNotRecorded`.

### O.7 Webhooks
- **Needs:** O.6.
- **Read:** `20-odin.md` section 8; this file section 8.
- **Tests:** `TestSignature_VerifiesInReceiver`; `TestRetry_Schedule` (with the test clock: tries at each wait, then dropped); `TestDisable_After3Days_RaisesAlert`; `TestTypes_PrefixMatch`; `TestNetguard_AtSaveAndAtDelivery`; `TestSecret_ShownOnce`; `TestDeliveries_KeepLast100_NoBody`; `TestLimit20`.

### O.8 Alerts
- **Needs:** O.6; O.9 for the mail (until then the test reads the mail request from the queue).
- **Tests:** `TestRaise_RepeatNotDeliveredTwice`; `TestRaise_AfterRepeatHours_DeliveredAgain`; `TestClear_Closes_ThenRaiseIsNew`; `TestRecipients_FollowMemberEvents`; `TestMailRoles`; `TestAcknowledge_StopsMail`; `TestAlertMessage_HoldsNoSentence`.

### O.9 The mail service
- **Needs:** O.4 (the mail resource); the templates of Y.17 and D.11 are not needed: tests serve templates from a test server.
- **Read:** `20-odin.md` section 10; this file section 10.
- **Tests:** one test per template of the table (integration: the mail arrives in the development mail box with the right variable); `TestTemplate_MissingVariable_FallsBack_RaisesAlert`; `TestTemplate_Unreachable_FallsBack`; `TestRequestTwice_SentOnce`; `TestExpired_Dropped`; `TestRate_PerAddress`; `TestTemporaryFailure_Retried`; `TestLanguage_Order` (record, request, default); `TestEscaping_HtmlAndSubject`; `TestNoAddressInLogsEventsMetrics`.

### O.10 The failure table
- **Needs:** all above.
- **Do:** one integration test per row of `20-odin.md` section 14.

Cards that list only tests still follow the full form: the files are those of section 1 named after the section under "Read", and "Do" is to build what that section says in the order it is written.

# Odin specification, 20: Odin

The product Odin is the core of an installation: the key service every secret is sealed with, the settings of every product, the installer, the record of what happened, calls to the tenant's server, alerts, and mail.

It rests on `00-foundations.md`. Decided with the owner on 2026-12-11; section 17 lists what the designer chose alone and the owner may change.

The exact tables, cache values, requests, answers and task cards are in `21-odin-build.md`. A builder reads both.

## 1. Goal and limits

Odin does:

- hold every setting that can change, and hand a change to every service without a restart;
- say which outside systems the installation uses, and test each;
- run the installer of a fresh installation;
- keep the record of events, deliver them to the tenant's server (webhooks), and deliver alerts;
- send mail on behalf of every product.

Odin does not:

- hold a sealing key itself. Every secret is sealed by the key service (section 4);
- build the HTML of a mail. Templates live with the front ends (section 10);
- decide when an alert is raised. The product that knows the number raises it (section 9);
- change the deployment. It never writes to the cluster.

## 2. Services

One program, `odin`, with three run modes.

| Service | Run as | Duty |
|---|---|---|
| config | `odin config` | settings, resources, the installer, the published records |
| events | `odin events` | the record of events, webhooks, alerts |
| mail | `odin mail` | takes mail requests from the queue and sends them |

| Path prefix | Service |
|---|---|
| `/odin/v1/settings`, `/odin/v1/resources`, `/odin/v1/install`, `/odin/v1/brand`, `/odin/v1/portal` | config |
| `/odin/v1/events`, `/odin/v1/webhooks`, `/odin/v1/alerts` | events |

The mail service has no public route.

## 3. Ids

| Prefix | Record |
|---|---|
| `tnt` | the tenant |
| `evt` | an event (the id of a queue message) |
| `whk` | a webhook endpoint |
| `whd` | one delivery to an endpoint |
| `alr` | an alert |
| `mlr` | a mail request |

## 4. The key service

1. Every secret at rest is sealed by a key service that speaks the Vault API: its **transit** engine. No sealing key is ever in a file, an environment variable or a table.
2. An installation uses one of two:
   - **the bundled one**: OpenBao (licence MPL 2.0), started by the chart, unsealed automatically at every start from an unseal secret the chart keeps in a Kubernetes Secret. This is the default;
   - **the customer's own**: a Vault or OpenBao the customer runs. The installer takes its address and the name of the role each service signs in with.
3. A service signs in with its Kubernetes service account. There is no long-lived token.
4. **One named key per product and purpose**, `odin-<product>-<purpose>`: for example `odin-heimdall-secrets`, `odin-heimdall-signing`, `odin-huginn-providers`, `odin-muninn-users`, `odin-odin-settings`, `odin-mail-address`. A product's policy allows `encrypt` and `decrypt` on its own keys only. Two exceptions: every product may `encrypt` (not `decrypt`) with `odin-mail-address`, so that it can seal an address for the mail service; and Odin's config service may `encrypt` (not `decrypt`) with each product's key `odin-<product>-settings`, so that it can hand a secret setting to that product (section 5.5).
5. The shared package `sealer` is the only code that speaks to the key service. It offers `Seal(key, plaintext)` and `Open(key, ciphertext)`, and nothing that returns a key.
6. **What "the key never leaves" means here.** Small secrets are sealed and opened by the key service on every use. Two things are opened once into a service's memory because they are used on every request: Heimdall's token signing key, and the data key of a user's file while Muninn reads or writes it. Neither is ever written anywhere unsealed.
7. **What an installation must keep safe.** The bundled key service's own data is on a persistent volume and is copied to the object store once a day. Without that data, or without the unseal secret, nothing sealed can be opened again. The installer shows this warning and the owner must tick it.
8. If the key service is unreachable, a service that needs to open a secret answers `503 key_service_unavailable`. It never falls back to another way.

How the bundled one is unsealed (OpenBao's own automatic seal, or a job of the chart) is chosen when the chart is written (`docs/design/03-deployment.md`).

## 5. Settings

### 5.1 Two kinds

| Kind | Examples | Kept in | Changed by |
|---|---|---|---|
| boot | the base address; the addresses of rqlite, the cache, the queue and the key service | the environment, set by the chart | a new deployment |
| setting | everything else | Odin's config service | the panel, without a restart |

A service cannot read a setting before it reaches rqlite, the cache, the queue and the key service. That is why exactly those four addresses are boot values and no others.

### 5.2 A product declares its settings

Each product's program holds a list of its settings: name, type (`bool`, `number`, `text`, `list`, `map`, `secret`), default, limits (least, most, allowed values), who may write it (`admin` or `owner`), and constraints across settings of the same product. One kind of constraint exists: `at_least_one_true` over a list of names.

At start a service publishes the list on `odin.<product>.settings.declared`. The config service keeps the newest list per product in `odin_setting_def` and refuses a write that breaks a limit or a constraint. A setting that no list declares cannot be written.

### 5.3 Tables in rqlite

**`odin_setting_def`**: `name` (primary key), `product`, `type`, `default_value`, `limits` (JSON), `write_role`, `declared_at`.

**`odin_setting`**: `name` (primary key), `value` (JSON; for a `secret`, the value sealed with the key `odin-odin-settings`, never the plain value), `version` (a number that grows by one at each write), `updated_by`, `updated_at`.

**`odin_constraint`**: `product`, `kind`, `names` (JSON).

### 5.4 Which value wins

1. A value in the **locked file**: the chart may give the config service a file of names and values (`ODIN_LOCKED_SETTINGS_FILE`). Such a setting is shown in the panel as "set by the deployment" and a write answers `409 setting_locked`.
2. Otherwise the row of `odin_setting`.
3. Otherwise the declared default.

### 5.5 How a service reads its settings

The config service publishes, in the cache, the entry `odin:settings:<product>`: a map of every setting of that product to its present value and version. A `secret` is in the map only in a sealed form. The config service keeps it sealed with `odin-odin-settings`; to publish it, it opens the value and seals it again with the product's key `odin-<product>-settings`, which only that product can open. The plain value rests nowhere.

1. At start a service reads its product's entry. Until it has, `/readyz` fails.
2. On each write the config service updates the entry and publishes `odin.odin.setting.changed` with the name and the version. A service applies it at once.
3. A service also reads the entry again every 60 seconds, so that a lost message heals.
4. The config service rewrites every entry every 60 seconds, so that an emptied cache heals.

So a change takes effect within a second or two, and within 60 seconds in the worst case.

### 5.6 Routes

| Route | Permission | Does |
|---|---|---|
| `GET /odin/v1/settings?product=` | `odin.settings.read` | every setting with its value, default, limits, whether locked; a `secret` shows only whether it is set |
| `PUT /odin/v1/settings/{name}` | `odin.settings.write`; a setting with `write_role = owner` needs the owner | writes; takes `if_version` and answers `409 version_conflict` if it is stale |
| `DELETE /odin/v1/settings/{name}` | the same | back to the default |

Every write publishes `odin.odin.setting.changed` with the actor. The record of events (section 7) is therefore the history of every setting; the old and new values are in it, except for a `secret`.

## 6. Resources and the installer

### 6.1 Resources

A resource is an outside system. Each has fields, a test that changes nothing lasting, and a status.

| Resource | Kind | Fields | Test |
|---|---|---|---|
| rqlite, cache, queue, key service | boot | shown, not editable | reads and writes one value; seals and opens one value |
| Object store | setting | address, region, bucket, access key, secret key | writes, reads and removes one object |
| Trace store | setting | address, database, user, password | creates and drops one table |
| Mail | setting | host, port, user, password, encryption, the sender's address and name | sends one message to the caller's own address |

Their values are ordinary settings of Odin (`odin.resource.<name>.<field>`), the passwords of type `secret`. A product learns a resource's values from its own settings entry: the config service copies the resource settings a product declared it needs into that product's entry, with each secret sealed again under that product's key `odin-<product>-settings`.

| Route | Permission |
|---|---|
| `GET /odin/v1/resources` | `odin.settings.read` |
| `POST /odin/v1/resources/{name}/test` (with values not yet saved) | `odin.settings.write` |
| `PUT /odin/v1/resources/{name}` (tests first, saves only if the test passes) | `odin.resources.write` (owner) |

The address a test or a webhook calls is checked by the shared package `netguard`: no loopback, link-local or metadata address ever; a private address only if `odin.net.allow_private` is on (it is on by default, since an installation often reaches its stores inside its own network, and may be switched off).

### 6.2 The installer

The row `odin_install` also holds the installed release and `upgrading_to` (`80-migrations.md` section 2).

**States:** `fresh` (no owner) to `setup` (an owner exists, a required step is not ready) to `installed`. The state is the row `odin_install` and is published in the cache as `odin:install`.

While the state is not `installed`, every service of every product answers `503 not_installed` on every route except health, the installer's routes, sign-in, and the routes a step names.

**The setup code.** At its first start the config service makes a setup code, writes it once to its own log and keeps only its hash. The chart's notes say where to read it. Without it, the first stranger to reach a fresh installation would become its owner. The code works once, only in the state `fresh`, and its hash is published in `odin:install` so that Heimdall can check it (`10-heimdall.md` section 6.10).

**Steps:**

| # | Step | Required | Done by calling |
|---|---|---|---|
| 1 | The owner: the setup code, an email address, a password | yes | Heimdall's first-owner route |
| 2 | The base address answers from outside | yes | `POST /odin/v1/install/check-address` |
| 3 | The key service: a value is sealed and opened; the warning of section 4 point 7 is ticked | yes | `POST /odin/v1/resources/key-service/test` |
| 4 | Object store | yes | section 6.1 |
| 5 | Trace store | yes: Huginn's record of usage, Saga's traces and the record of events live in it | section 6.1 |
| 5b | Whether the content of calls is kept: `facts` or `content`, with one line that says what each means. No choice is made for the owner | yes | the setting `saga.capture` (`40-saga.md` section 5.1) |
| 6 | Mail | no; without it the mail ways of sign-in are off | section 6.1 |
| 7 | The installation's name, logo and colour | yes | settings `odin.brand.*` |
| 8 | A first model provider | no | Huginn's routes |
| 9 | Done | | `POST /odin/v1/install/finish`, which refuses while a required step is not ready |

A step whose values are in the locked file is shown as "set by the deployment" and is already done.

The pages are in Yggdrasil. After the installation the same resource steps are the page "Resources".

`GET /odin/v1/install` is public and answers only the state and, for a signed-in owner, each step's status.

`GET /odin/v1/brand` is public and answers the values of `odin.brand.*`: the name, the logo's address and the colour. The front ends read it before sign-in.

`GET /odin/v1/portal` is public and answers the settings `odin.portal.*`, which the config service declares for the portal because the portal has no service of its own. They are listed in `70-draupnir.md` section 4.

## 7. The record of events

1. The events service follows every subject under `odin.` except the commands (`odin.cmd.>`) and writes one row per message to ClickHouse, table `odin.event`: `id`, `at`, `type`, `product`, `actor_kind`, `actor_id`, `data` (JSON).
2. It keeps the last id it wrote per subject, so that a repeat is written once.
3. Rows are kept `odin.events.keep_days` (default 400).
4. While the trace store is down the record waits in the queue; webhooks and alerts still work.

| Route | Permission | Does |
|---|---|---|
| `GET /odin/v1/events` | `odin.events.read` | filter by `type` (a prefix), `actor`, `subject id` (any id in `data`), `from`, `to`; newest first |

## 8. Webhooks

**`odin_webhook`** (rqlite): `id`, `url`, `secret_sealed`, `types` (a JSON list of type prefixes, such as `heimdall.user.`), `enabled`, `failing_since`, `created_by`, `created_at`.

1. Each message whose type matches an enabled endpoint is sent as `POST` with the queue's envelope as the body.
2. Headers: `odin-webhook-id` (the delivery's id), `odin-webhook-timestamp` (seconds), `odin-webhook-signature`: `v1=` and the hex HMAC-SHA256, keyed with the endpoint's secret, of `<timestamp>.<body>`.
3. A status from 200 to 299 within 10 seconds is success. Anything else is tried again after 1 minute, 5, 30, 2 hours, 6, 12 and 24: eight tries in all.
4. An endpoint that has failed for 3 days is switched off, and the alert `odin.webhook.disabled` is raised.
5. The address is checked by `netguard` when it is saved and again at every delivery.
6. The last 100 deliveries per endpoint (time, status, duration, tries; no body) are kept in the cache for the panel.
7. At most 20 endpoints. The secret is shown once, when the endpoint is made.

| Route | Permission |
|---|---|
| `GET /odin/v1/webhooks`, `GET .../{id}/deliveries` | `odin.webhooks.read` |
| `POST`, `PATCH`, `DELETE /odin/v1/webhooks[/{id}]`, `POST .../{id}/test`, `POST .../{id}/secret` | `odin.webhooks.write` |

## 9. Alerts

1. A product raises an alert by publishing `odin.<product>.alert.raised` with `key` (stable for one condition, for example `huginn.ceiling.tenant`), `severity` (`info`, `warning`, `critical`), and `data` (ids and numbers only). It clears it with `odin.<product>.alert.cleared` and the same key.
2. **`odin_alert`** (rqlite): `id`, `key` (unique), `product`, `severity`, `state` (`open`, `acknowledged`, `closed`), `first_at`, `last_at`, `count`, `data`, `acknowledged_by`.
3. A raise for a key that is already open only raises `count` and `last_at`. It is not delivered again until it was closed, or until `odin.alerts.repeat_hours` (default 24) have passed.
4. Delivery: a mail (the template `alert`, section 10) to every member whose role is in `odin.alerts.mail_roles` (default `owner`, `admin`), and the ordinary webhook delivery of section 8.
5. The words of an alert are in the front ends, keyed by `key`. A message holds no sentence.

| Route | Permission |
|---|---|
| `GET /odin/v1/alerts` | `odin.alerts.read` |
| `POST /odin/v1/alerts/{id}/acknowledge` | `odin.alerts.write` |

Which members hold a role is not Odin's to know. The events service follows `odin.heimdall.member.changed` and keeps, in `odin_alert_recipient`, each member's id and role. The address is not kept: the mail request names the user's id and Heimdall's published record gives the address (section 10.3).

## 10. Mail

### 10.1 A request

Any product asks for a mail by publishing the command `odin.cmd.mail.send`:

```json
{ "v": 1, "id": "mlr_...", "at": "...", "tenant": "tnt_...",
  "template": "draupnir/signin_code",
  "to": { "user": "usr_..." },
  "data": { "code": "123456", "client_name": "My App" },
  "expires_at": "..." }
```

The language of a mail is the user's `locale` from Heimdall's published mail record, or the field `lang` of the request for an address that is not yet a user's, or `odin.portal.default_language`.

`to` is either `{"user": "usr_..."}` or `{"address_sealed": "..."}`, the address sealed with `odin-mail-address` (for an address that is not yet a user's: a registration, an invitation, a change of address). The plain address is never in a message.

The stream of this subject keeps a message at most one hour and is the only place a mail's `data` rests. A request past `expires_at` is dropped.

### 10.2 Templates

- A template's name is `<front end>/<mail>`. The front end is `draupnir` (mail to users) or `yggdrasil` (mail to members).
- Each front end serves its templates on an address inside the installation that the entry never exposes: `GET /_mail/<mail>?lang=<tag>` answers, in that language or else in the front end's default, `{"subject": "...", "html": "...", "text": "..."}`. The mail service keeps an answer in memory and asks again with `If-None-Match`.
- A template only places variables: `{{name}}`. There is no logic. A value is escaped for HTML in `html` and placed as it is in `subject` and `text`. A line break in a value is removed from `subject`.
- Every template also receives `brand_name`, `brand_logo_url`, `brand_color` and `base_url`.
- The mail service holds, for each mail, the list of variables that must appear and a built-in plain text. If the template cannot be fetched, is not valid, or lacks a required variable in both `html` and `text`, the built-in text is sent instead and the alert `odin.mail.template_broken` is raised. A mail is never lost to a broken template.

| Template | Sent when | Must contain |
|---|---|---|
| `draupnir/signin_code` | sign-in by email code | `code` |
| `draupnir/verify_email` | a new or changed address | `link` |
| `draupnir/reset_password` | forgot password | `link` |
| `draupnir/account_changed` | a password, address or second factor changed | `what` |
| `draupnir/invite_user` | an invitation to register | `link` |
| `draupnir/access_request` | a member asks to see a user's data (`50-muninn.md` section 5.2) | `link` |
| `yggdrasil/invite_member` | an invitation with a role | `link`, `role` |
| `yggdrasil/alert` | section 9 | `alert_key`, `link` |
| `yggdrasil/test` | the resource test | none |

The templates in `draupnir` are a sample, like Draupnir itself: a customer replaces them freely. The templates in `yggdrasil` are fixed by default and may be replaced too.

### 10.3 Sending

1. For `to.user`, the mail service reads Heimdall's published record `heimdall:mail:<user id>`: the address, sealed with `odin-mail-address` (`10-heimdall.md` section 5.5). For `address_sealed`, it opens the value.
2. It sends by SMTP with the settings of the resource Mail.
3. A temporary failure is tried again after 1, 5 and 15 minutes, while `expires_at` allows.
4. It publishes `odin.odin.mail.sent` or `odin.odin.mail.failed` with the request's id and the template's name. Never the address, never the data.
5. At most `odin.mail.per_address_per_hour` (default 20) mails to one address; more are dropped and counted.
6. The same request id is sent once.

## 11. Permissions

| Permission | owner | admin | developer | reader |
|---|---|---|---|---|
| `odin.settings.read` | yes | yes | yes | yes |
| `odin.settings.write` | yes | yes | no | no |
| `odin.resources.write` | yes | no | no | no |
| `odin.events.read` | yes | yes | yes | yes |
| `odin.webhooks.read` | yes | yes | yes | yes |
| `odin.webhooks.write` | yes | yes | yes | no |
| `odin.alerts.read` | yes | yes | yes | yes |
| `odin.alerts.write` | yes | yes | no | no |

Key scopes: `odin.events.read` only.

## 12. The queue

Published by Odin:

| Subject | `data` |
|---|---|
| `odin.odin.setting.changed` | `name`, `version`, `old`, `new` (both left out for a `secret`) |
| `odin.odin.resource.changed` | `resource` |
| `odin.odin.install.state` | `state` |
| `odin.odin.webhook.changed`, `odin.odin.webhook.disabled` | `webhook` |
| `odin.odin.mail.sent`, `odin.odin.mail.failed` | `request`, `template`; for a failure, `reason` |
| `odin.odin.alert.raised`, `.cleared` | Odin's own alerts: `odin.webhook.disabled`, `odin.mail.template_broken`, `odin.key_service.backup_failed` |

Listened to: every `odin.<product>.settings.declared`; every subject for the record and the webhooks; every `...alert.raised` and `.cleared`; `odin.heimdall.member.changed`; the command `odin.cmd.mail.send`.

## 13. Settings of Odin

| Name | Type | Default | Limits |
|---|---|---|---|
| `odin.brand.name` | text | `Odin` | 1 to 60 characters |
| `odin.brand.logo_url` | text | empty | an address or empty |
| `odin.brand.color` | text | `#4f46e5` | a hex colour |
| `odin.events.keep_days` | number | 400 | 30 to 3650 |
| `odin.alerts.mail_roles` | list | `owner`, `admin` | roles |
| `odin.alerts.repeat_hours` | number | 24 | 1 to 720 |
| `odin.mail.per_address_per_hour` | number | 20 | 1 to 1000 |
| `odin.net.allow_private` | bool | true | |
| `odin.resource.*` | | | section 6.1 |

## 14. Limits and failure

| If | Then |
|---|---|
| The key service is down | nothing sealed can be read or written: `503 key_service_unavailable`. Services that already hold what they need in memory keep working |
| rqlite has no leader | settings cannot be written; every service keeps its present settings |
| The cache is emptied | settings entries and the install state are rewritten within 60 seconds; services keep their present settings meanwhile |
| The queue is down | no setting change is announced (the 60-second read still applies it); events, webhooks and mail wait and are not lost while the queue's own storage holds |
| The trace store is down | the record of events waits in the queue (kept 14 days); webhooks and alerts work |
| Mail is not set up | a mail request is dropped and counted; the panel says mail is off |
| A front end does not answer `/_mail/` | the built-in plain text is sent |

## 15. Error codes

| Code | Status | Meaning |
|---|---|---|
| `not_installed` | 503 | section 6.2 |
| `key_service_unavailable` | 503 | section 4 |
| `setting_unknown` | 404 | no product declared it |
| `setting_invalid` | 400 | it breaks a limit or a constraint; `details` names which |
| `setting_locked` | 409 | set by the deployment |
| `version_conflict` | 409 | section 5.6 |
| `resource_test_failed` | 422 | `details.cause` is one of `no_address`, `refused`, `wrong_credentials`, `timeout`, `not_allowed` (netguard) |
| `install_step_missing` | 409 | a required step is not ready |
| `setup_code_invalid` | 403 | wrong, used, or the state is not `fresh` |

## 16. Tasks

All in the repository `odin`. O.0 is H.0 of `10-heimdall.md` (the shared packages); it comes first. Each task's full card is in `21-odin-build.md` section 12; this table is the summary.

| # | Task | Read | Done when |
|---|---|---|---|
| O.1 | The shared package `sealer` and the dev key service in `dev/compose.yaml` | 4 | a value sealed with one product's key cannot be opened with another's policy; a stopped key service gives `503`, never a fallback |
| O.2 | The config service: declarations, the tables, validation, the locked file, the routes | 5 | every limit and the constraint are tested; a locked setting refuses; a stale version refuses |
| O.3 | The shared package `settings` (replaces H.0's stand-in): start, follow, re-read | 5.5 | a change reaches a running service within 2 seconds; with the queue stopped, within 60; with the cache emptied, the service keeps its values |
| O.4 | Resources and `netguard` | 6.1 | each resource's test passes against `dev/compose.yaml` and fails with the right `cause` for each wrong value; a loopback address is refused |
| O.5 | The installer: states, the setup code, the steps, `not_installed` in the shared middleware | 6.2 | a fresh installation refuses every other route; the code works once; finish refuses while a required step is missing |
| O.6 | The record of events | 7 | every subject is written once even when delivered twice; with the trace store stopped the service runs and nothing is lost when it returns |
| O.7 | Webhooks | 8 | the signature verifies in a test receiver; the retry times are followed; three days of failure switch the endpoint off and raise the alert |
| O.8 | Alerts | 9 | a repeated raise is not delivered twice; a clear closes; the mail goes to the roles set |
| O.9 | The mail service | 10 | each template of 10.2 is sent through the dev mail catcher; a template without its required variable falls back and raises the alert; the same request sent twice arrives once; no address is in any log or event |
| O.10 | The failure table | 14 | each row is reproduced in a test |

Stop and ask the owner if a task would put a key, a password or an address in a file, a log or a message.

## 17. Chosen by the designer, open to the owner

1. Services read their settings from a published entry in the cache and follow changes on the queue; they never ask the config service.
2. A product declares its own settings; Odin validates by the declared limits.
3. The four addresses a service needs before it can read anything stay boot values and cannot be changed from the panel.
4. Changing a resource is the owner's alone.
5. The installer's setup code.
6. The webhook retry times and the limits.
7. The record of events lives in the trace store.

## 18. Later

- Editing mail templates in the panel.
- Mail by a provider's API instead of SMTP; bounces.
- Rotation of a transit key (the key service supports it; a rule for re-sealing old values is needed).
- More channels for alerts (chat tools).

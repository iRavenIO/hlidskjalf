# Odin specification, 00: foundations

Every other specification rests on this file. Where another specification is silent, this file decides. Where this file and a product's specification disagree, stop and ask the owner.

Read `docs/design/00-overview.md` and `docs/design/01-small-data.md` first. They give the reasons. This file gives the rules. `01-engineering.md` gives the tools, the libraries and the shared packages that carry these rules in code.

## 1. Words

| Word | Meaning |
|---|---|
| Installation | one running Odin. It serves exactly one tenant |
| Tenant | the organisation an installation belongs to. Its id is made once, when the installation is set up |
| Product | Heimdall, Odin, Huginn, Saga or Muninn. A product is one repository, one program and one set of tables |
| Service | one run mode of a product's program, deployed and scaled by itself. Example: `heimdall auth` |
| User | a person with an account in Heimdall |
| Member | a user who holds a role in the panel |
| Client | an application that signs users in through Heimdall |
| Key | a secret that a tenant's server presents instead of a user's token |
| Owner of the installation | the member with the role `owner` |

## 2. Products, programs and services

1. A product's repository builds one program, named after the product. A service is a subcommand: `heimdall auth`, `heimdall members`, `heimdall keys`.
2. Each service is its own Deployment with its own number of copies. Any service can run in many copies at once. A service keeps nothing in its own memory that another copy needs.
3. **Tables belong to a product.** The services of one product share that product's tables. A product never reads or writes another product's tables.
4. **No service calls a service of another product.** A service learns who the caller is from the token (section 6) and learns of changes from the queue (section 9).
5. The language of every service is Go (`01-engineering.md`).

## 3. Addresses

1. An installation has one public address, the **base address**, for example `https://odin.example.com`. It is the boot setting `ODIN_BASE_URL`.
2. Every route of a product starts with the product's name: `/heimdall/`, `/odin/`, `/huginn/`, `/saga/`, `/muninn/`.
3. Versioned routes are `/<product>/v1/...`. Routes whose path a standard fixes (OpenID Connect, the OpenAI-compatible routes of Huginn) sit directly under `/<product>/` and are listed in that product's specification.
4. The entry of the installation (the ingress) sends each request to a service by the longest matching path prefix. Each product's specification gives its table of prefixes and services.
5. Yggdrasil is served at `/console/` and Draupnir at `/` (everything no product and no console route claims).
6. Health: every service answers `GET /healthz` (the process is alive) and `GET /readyz` (it can reach what it needs) on a port that is not public.

## 4. Names, ids, time, numbers

- **Ids:** `<prefix>_<ulid>`, the ULID in lower-case Crockford base32 (26 characters), made by the service that creates the record. A prefix belongs to one product. Each product's specification lists its prefixes; no two products use the same one.
- **The tenant's id** is `tnt_<ulid>`. Every table has a column `tenant_id`, every object-store path starts with it, and every queue message carries it, although an installation has only one. A service refuses a token or a message whose tenant is not its own.
- **Time:** UTC everywhere. In databases: integer milliseconds since the Unix epoch, in columns whose names end in `_at`. In APIs: RFC 3339 with milliseconds and `Z`.
- **Money-like numbers:** integers only, signed 64-bit. The unit is the **credit**: one millionth of a US dollar. No floating point where cost is counted.
- **Text:** UTF-8. Names and values the server compares are normalised to NFC. An email address is compared lower-cased after NFC; the original is kept for display.
- **JSON field names** are `snake_case`.

## 5. Who is calling

A handler receives a context built by shared middleware. It never takes these from the body or from an unverified header.

| Field | Meaning |
|---|---|
| `tenant` | always the installation's tenant |
| `caller` | `anonymous`, `user`, `key` or `internal` |
| `user` | the user's id, when the caller is a user, or a key acting for a user |
| `role` | the member's role, or empty |
| `groups` | the ids of the user's groups |
| `scopes` | what a key may do |
| `client` | the client the token was issued to, or the key's client |
| `session` | the session's id |
| `request_id` | `rqs_<ulid>`, made at the entry if the request has none |

A handler declares one permission. The shared package `authz` decides. There is no other access check. Permissions are strings `<product>.<thing>.<action>`. Which role and which key scope hold which permission is in each product's specification; `10-heimdall.md` section 7 holds the union.

`internal` is a call from the installation's own jobs (migrations, backups, scheduled work). It presents a token signed by Heimdall for the client `odin-internal` and is accepted only on routes marked internal, which the entry never exposes.

## 6. Checking a credential

Every service checks credentials itself, with the shared package `credential`. No service asks Heimdall.

### 6.1 A user's access token

A JWT signed with ES256. Its claims are in `10-heimdall.md` section 5.1. The check, in this order:

1. The header's `alg` is `ES256` and `kid` names a key in Heimdall's published set. The set is read from `<base>/heimdall/.well-known/jwks.json`, kept in memory, read again at most once a minute when a `kid` is unknown, and at least once an hour.
2. The signature is valid.
3. `iss` is `<base>/heimdall`. `tid` is the installation's tenant. `exp` is in the future and `iat` is not more than 60 seconds ahead.
4. `aud` contains `odin`.
5. The session `sid` is not in the revoked set, and the user `sub` has no revocation newer than the token's `iat` (section 6.3).

A token that fails is answered `401 invalid_token`, with no word on which check failed.

### 6.2 A key

A key is the string `odk_<key id without prefix>_<43 characters of secret>`. A service checks it against Heimdall's **published key record**: the cache entry `heimdall:key:<hex SHA-256 of the whole string>`, written only by Heimdall, read-only for everyone else. Its fields are in `10-heimdall.md` section 5.4. A service may keep a record in memory for at most 30 seconds. A missing record, a revoked one or one past its expiry is answered `401 invalid_key`.

A key may act for a user by sending the header `odin-user: usr_...`. This needs the scope `act_for_user`. The service then treats the call as that user's, with the key's scopes as the upper limit.

### 6.3 Revocation

Heimdall publishes every revoked session, user and key on the queue (`10-heimdall.md` section 8) and also writes it to the cache under `heimdall:revoked:...` with a life equal to the longest access token. A service checks the cache entry; it may keep a negative answer in memory for at most 5 seconds. So a revocation takes effect everywhere within 5 seconds.

### 6.4 No credentials

A route that needs a caller and gets neither a token nor a key answers `401 missing_credentials`.

### 6.5 Before the installation is finished

The shared middleware reads the published entry `odin:install` (`20-odin.md` section 6.2). While its state is not `installed`, every route answers `503 not_installed`, except health and the routes a product's specification marks as open during installation.

## 7. HTTP conventions

- JSON, UTF-8. An unknown field in a request is an error (`400 invalid_request`), except on bodies a product passes through to a provider.
- **Errors** always have this form, with a true HTTP status:
  ```json
  { "error": { "code": "ceiling_reached", "message": "plain words", "request_id": "rqs_...", "details": {} } }
  ```
  One code has one status and one meaning everywhere. The union of all codes, and the codes every product shares, are in `90-errors.md`; each product's specification lists its own. A handler never invents a code.
- **Creating things** accepts the header `Idempotency-Key`. The same key with the same body within 24 hours returns the first answer. The same key with another body answers `409 idempotency_conflict`. An answer with status 429 or 5xx is never kept. First answers are kept in the cache, per caller.
- **Every write to rqlite is safe to send twice** (`docs/design/01-small-data.md`, section 2.1). A create uses an id the service made before the first attempt, so a repeat meets the same primary key.
- **Lists** are paged: the request takes `cursor` (opaque) and `limit` (default 50, most 200). The answer has the list under the name its specification gives and `next_cursor`, a string or `null`.
- **Every answer** carries the header `odin-request-id`.
- **The description of the routes.** Each product keeps a file `openapi.yaml` at the root of its repository that describes every route it serves. A test of the product fails when a route and the description differ. The front ends and the client libraries are generated from it.
- **Request size:** 1 MB on JSON routes unless a specification says otherwise.
- **Rate limits** are per address, per key and per user, counted in the cache. A refusal is `429 rate_limited` with `Retry-After`.
- **Browsers:** a route that a browser calls with a cookie checks `Origin` against the base address and refuses `Origin: null`. A route called with a bearer token needs no such check.

## 8. Stores

| Store | Used for | Rule |
|---|---|---|
| rqlite | small data written rarely | one table prefix per product: `heimdall_`, `odin_`, `huginn_`, `saga_`, `muninn_`. Each product has its own setting for the address, `ODIN_<PRODUCT>_DB_URL` |
| Cache | sessions, codes, counters, rate limits, published records, idempotency answers | one key prefix per product, `heimdall:` and so on. A product writes only under its own prefix. Reading another product's keys is allowed only where a specification names the key as published. One exception to writing: any product that accepts a key sets `heimdall:key_used:<key id>` (`11-heimdall-build.md` section 8) |
| ClickHouse | traces, usage records, the record of events | one database per product |
| Object store | users' files, backups | one bucket; paths start with `<tenant id>/<product>/` |

Migrations: `docs/design/01-small-data.md`, section 2.2.

rqlite is one cluster for all products. Each product reads the address from its own boot setting, so that a product can be given a cluster of its own later.

The cache is Valkey in cluster mode. Services use only the standard Redis commands, and scripts that touch several keys keep them in one hash slot, so that an installation's own Redis works too. A mode in which two nodes accept writes for the same key is never used: it can lose an increment.

The queue is NATS with JetStream.

## 9. The queue

- Subjects are `odin.<product>.<thing>.<what happened>`, for example `odin.heimdall.user.deleted`. Only the product named in the subject publishes on it.
- Every message has this envelope:
  ```json
  { "v": 1, "id": "evt_...", "at": "2026-12-11T10:00:00.000Z", "tenant": "tnt_...", "type": "heimdall.user.deleted",
    "actor": { "kind": "user", "id": "usr_..." }, "data": {} }
  ```
- `actor` is who caused it: `user`, `key` or `internal`, with the id. It is left out when nobody did (a timer).
- **Commands** are the one other kind of subject: `odin.cmd.<product>.<verb>`. Any product may publish one; only the product named acts on it. The only command so far is `odin.cmd.mail.send` (`20-odin.md` section 10).
- Delivery is at least once. A consumer keeps the ids it has handled, or acts so that a repeat does no harm.
- A message never holds a secret, a password, a token, an email address or any content of a user's data. It holds ids. The mail command holds the values a mail needs (a code, a link) and is kept at most one hour.
- Each product's specification lists what it publishes and what it listens to. There is no other subject.

## 10. Settings

- **Boot settings** are environment variables named `ODIN_...`, set by the chart. They are only what a service needs in order to start: the base address, and the addresses of rqlite, the cache, the queue and the key service (`20-odin.md` section 5.1). A secret reaches a service as a mounted file; its setting ends in `_FILE`.
- **Every other setting** lives in Odin's config service (`20-odin.md`). A service reads its settings at start, follows changes on the queue, and applies a change without a restart. Each product's specification lists its settings with name, type, default and limits.
- A setting's name is `<product>.<group>.<name>`, for example `heimdall.signin.password.enabled`.

## 11. Cryptography, one suite

| Use | Choice |
|---|---|
| Token signatures | ECDSA P-256 with SHA-256 (`ES256`) |
| Hashes and fingerprints | SHA-256 |
| Passwords | Argon2id (m=19456 KiB, t=2, p=1, or stronger) |
| Random | the operating system's generator; every token, code and secret from at least 256 bits, except the six-digit email code |
| Sealing secrets at rest | the key service's transit encryption, one named key per product and purpose (`20-odin.md` section 4). No sealing key is in a file, an environment variable or a table |
| Transport | TLS 1.3 at the entry, 1.2 where a client has no 1.3 |

Permitted beside the suite, and nothing else: verification of `RS256` signatures on identity tokens of outside sign-in providers; HMAC-SHA1 inside time-based one-time codes (RFC 6238).

## 12. Logs

One structured line per request: time, request id, service, route name, caller kind, status, duration, sizes. Never a body, a token, a key, a password, an email address, a name, or any content of a user's data.

## 13. Tests every service owes

1. Each route: the success case, each error code it can answer, and the refusal for each caller kind that may not call it.
2. Each write: sent twice, it has the effect of once.
3. Each consumer of the queue: the same message twice has the effect of once.
4. A token for another tenant, an expired one, one with a wrong signature, and a revoked session are each refused.
5. No log line of the test run holds a secret, an email address or a body.
6. A test never claims to have run unless it ran. A report says what was not exercised.

## 14. The form of a task

Each product's specification ends with tasks. The full form of a task is `01-engineering.md` section 9. A task is small enough for one sitting and has:

- **Read:** the sections of the specifications it rests on.
- **Do:** what to build, in order.
- **Done when:** the commands that must pass and what must be true.
- **Stop if:** what must go back to the owner.

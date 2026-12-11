# Odin specification, 11: Heimdall, the build file

`10-heimdall.md` says what Heimdall is and why. This file says exactly what to build: the files, the tables as SQL, the values in the cache, every route with its request, answer and steps, and the tasks as cards.

Read `00-foundations.md`, `01-engineering.md` and `10-heimdall.md` first. Where this file and `10-heimdall.md` differ, stop and ask.

## 1. Files

```
heimdall/
  cmd/heimdall/main.go
  settings.go                       the settings of 10-heimdall.md section 9
  internal/
    app/app.go                      start-up (01-engineering.md section 6); registers roles, errors, prefixes
    domain/                         ids.go (prefixes), user.go, email.go, password.go, attrs.go, scopes.go, amr.go
    store/                          user.go, password.go, provider.go, identity.go, passkey.go, totp.go, group.go,
                                    member.go, invite.go, client.go, key.go, signing_key.go, consent.go
    sess/                           sessions, refresh tokens, browser sessions, revocation (cache only)
    token/                          signer.go (signing keys, access and identity tokens), jwks.go
    txn/                            the sign-in transaction (cache only) and its state machine
    throttle/                       the counters of section 6.8
    mailreq/                        builds odin.cmd.mail.send requests; seals an address for the mail service
    sso/                            outside providers: discovery, the code flow, github's fixed addresses
    webauthn/                       passkeys (wraps github.com/go-webauthn/webauthn)
    totp/                           RFC 6238, written with the standard library
    publish/                        the published key record and mail record, and their 60-second upkeep
    auth/                           the service `auth`: routes.go, oidc.go, signin.go, register.go, password.go, me.go, install.go
    members/                        the service `members`: routes.go, users.go, groups.go, members.go, invites.go, providers.go, clients.go
    keys/                           the service `keys`: routes.go, keys.go
  migrations/0001_init.sql
  openapi.yaml
```

Two more libraries than `01-engineering.md` section 2 allows everywhere, for Heimdall only: `github.com/go-webauthn/webauthn` (0.18, BSD-3) and `github.com/coreos/go-oidc/v3` (3.22, Apache-2.0) with `golang.org/x/oauth2` (0.38, BSD-3).

## 2. Tables

`migrations/0001_init.sql`. Every table is `STRICT` and has `tenant_id TEXT NOT NULL`; it is written out once here and left out after.

```sql
CREATE TABLE heimdall_user (
  id TEXT PRIMARY KEY, tenant_id TEXT NOT NULL,
  email TEXT NOT NULL, email_norm TEXT NOT NULL UNIQUE, email_verified_at INTEGER,
  display_name TEXT NOT NULL, locale TEXT,
  status TEXT NOT NULL CHECK (status IN ('active','suspended','deleted')),
  attributes TEXT NOT NULL DEFAULT '{}',
  version INTEGER NOT NULL DEFAULT 1,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, last_signin_at INTEGER
) STRICT;
CREATE INDEX heimdall_user_created ON heimdall_user (created_at DESC, id DESC);

CREATE TABLE heimdall_password (user_id TEXT PRIMARY KEY, hash TEXT NOT NULL, updated_at INTEGER NOT NULL) STRICT;

CREATE TABLE heimdall_provider (
  id TEXT PRIMARY KEY, kind TEXT NOT NULL CHECK (kind IN ('google','apple','microsoft','github','oidc')),
  name TEXT NOT NULL, issuer TEXT NOT NULL, client_id TEXT NOT NULL, client_secret_sealed TEXT NOT NULL,
  scopes TEXT NOT NULL DEFAULT 'openid email profile', allowed_domains TEXT NOT NULL DEFAULT '[]',
  join_verified_email INTEGER NOT NULL DEFAULT 0, enabled INTEGER NOT NULL DEFAULT 1,
  version INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
) STRICT;

CREATE TABLE heimdall_identity (
  id TEXT PRIMARY KEY, user_id TEXT NOT NULL, provider_id TEXT NOT NULL, subject TEXT NOT NULL,
  created_at INTEGER NOT NULL, last_used_at INTEGER, UNIQUE (provider_id, subject)
) STRICT;
CREATE INDEX heimdall_identity_user ON heimdall_identity (user_id);

CREATE TABLE heimdall_passkey (
  id TEXT PRIMARY KEY, user_id TEXT NOT NULL, credential_id TEXT NOT NULL UNIQUE, public_key TEXT NOT NULL,
  sign_count INTEGER NOT NULL DEFAULT 0, transports TEXT NOT NULL DEFAULT '[]', name TEXT NOT NULL,
  created_at INTEGER NOT NULL, last_used_at INTEGER
) STRICT;
CREATE INDEX heimdall_passkey_user ON heimdall_passkey (user_id);

CREATE TABLE heimdall_totp (user_id TEXT PRIMARY KEY, secret_sealed TEXT NOT NULL, confirmed_at INTEGER, created_at INTEGER NOT NULL) STRICT;

CREATE TABLE heimdall_group (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL) STRICT;
CREATE TABLE heimdall_group_member (group_id TEXT NOT NULL, user_id TEXT NOT NULL, added_at INTEGER NOT NULL, PRIMARY KEY (group_id, user_id)) STRICT;
CREATE INDEX heimdall_group_member_user ON heimdall_group_member (user_id);

CREATE TABLE heimdall_member (
  user_id TEXT PRIMARY KEY, role TEXT NOT NULL CHECK (role IN ('owner','admin','developer','reader')),
  added_by TEXT NOT NULL, added_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
) STRICT;
CREATE UNIQUE INDEX heimdall_member_one_owner ON heimdall_member (role) WHERE role = 'owner';

CREATE TABLE heimdall_invite (
  id TEXT PRIMARY KEY, email_norm TEXT NOT NULL, role TEXT, token_hash TEXT NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL, used_at INTEGER, created_by TEXT NOT NULL, created_at INTEGER NOT NULL
) STRICT;

CREATE TABLE heimdall_client (
  id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('public','confidential')),
  secret_hash TEXT, redirect_uris TEXT NOT NULL DEFAULT '[]', logout_uris TEXT NOT NULL DEFAULT '[]',
  first_party INTEGER NOT NULL DEFAULT 0, direct_signin INTEGER NOT NULL DEFAULT 0,
  members_only INTEGER NOT NULL DEFAULT 0, tool INTEGER NOT NULL DEFAULT 0,
  version INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
) STRICT;

CREATE TABLE heimdall_consent (
  user_id TEXT NOT NULL, client_id TEXT NOT NULL, scopes TEXT NOT NULL, granted_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, client_id)
) STRICT;

CREATE TABLE heimdall_key (
  id TEXT PRIMARY KEY, name TEXT NOT NULL, hash TEXT NOT NULL UNIQUE, hint TEXT NOT NULL,
  owner_user TEXT, scopes TEXT NOT NULL, expires_at INTEGER,
  created_by TEXT NOT NULL, created_at INTEGER NOT NULL, revoked_at INTEGER, last_used_on TEXT
) STRICT;
CREATE INDEX heimdall_key_owner ON heimdall_key (owner_user);

CREATE TABLE heimdall_signing_key (
  id TEXT PRIMARY KEY, public_jwk TEXT NOT NULL, private_sealed TEXT NOT NULL,
  created_at INTEGER NOT NULL, active_from INTEGER NOT NULL, retired_at INTEGER
) STRICT;
```

The record of migrations is `heimdall_schema_migration`, made by the shared runner (`01-engineering.md` section 5.6). `heimdall_consent` and the column `logout_uris` are additions of this file to `10-heimdall.md` section 4.1; they are what the consent page and `GET /heimdall/logout` need.

The three first-party clients are rows written by the migration with fixed ids: `cli_yggdrasil` (public, redirect `<base>/console/callback`), `cli_draupnir` (public, redirect `<base>/callback`, `direct_signin = 1`), `cli_odin_internal` (confidential, no redirect). Their redirect addresses are filled at start from `ODIN_BASE_URL`, not kept in the row.

## 3. Values in the cache

JSON unless said otherwise. Keys are built with `cache.Key("heimdall", ...)`.

| Key | Value |
|---|---|
| `ses:<session id>` | `{"user","client","created_at","last_seen_at","expires_at","amr":[...],"auth_time","ua":"Chrome on macOS","scopes":[...],"gen":3}` |
| `user_ses:<user id>` | a set of session ids |
| `rt:<hex SHA-256 of a refresh token>` | `{"session","gen"}` |
| `bs:<hex SHA-256 of the browser cookie>` | `{"user","amr":[...],"auth_time","expires_at"}`: the browser's sign-in, which lets `/authorize` skip the sign-in page |
| `txn:<transaction id>` | section 4 |
| `code:<transaction id>` | `{"hash","tries_left","address_norm"}` |
| `authcode:<hex SHA-256>` | `{"session","client","redirect_uri","challenge","nonce","scopes"}` |
| `reset:<hex SHA-256>` | `{"user"}` |
| `verify:<hex SHA-256>` | `{"user","address","address_norm","purpose":"register" or "change"}` |
| `invite` is not cached | it is a table |
| `throttle:<what>:<who>` | an integer; `<who>` is the hex SHA-256 of the normalised address, or the network address |
| `sso:<state>` | `{"txn","provider","verifier","nonce"}`, 10 minutes |
| `wa:<transaction or session id>` | the WebAuthn challenge data, 5 minutes |
| `totp_used:<user id>:<step>` | 1, 90 seconds: a code is accepted once |
| `revoked:ses:<id>`, `revoked:usr:<id>` | 1, life `heimdall.token.access_minutes` plus one minute |
| `key:<hex SHA-256>` | `{"key_id","user":null or "usr_...","groups":[...],"scopes":[...],"expires_at":null or ms}` |
| `mail:<user id>` | `{"address_sealed","locale"}` |

"Read once" means `GETDEL`.

## 4. The sign-in transaction

`txn:<id>`:

```json
{ "id": "txn_...", "client": "cli_...", "mode": "oidc", "created_at": 0,
  "oidc": { "redirect_uri": "...", "scopes": ["openid","email"], "state": "...", "nonce": "...", "challenge": "..." },
  "state": "first_factor", "user": null, "amr": [], "address_norm": null, "invite": null }
```

`mode` is `oidc` (made by `GET /heimdall/authorize`) or `direct` (made by `POST /heimdall/v1/signin/start`, only for a client with `direct_signin = 1`). The routes of sections 6.2 to 6.6 serve both modes.

| State | Entered when | Leaves by |
|---|---|---|
| `first_factor` | the transaction is made | a first factor passes |
| `second_factor` | the user has a confirmed time-based code, and the first factor was not a passkey | `POST .../signin/totp` |
| `verify_email` | the address is not verified and `heimdall.signin.require_verified_email` is on | `POST /heimdall/v1/register/verify` with a token of this user |
| `consent` | mode `oidc`, the client is not first-party, and `heimdall_consent` holds no row covering the asked scopes | `POST .../signin/consent` |
| `ready` | nothing is left | `POST .../signin/finish` |
| `finished` | finish was called | never; any call answers `410 transaction_expired` |

Every answer of a transaction route has this body, so that a page always knows what to show next:

```json
{ "transaction": "txn_...", "state": "second_factor",
  "ways": { "password": true, "email_code": false, "passkey": true, "providers": [{"id":"idp_...","name":"Google","kind":"google"}] },
  "client": { "id": "cli_...", "name": "My App" },
  "registration": "invite" }
```

After a first factor passes, the function `txn.Advance` sets the next state in the order of the table: `second_factor`, else `verify_email`, else `consent`, else `ready`. A missing or expired transaction is `410 transaction_expired`. A call that does not fit the state (a password when the state is `second_factor`) is `409 version_conflict` with `details.state`.

A suspended or deleted user fails a first factor exactly like a wrong password: same status, same body, same time.

## 5. Tokens and sessions

### 5.1 Making a session (`sess.Create`)

1. `ses_...`, `gen = 1`, a refresh token of 32 random bytes as base64url (43 characters).
2. In one pipeline: `SET ses:<id>` with a life of `session.max_days`; `SADD user_ses:<user>`; `SET rt:<hash> {"session","gen":1}` with a life of `session.idle_days`.
3. Sign the access token (`10-heimdall.md` section 5.1) with the active signing key. `groups` and `role` are read from rqlite at level `None`; `attrs` from the user's row filtered by `heimdall.token.attribute_names`.
4. Publish `odin.heimdall.user.signed_in`. Write `last_signin_at` if it is older than one hour.

### 5.2 Renewing (`POST /heimdall/token`, `grant_type=refresh_token`)

1. `GETDEL rt:<hash>`. Missing: look up `rt_used:<hash>` (below); if present, revoke that session (section 5.3) and answer `invalid_grant`; else `invalid_grant`.
2. Load `ses:<session>`. Missing, or `gen` differs: `invalid_grant`.
3. The user must be `active` (rqlite, `None`) and `revoked:usr:<user>` absent; else revoke the session and answer `invalid_grant`.
4. `gen += 1`; write `ses` (its life unchanged: `expires_at` is fixed at creation), the new `rt:<hash>` with a life of the smaller of `idle_days` and the time left; `SET rt_used:<old hash> <session> EX 86400`.
5. Answer a new access token and the new refresh token.

Two renewals with the same token at the same moment: `GETDEL` gives the token to one. The other finds `rt_used` and would revoke the session; to spare a client that retried after a network failure, a `rt_used` entry younger than 10 seconds answers `invalid_grant` without revoking.

### 5.3 Revoking (`sess.Revoke(session)`, `sess.RevokeUser(user)`)

One session: delete `ses:<id>`, remove it from `user_ses`, `SET revoked:ses:<id>`, publish `odin.heimdall.session.revoked`. A user: every session of `user_ses:<user>`, and `SET revoked:usr:<user>`; `credential` refuses any token whose `sub` has that entry and whose `iat` is older than the entry (the entry's value is the time it was set, in seconds).

Revoking a user's sessions happens on: a password reset or change (all but the present one on a change), suspension, deletion, a role removed or lowered, "sign out everywhere".

### 5.4 Signing keys (`token.Signer`)

- At start the service `auth` loads every row of `heimdall_signing_key` that is not retired more than 24 hours ago, opens each `private_sealed` (aad `heimdall/signing_key/<id>`), and keeps them in memory.
- If there is no row at all, it makes one (P-256), with `active_from = now`. Two copies starting at once both try `INSERT`; the second sees a row with an earlier `created_at` and uses that one, deleting its own.
- The key that signs is the one with the newest `active_from` that is not in the future.
- A timer in the service `keys` (one copy does the work: it holds the cache lock `heimdall:lock:rotate` for 60 seconds) checks hourly: if the signing key is older than `signing_key_days`, it inserts a new one with `active_from = now + 24h`, and sets `retired_at = now + 24h` on the old one. Rows retired more than 30 days ago are deleted.
- Every copy of `auth` reloads the rows every 5 minutes.
- `jwks.json` lists the public JWK of every row whose `retired_at` is null or less than 24 hours past, with `kid` = the row's id, `use: "sig"`, `alg: "ES256"`. It is answered with `Cache-Control: public, max-age=300`.

## 6. Routes of the service `auth`

Errors are the codes of `10-heimdall.md` section 12 and `90-errors.md` section 1. "Throttle" names a row of `10-heimdall.md` section 6.8.

### 6.1 OpenID Connect

On these routes, and only these, a failure is answered in the OAuth form `{"error": "<code>", "error_description": "<plain words>"}` (RFC 6749), because standard client libraries read that form. The codes used: `invalid_request`, `invalid_client`, `invalid_grant`, `unsupported_grant_type`, `access_denied`.

**`GET /heimdall/.well-known/openid-configuration`**: `issuer`, `authorization_endpoint`, `token_endpoint`, `userinfo_endpoint`, `revocation_endpoint`, `end_session_endpoint`, `jwks_uri`, `response_types_supported: ["code"]`, `grant_types_supported: ["authorization_code","refresh_token"]`, `subject_types_supported: ["public"]`, `id_token_signing_alg_values_supported: ["ES256"]`, `code_challenge_methods_supported: ["S256"]`, `scopes_supported: ["openid","email","profile","offline_access"]`, `token_endpoint_auth_methods_supported: ["none","client_secret_basic","client_secret_post"]`.

**`GET /heimdall/authorize`**

1. Read `client_id`, `redirect_uri`, `response_type`, `scope`, `state`, `nonce`, `code_challenge`, `code_challenge_method`, `prompt`, `login_hint`.
2. Unknown client, or `redirect_uri` not exactly one of the client's: answer a plain `400` page. Never redirect to an address that is not registered.
3. Any other fault (`response_type` not `code`, no `code_challenge`, method not `S256`, no `openid` in `scope`): redirect to `redirect_uri` with `error=invalid_request` and `state`.
4. Make a transaction of mode `oidc`.
5. If the cookie `__Host-odin_sso` names a live `bs:` entry and `prompt` is not `login`: set the transaction's `user` and `amr` from it and call `txn.Advance` (so a first-party client reaches `ready` at once). If `prompt=none` and the state is not `ready`: redirect with `error=login_required`.
6. Redirect to `<base>/signin?txn=<id>`.

**`POST /heimdall/token`**, form-encoded.

- `grant_type=authorization_code`: `code`, `redirect_uri`, `code_verifier`, `client_id`; a confidential client proves its secret by HTTP Basic or `client_secret`. Steps: `GETDEL authcode:<hash>`; the client and `redirect_uri` equal the stored ones; `BASE64URL(SHA-256(code_verifier))` equals the stored challenge; then answer.
- `grant_type=refresh_token`: `refresh_token`, `client_id`. Section 5.2.
- Answer `200`: `{"access_token","token_type":"Bearer","expires_in","refresh_token","id_token","scope"}`. `id_token` only when `openid` was asked. `Cache-Control: no-store`.

**`GET /heimdall/userinfo`** (a user's token): `{"sub","email","email_verified","name"}`, the last three by the session's scopes.

**`POST /heimdall/revoke`**: `token` (a refresh token), `client_id`. Revokes its session. Always `200`, also for an unknown token.

**`GET /heimdall/logout`**: `client_id`, `post_logout_redirect_uri`, `state`. Deletes the `bs:` entry of the cookie and clears the cookie. Redirects to `post_logout_redirect_uri` if it is exactly one of the client's `logout_uris`, else to `<base>/signed-out`.

### 6.2 Starting and finishing

**`POST /heimdall/v1/signin/start`** `{"client_id"}`. Throttle: sign-in starts. The client must have `direct_signin = 1`, else `403 direct_signin_not_allowed`. Answer: the transaction body.

**`GET /heimdall/v1/signin/transaction/{id}`**: the transaction body. The sign-in page calls it first, for either mode.

**`POST /heimdall/v1/signin/consent`** `{"transaction","allow": true}`. State must be `consent`. `allow: false` in mode `oidc` answers `{"redirect_to": "<redirect_uri>?error=access_denied&state=..."}` and finishes the transaction. `allow: true` upserts `heimdall_consent` and advances.

**`POST /heimdall/v1/signin/finish`** `{"transaction"}`. State must be `ready`.

1. `sess.Create` (section 5.1) with the transaction's client, user, `amr` and scopes (mode `direct`: `openid email profile`).
2. Mark the transaction `finished`.
3. Mode `direct`: answer `200` with the token body of `POST /heimdall/token`.
4. Mode `oidc`: make a code of 32 random bytes, `SET authcode:<hash>` for 60 seconds; make or refresh the browser's sign-in (`bs:`), setting the cookie `__Host-odin_sso` (`HttpOnly`, `Secure`, `SameSite=Lax`, `Path=/`, life `session.max_days`); answer `200 {"redirect_to": "<redirect_uri>?code=...&state=..."}`.

These routes are called by a page with the cookie, so they check `Origin` (foundations, section 7).

### 6.3 Password

**`POST /heimdall/v1/signin/password`** `{"transaction","email","password"}`. State `first_factor`; `heimdall.signin.password.enabled`.

1. Normalise the address. Throttle "wrong passwords" for it: if blocked, `429 rate_limited`.
2. Load the user by `email_norm` and the password row. If either is missing or the user is not `active`: verify the password against a fixed dummy hash, count the throttle, publish `odin.heimdall.signin.failed`, answer `401 invalid_credentials`.
3. Verify. Wrong: count, publish, `401 invalid_credentials`.
4. If the stored hash uses weaker parameters than the present ones, rehash and store.
5. Set `user`, `amr: ["pwd"]`, advance, answer the transaction body.

**`POST /heimdall/v1/password/forgot`** `{"email","client_id"}`. Always `204`. Throttle: reset mails. If an active user has the address and mail is set up: a token of 32 random bytes, `SET reset:<hash>` for 30 minutes, mail `draupnir/reset_password` with `link = <base>/reset?token=<token>`. The handler takes the same time either way: the work is done after the answer, in the background.

**`POST /heimdall/v1/password/reset`** `{"token","password"}`. `GETDEL reset:<hash>`; missing: `401 invalid_grant`. Check the password's length; store the hash; `sess.RevokeUser`; mail `draupnir/account_changed` with `what = "password"`. `204`.

### 6.4 Email code

**`POST /heimdall/v1/signin/email-code/send`** `{"transaction","email"}`. `heimdall.signin.email_code.enabled`. Always `204`. Throttle: codes to one address. In the background: if an active user has the address, or the registration policy is `open`, or it is `invite` and an unused invitation for the address exists: make six digits from `crypto/rand`, `SET code:<txn> {"hash": SHA-256(code + txn id), "tries_left": 5, "address_norm"}` for 10 minutes (overwriting an older one), mail `draupnir/signin_code` with `code` and `client_name`. For an address that is not a user's, the request carries `address_sealed`.

**`POST /heimdall/v1/signin/email-code/verify`** `{"transaction","code"}`. Load `code:<txn>`; missing: `401 invalid_credentials`. Compare in constant time. Wrong: `tries_left -= 1`, delete at 0, `401 invalid_credentials`. Right: delete the entry; find or make the user (a new one is made verified, by the rules of registration); mark an existing user's address verified; `amr: ["otp"]`; advance.

### 6.5 Passkey and time-based code

**`POST /heimdall/v1/signin/passkey/options`** `{"transaction"}`: WebAuthn request options with no list of credentials (a discoverable credential), user verification `required`, relying party id = the host of the base address. The challenge data is kept in `wa:<txn>`.

**`POST /heimdall/v1/signin/passkey/verify`** `{"transaction","credential": {...}}`: verify against `wa:<txn>` and the row of `heimdall_passkey` with that `credential_id`. A sign count that did not grow, when the stored count is above zero, is refused and the passkey is flagged in the log by id. Success: update `sign_count` and `last_used_at`; `amr: ["passkey","mfa"]`; advance (never to `second_factor`).

**`POST /heimdall/v1/signin/totp`** `{"transaction","code"}`. State `second_factor`. Open the secret (aad `heimdall/totp/<user>`); accept the step now, one before and one after; refuse a step whose `totp_used` entry exists; throttle as wrong passwords, keyed by the user. Success: `SET totp_used`, add `mfa` to `amr`, advance.

### 6.6 Outside providers

**`GET /heimdall/v1/signin/sso/{provider id}?txn=`**: the provider must be enabled. Make `state` (32 random bytes), a PKCE verifier and a `nonce`; keep `sso:<state>`; redirect to the provider's authorization address with `redirect_uri = <base>/heimdall/v1/signin/sso/callback`.

**`GET /heimdall/v1/signin/sso/callback?code=&state=`**

1. `GETDEL sso:<state>`; missing: redirect to `<base>/error?code=transaction_expired`.
2. Exchange the code; verify the identity token (`go-oidc`): signature, `iss`, `aud`, `exp`, `nonce`. For `github`: exchange the code, then `GET https://api.github.com/user` and `/user/emails`; the subject is the numeric id, the address is the primary one, verified as GitHub says.
3. Apply `allowed_domains`: `403 domain_not_allowed`.
4. Find the user by the four rules of `10-heimdall.md` section 6.3.
5. `amr: ["sso"]`, advance, redirect to `<base>/signin?txn=<id>`.

Any failure after step 1 redirects to `<base>/error?code=<code>&txn=<id>`; a provider that does not answer within 10 seconds is `provider_unavailable`. Discovery documents and published keys of a provider are kept in memory for one hour.

Fixed issuers: `google` `https://accounts.google.com`; `microsoft` `https://login.microsoftonline.com/common/v2.0` (the issuer claim is checked against the tenant-specific form `https://login.microsoftonline.com/<tid>/v2.0`); `apple` `https://appleid.apple.com` (its client secret is a JWT the service signs with the customer's key: the sealed secret holds `{"team_id","key_id","private_key"}`, and the name arrives only in the first return, as form fields).

### 6.7 Registration

**`POST /heimdall/v1/register`** `{"transaction","email","password","display_name","invite"?}`. Throttle: registrations. Always answers `200` with the transaction body in the state `verify_email` (or `ready` when verification is not required), whatever the address, so that nobody learns whether an address exists. In the background:

| Case | What happens |
|---|---|
| Policy `closed`; or `invite` with no valid invitation for this address | nothing. The transaction is marked so that no verification can complete it |
| The address already belongs to a user | no account is changed. Mail `draupnir/account_changed` with `what = "signin_attempt"` goes to that address |
| Otherwise | the user is made (`active`, not verified), the password stored, the invitation marked used (and the member row made, if it had a role); a token is kept in `verify:<hash>` for 24 hours; mail `draupnir/verify_email` with `link = <base>/verify?token=<token>&txn=<id>` |

When verification is not required and the account was made, the transaction's `user` is set at once and the state becomes `ready`.

**`POST /heimdall/v1/register/verify`** `{"token","transaction"?}`: `GETDEL verify:<hash>`; missing: `401 invalid_grant`. Purpose `register`: set `email_verified_at`. Purpose `change`: set `email`, `email_norm` (a conflict with another user: `409 email_taken`), `email_verified_at`, rewrite the mail record, mail `draupnir/account_changed` to the old address. If a live transaction of that user is given, advance it and answer its body; else `204`.

### 6.8 The first owner

**`POST /heimdall/v1/install/first-owner`** `{"setup_code","email","password","display_name"}`, as `10-heimdall.md` section 6.10. Open during installation. In one `Exec`: insert the user (verified) and the member row with the role `owner`; the unique index on the owner makes a second call fail, which is answered `409 owner_exists`. Throttle: 5 a minute per network address.

### 6.9 A user's own account

Every route needs a user's token (`authz.Rule{AllowUser: true}`) and acts on `Caller.User`. A key acting for a user may call only `GET /heimdall/v1/me`.

| Route | Request | Answer and rules |
|---|---|---|
| `GET /heimdall/v1/me` | | `{"id","email","email_verified","display_name","locale","role","groups":[{"id","name"}],"attributes","has_password","has_totp","created_at"}` |
| `PATCH /heimdall/v1/me` | `{"display_name"?,"locale"?}` | the same body. `locale` must be a well-formed BCP 47 tag or null |
| `POST /heimdall/v1/me/password` | `{"current","new"}` | `204`. A user without a password may set one after a sign-in less than 10 minutes old (`auth_time`), without `current`. Revokes every other session. Mail `account_changed` |
| `POST /heimdall/v1/me/email` | `{"email","password"?}` | `204`. Needs the password, or `auth_time` under 10 minutes. Keeps `verify:` with purpose `change`; mails the new address |
| `GET /heimdall/v1/me/passkeys` | | `{"passkeys":[{"id","name","created_at","last_used_at"}]}` |
| `POST /heimdall/v1/me/passkeys/options` | | WebAuthn creation options: resident key `required`, user verification `required`, excluding the user's present credentials |
| `POST /heimdall/v1/me/passkeys` | `{"name","credential"}` | `201` the passkey. At most 10 per user |
| `DELETE /heimdall/v1/me/passkeys/{id}` | | `204`; refused with `409 last_signin_method` if nothing else can sign the user in |
| `POST /heimdall/v1/me/totp` | | `{"secret","uri"}`: 20 random bytes in base32, and the `otpauth://` address. Stored sealed, not confirmed |
| `POST /heimdall/v1/me/totp/confirm` | `{"code"}` | `{"recovery_codes":[10 codes]}`, shown once; their hashes are kept in the sealed value beside the secret. A recovery code passes the second factor once |
| `DELETE /heimdall/v1/me/totp` | `{"code"}` | `204`; or without a code when `auth_time` is under 10 minutes |
| `GET /heimdall/v1/me/identities` | | `{"identities":[{"id","provider":{"id","name","kind"},"created_at","last_used_at"}]}` |
| `DELETE /heimdall/v1/me/identities/{id}` | | `204`, or `409 last_signin_method` |
| `GET /heimdall/v1/me/sessions` | | `{"sessions":[{"id","client":{"id","name"},"ua","created_at","last_seen_at","current"}]}` |
| `DELETE /heimdall/v1/me/sessions/{id}`, `DELETE /heimdall/v1/me/sessions` | | `204`. The second ends all but the present one |
| `GET`, `POST`, `DELETE /heimdall/v1/me/keys[/{id}]` | section 8 | section 8 |
| `GET /heimdall/v1/me/export` | | one JSON document, as `10-heimdall.md` section 6.11 |
| `DELETE /heimdall/v1/me` | `{"password"?}` | `204`. Needs the password or `auth_time` under 10 minutes. The owner is refused: `403 forbidden` with `details.reason = "owner"` |

"Something else can sign the user in" means: a password, or a passkey, or an identity at an enabled provider, or the email code being enabled.

**Deleting a user** (`store.DeleteUser`), used here and by the panel, one `Exec`: delete the rows of `heimdall_password`, `heimdall_identity`, `heimdall_passkey`, `heimdall_totp`, `heimdall_group_member`, `heimdall_member`, `heimdall_consent`; set `revoked_at` on the user's own keys; update the user: `status = 'deleted'`, `email = id`, `email_norm = id`, `display_name = id`, `locale = NULL`, `attributes = '{}'`, `email_verified_at = NULL`. Then, outside the statement: `sess.RevokeUser`; delete the key records and the mail record; publish `odin.heimdall.user.deleted`. Each step is safe to repeat, and the handler repeats all of them if called again for a user already `deleted`.

## 7. Routes of the service `members`

Lists take `cursor` and `limit` and answer `next_cursor`. A `PATCH` takes `version` and answers `409 version_conflict` when it is stale.

| Route | Request | Answer and rules |
|---|---|---|
| `GET /heimdall/v1/users` | `?q=` (a prefix of the address or the name), `status=`, `group=`, `attr.<name>=`, `role=` | `{"users":[User],"next_cursor"}`, newest first. `User`: `{"id","email","email_verified","display_name","locale","status","role","groups":["grp_..."],"attributes","created_at","last_signin_at","version"}` |
| `GET /heimdall/v1/users/{id}` | | `User` |
| `POST /heimdall/v1/users` | `{"email","display_name","password"?,"email_verified"?,"attributes"?,"groups"?}` | `201 User`. `409 email_taken`. Without a password the user gets `draupnir/invite_user` to set one |
| `PATCH /heimdall/v1/users/{id}` | `{"version","display_name"?,"status"?,"attributes"?,"groups"?}` | `User`. `status` is `active` or `suspended` only. Suspending revokes sessions and deletes the user's key records; reactivating rewrites them. `attributes` replaces the whole object and is checked by `domain.ValidAttrs`. `groups` replaces the list (at most 20). The owner cannot be suspended. Publishes `odin.heimdall.user.updated` with the names of the fields that changed |
| `DELETE /heimdall/v1/users/{id}` | | `204`; the owner is refused |
| `DELETE /heimdall/v1/users/{id}/sessions` | | `204` |
| `GET /heimdall/v1/users/{id}/sessions`, `GET /heimdall/v1/users/{id}/keys`, `DELETE /heimdall/v1/users/{id}/keys/{key}` | | as the user's own lists; `heimdall.users.read` to read, `.write` to revoke |
| `GET /heimdall/v1/groups` | | `{"groups":[{"id","name","members","created_at"}]}` |
| `POST /heimdall/v1/groups`, `PATCH .../{id}` | `{"name"}` | the group. A name is 1 to 60 characters, unique |
| `DELETE /heimdall/v1/groups/{id}` | | `204`; removes its memberships; publishes `odin.heimdall.group.deleted` |
| `GET /heimdall/v1/members` | | `{"members":[{"user":User,"role","added_by","added_at"}]}` |
| `PUT /heimdall/v1/members/{user id}` | `{"role"}` | the member. Rules of `10-heimdall.md` section 7.2: `owner` cannot be given here; an `admin` cannot change the owner; nobody changes their own role. A lowered role revokes the user's sessions |
| `DELETE /heimdall/v1/members/{user id}` | | `204`; revokes the user's sessions; the owner cannot be removed |
| `POST /heimdall/v1/members/transfer-owner` | `{"user"}` | `204`. Caller is the owner with `auth_time` under 10 minutes. One `Exec`: the old owner's row to `admin` first, then the new one to `owner` |
| `GET /heimdall/v1/invites` | | `{"invites":[{"id","email","role","expires_at","used_at","created_by","created_at"}]}` |
| `POST /heimdall/v1/invites` | `{"email","role"?}` | `201` the invite. Keeps only the token's hash; mails `yggdrasil/invite_member` (with a role) or `draupnir/invite_user`, with `link = <base>/register?invite=<token>` |
| `DELETE /heimdall/v1/invites/{id}` | | `204` |
| `GET /heimdall/v1/providers` | | `{"providers":[{"id","kind","name","issuer","client_id","scopes","allowed_domains","join_verified_email","enabled","version"}]}`; never the secret |
| `POST`, `PATCH /heimdall/v1/providers[/{id}]` | the same fields and `client_secret` | the provider. The issuer of a named kind is set by the server. An `oidc` issuer must be `https` and pass `netguard` (`20-odin.md` section 6.1). At most 20 |
| `POST /heimdall/v1/providers/{id}/test` | | `{"ok": true}` or `{"ok": false, "code","reason"}`: fetches the discovery document and the keys |
| `DELETE /heimdall/v1/providers/{id}` | | `204`; its identities stay, unusable, and are listed to their users as "provider removed" |
| `GET /heimdall/v1/clients` | | `{"clients":[{"id","name","kind","redirect_uris","logout_uris","first_party","direct_signin","version"}]}` |
| `POST /heimdall/v1/clients` | `{"name","kind","redirect_uris","logout_uris"?,"direct_signin"?}` | `201` the client and, for `confidential`, `"secret"` once. A redirect address is `https`, or `http://localhost` and `http://127.0.0.1` with any port, or a private-use scheme of a native app (`com.example.app:/callback`); no wildcard, no fragment |
| `PATCH /heimdall/v1/clients/{id}`, `POST .../{id}/secret` | | the client; a new secret once. `first_party` cannot be changed |
| `DELETE /heimdall/v1/clients/{id}` | | `204`; `409 in_use` for a first-party client; revokes the client's sessions |

Every write that changes a provider or a client publishes `odin.heimdall.config.changed`.

## 8. Routes of the service `keys`

| Route | Request | Answer and rules |
|---|---|---|
| `GET /heimdall/v1/keys` | `?owner=installation` (default) or `user` | `{"keys":[Key],"next_cursor"}`. `Key`: `{"id","name","hint","owner_user","scopes","expires_at","created_by","created_at","revoked_at","last_used_on"}` |
| `POST /heimdall/v1/keys` | `{"name","scopes":[...],"expires_at"?}` | `201 Key` and `"secret"` once. Every scope must be known (the registered permissions and `act_for_user`) and allowed for a key (`10-heimdall.md` section 7.3); else `400 invalid_request` naming it. At most 500 keys that are not revoked |
| `DELETE /heimdall/v1/keys/{id}` | | `204`: sets `revoked_at`, deletes the record, writes `revoked:key:<id>`, publishes `odin.heimdall.key.revoked` |
| `GET /heimdall/v1/me/keys` | | the caller's own keys |
| `POST /heimdall/v1/me/keys` | `{"name","scopes"?,"expires_at"?}` | `201` as above. `heimdall.keys.user_keys` must be on. `scopes` defaults to, and must be within, the scopes allowed for a user's key. At most 10 |
| `DELETE /heimdall/v1/me/keys/{id}` | | `204` |

**Making a key.** The secret is 32 random bytes as base64url (43 characters). The string is `odk_<the 26 characters of the id>_<secret>`. Stored: the hex SHA-256 of the whole string, and the last four characters as `hint`. Then `publish.Key` writes the record.

**The scopes allowed for a user's key** are a list in `domain/scopes.go`: `huginn.call`, `muninn.user`. A product that adds one changes this list in the same release.

**Upkeep** (one copy at a time, under the lock `heimdall:lock:publish`, every 60 seconds): for every key that is neither revoked nor expired and whose owner, if any, is `active`, write the record if absent or different; delete records of keys that no longer qualify (by scanning `heimdall:key:*` once an hour). The same for the mail record of every user who is not deleted. `groups` in a user's key record is that user's group ids; it is rewritten whenever the user's groups change.

**`last_used_on`.** Any service that accepts a key does `SET heimdall:key_used:<key id> <date> NX EX 90000` (the one key of Heimdall's prefix another product may write). The upkeep copies the dates into `heimdall_key` once an hour.

## 9. Throttles

`throttle.Hit(ctx, what, who, limit, window) (allowed bool, retryAfter time.Duration)`: `INCR` with the window as the life, set on the first hit. The "wrong passwords" throttle counts only failures and, at the limit, sets a block entry for 15 minutes. `who` for an address is the hex SHA-256 of `email_norm`, so that no address is a cache key. The network address is the last address of `X-Forwarded-For` that the entry added, as configured by `ODIN_TRUSTED_PROXIES` (a number of hops, default 1).

## 10. What is published at start

`app` registers: the role table of `10-heimdall.md` section 7.2 with `authz.RegisterRole`; the error codes of section 12 with `errs.Register`; the settings; and for the setting constraint "at least one first factor on", `settings.AtLeastOneTrue("heimdall.signin.password.enabled", "heimdall.signin.email_code.enabled", "heimdall.signin.passkey.enabled")` plus the rule that an enabled outside provider also counts, checked by Heimdall itself when the last provider is disabled or deleted (`409 last_signin_method`).

## 11. Tasks

Each card follows `01-engineering.md` section 9. "Done when" always includes `make check` and `make test`; only what is added is written.

### H.0 The shared packages
- **Needs:** X.3 and X.4 are part of it (the package `migrate`).
- **Read:** `00-foundations.md` whole; `01-engineering.md` sections 2 to 7. Section 5 there gives every package's functions; they are built as written.
- **Files (repository `odin`):** `go.mod`, `Makefile`, `pkg/ids`, `pkg/errs`, `pkg/logx`, `pkg/httpx`, `pkg/credential`, `pkg/authz`, `pkg/rq`, `pkg/migrate`, `pkg/cache`, `pkg/queue`, `pkg/ch`, `pkg/blob`, `pkg/settings` (the stand-in that answers defaults, replaced in O.3), `pkg/testkit`. `pkg/sealer` is O.1.
- **Do:** one package at a time, in the order above, each with its tests before the next.
- **Tests:** per package, one test per rule of its section in `01-engineering.md`, named after the rule. Among them: `ids`: `TestNew_PrefixAndLength`, `TestParse_RefusesWrongPrefix`. `errs`: `TestRegister_TwiceSameCodePanics`, `TestWrite_Shape`. `httpx`: `TestIdempotency_SameKeySameAnswer`, `TestIdempotency_SameKeyOtherBody_409`, `TestCursor_RoundTrip_Opaque`, `TestRequestId_EchoedAndMade`, `TestOrigin_CheckedOnCookieRoutes`, `TestNotInstalled_503_ExceptMarkedRoutes`. `credential`: `TestToken_WrongSignature`, `TestToken_Expired`, `TestToken_WrongIssuerOrAudience`, `TestToken_RevokedSessionOrUser`, `TestKey_UnknownRevokedExpired`, `TestKey_ActForUser_NeedsScope`, `TestTenant_NeverFromACallerField`. `authz`: `TestRule_DecisionOrder`. `rq`: `TestExec_RepeatSafe`, `TestRead_Levels`, `TestNoLeader_StoreUnavailable` (integration). `migrate`: `TestTwice_Same`, `TestTwoRunners_OneApplies` (integration), `TestChangedFile_Refused`. `cache`: `TestKey_Prefix`, `TestScript_KeysInOneSlot`. `queue`: `TestPublish_DedupeId`, `TestConsume_RedeliveredUntilAck` (integration), `TestEnvelope_Shape`. `logx`: `TestRedacts_NamedFields`, `TestNeverLogsAuthorizationHeader`. `testkit`: `TestFakes_BehaveAsReal` for the rules the fakes copy.
- **Done when:** `make check` and `make test` pass in `odin`; `make itest` passes against the stack, or is reported as not run.
- **Stop if:** a rule of `00-foundations.md` and a signature of `01-engineering.md` disagree.

### H.1 The skeleton and the tables
- **Needs:** H.0, X.3.
- **Read:** `01-engineering.md` sections 3 to 7; this file sections 1 and 2.
- **Files:** `cmd/heimdall/main.go`, `internal/app/app.go`, `internal/domain/ids.go`, `migrations/0001_init.sql`, `settings.go`, `Makefile`, `openapi.yaml` (empty paths), each service's `routes.go` with no route.
- **Do:** 1. The program with the subcommands `auth`, `members`, `keys`, `migrate`, `version`. 2. `app.Run` as `01-engineering.md` section 6. 3. The migration of section 2, with the three client rows. 4. `settings.go` from `10-heimdall.md` section 9. 5. Register roles and error codes.
- **Tests:** `TestMigrate_TwiceIsSame` (integration); `TestMigrate_TwoRunnersAtOnce` (integration); `TestOneOwnerIndex` (a second owner row is refused); `TestSettings_MatchSpec` (every name, default and limit of the table).
- **Done when:** `heimdall auth` starts against the stack and `/readyz` answers 200.
- **Stop if:** a table needs a column this file does not list.

### H.2 Tokens, sessions, signing keys
- **Needs:** H.1, O.1.
- **Read:** `10-heimdall.md` sections 5.1 to 5.3, 6.7; this file sections 3 and 5; foundations section 6.
- **Files:** `internal/token/*`, `internal/sess/*`, `internal/auth/oidc.go` (only `jwks.json` and the refresh grant of `/heimdall/token`).
- **Do:** 1. `token.Signer` with loading, making the first key, reloading. 2. `sess.Create`, renew, `Revoke`, `RevokeUser`. 3. The rotation timer in `keys`. 4. `GET jwks.json`. 5. `POST /heimdall/token` for `refresh_token`.
- **Tests:** `TestAccessToken_PassesCredential`; `TestAccessToken_Claims` (each claim of 5.1; `role`, `groups`, `attrs` absent when empty); `TestAccessToken_DropsAttrsOver4096`; `TestRenew_RotatesRefreshToken`; `TestRenew_OldTokenRevokesSession`; `TestRenew_RetryWithin10sDoesNotRevoke`; `TestRenew_SuspendedUserRefused`; `TestRevoke_RefusedByCredentialWithin5s` (integration); `TestRotation_OldTokensStayValid`; `TestFirstKey_TwoCopiesAgree` (integration); `TestJWKS_ListsRetiredFor24h`; `TestSession_EndsAtMaxAndIdle`.
- **Stop if:** a private key would be written unsealed anywhere.

### H.3 Transactions, password, registration, reset, throttles
- **Needs:** H.2.
- **Read:** `10-heimdall.md` sections 6.1, 6.2, 6.6, 6.8; this file sections 4, 6.2, 6.3, 6.7, 9.
- **Files:** `internal/txn/*`, `internal/throttle/*`, `internal/mailreq/*`, `internal/domain/{email,password}.go`, `internal/auth/{signin,register,password}.go`, `internal/publish/mail.go`.
- **Do:** 1. The transaction and `Advance`. 2. `start`, `transaction/{id}`, `finish` (mode `direct`). 3. Password sign-in with the dummy hash. 4. Registration by policy, verification. 5. Forgot and reset. 6. Each throttle. 7. The mail record. Until O.9 exists, `mailreq` publishes the command and tests read it from the queue.
- **Tests:** one per state transition of section 4; `TestPassword_KnownAndUnknownAnswerAlike` (same status and body; durations within 50 ms over 20 runs); `TestPassword_SuspendedAnswersAsWrong`; `TestRegister_AnswersAlikeForTakenAddress`; `TestRegister_Policy` (three policies); `TestInvite_UsedOnce_GivesRole`; `TestVerify_TokenOnce`; `TestReset_RevokesSessions`; `TestThrottle_<row>` for each row of 6.8; `TestMailRequest_HoldsNoPlainAddress`; `TestFinish_Once`.
- **Stop if:** any answer would differ between a known and an unknown address.

### H.4 OpenID Connect
- **Needs:** H.3.
- **Read:** `10-heimdall.md` sections 5.2, 7.1; this file sections 6.1, 6.2.
- **Files:** `internal/auth/oidc.go`, `internal/store/consent.go`.
- **Do:** 1. Discovery. 2. `authorize` with the browser's sign-in. 3. The code grant with PKCE and client proof. 4. The identity token. 5. `userinfo`, `revoke`, `logout`. 6. Consent.
- **Tests:** `TestCodeFlow_WithStandardLibrary` (integration: `golang.org/x/oauth2` and `go-oidc` as the client complete the flow and verify the identity token); `TestAuthorize_UnknownRedirectNeverRedirects`; `TestAuthorize_NeedsS256`; `TestCode_UsedOnce`; `TestCode_WrongVerifier`; `TestConfidentialClient_NeedsSecret`; `TestSSO_SecondClientSkipsSignin`; `TestPromptNone_LoginRequired`; `TestConsent_AskedOnceForThirdParty`; `TestLogout_OnlyRegisteredAddress`; `TestOAuthErrorForm`.

### H.5 Outside providers
- **Needs:** H.4, O.4 (for `netguard`).
- **Read:** `10-heimdall.md` section 6.3; this file sections 6.6, 7.
- **Files:** `internal/sso/*`, `internal/members/providers.go`, `internal/store/{provider,identity}.go`.
- **Do:** 1. The provider routes with the sealed secret. 2. The flow against a fake issuer built in the tests. 3. The four rules of finding the user. 4. `github`, `apple`, `microsoft` specifics. 5. `test`.
- **Tests:** one per rule of "finding the user"; `TestUnverifiedAddressNeverJoins`; `TestAllowedDomains`; `TestNonceAndStateChecked`; `TestProviderDown_502`; `TestSecretNeverReturned`; `TestLastSigninMethod_ProviderDisable`.
- **Stop if:** a real provider's credentials would be needed for a test. Use the fake issuer.

### H.6 Email code, passkey, time-based code
- **Needs:** H.3.
- **Read:** `10-heimdall.md` sections 6.4, 6.5; this file sections 6.4, 6.5, 6.9.
- **Files:** `internal/webauthn/*`, `internal/totp/*`, `internal/auth/{signin,me}.go`.
- **Tests:** `TestEmailCode_Once_Expires_ReplacedByNew`; `TestEmailCode_FiveTries`; `TestEmailCode_SendAnswersAlike`; `TestPasskey_RegisterAndSignIn` (a software authenticator in the test); `TestPasskey_NeverAsksSecondFactor`; `TestTOTP_RFC6238Vectors`; `TestTOTP_CodeOnce`; `TestTOTP_RecoveryCodeOnce`; `TestTOTP_RemoveNeedsCodeOrFreshSignin`.

### H.7 A user's own account
- **Needs:** H.3, H.6.
- **Read:** `10-heimdall.md` section 6.11; this file section 6.9.
- **Tests:** one per route of section 6.9; `TestDeleteUser_LeavesNoPersonalValue` (every column of every table is read and compared with the values the test set); `TestDeleteUser_PublishesOnce_SafeTwice`; `TestOwnerCannotDeleteSelf`; `TestLastSigninMethod_<each way>`; `TestExport_Contents`.

### H.8 Users, groups, attributes
- **Needs:** H.3.
- **Read:** `10-heimdall.md` sections 6.9, 5.1; this file section 7.
- **Tests:** one per route; `TestAttrs_Validation` (names, value types, 4096 bytes); `TestAttrs_UserCannotWriteOwn`; `TestAttrs_InTokenByName`; `TestSuspend_RevokesAndStopsKeys`; `TestUsersList_EachFilter`; `TestGroupDelete_Publishes`; `TestPatch_StaleVersion`.

### H.9 Members, invitations, the first owner
- **Needs:** H.3; for the first owner, O.5's published entry (a fake in tests).
- **Read:** `10-heimdall.md` sections 6.10, 7.2; this file sections 6.8, 7.
- **Tests:** a table test with one case per cell of 7.2 (role by permission, against a real route); `TestFirstOwner_Once`; `TestFirstOwner_WrongCode_Throttled`; `TestAdminCannotTouchOwner`; `TestLoweredRole_RevokesSessions`; `TestTransfer_NeedsFreshSignin`; `TestTransfer_AlwaysOneOwner`.

### H.10 Keys and the key record
- **Needs:** H.1, H.2.
- **Read:** `10-heimdall.md` sections 5.4, 7.3; this file section 8; foundations section 6.2.
- **Tests:** `TestKey_Format`; `TestKey_SecretShownOnce_NotStored`; `TestKey_PassesCredential`; `TestKey_RevokedRefusedWithin5s` (integration); `TestKey_ForbiddenScope`; `TestKeyRecord_RefilledAfterFlush` (integration: empty the cache, wait, the record is back within 60 seconds); `TestKey_Limit500`; `TestLastUsed_CopiedDaily`.

### H.10b A user's own keys
- **Needs:** H.10, H.8.
- **Tests:** `TestUserKey_ActsOnlyAsOwner`; `TestUserKey_ScopesWithinAllowed`; `TestUserKey_StopsOnSuspendWithin5s` (integration); `TestUserKey_SettingOff`; `TestUserKey_Limit10`; `TestUserKey_GroupsFollowUser`.

### H.11 Clients
- **Needs:** H.4.
- **Tests:** one per route; `TestFirstPartyCannotBeDeleted`; `TestClientSecret_ShownOnce`; `TestRedirectUri_Rules` (each allowed and refused form); `TestClientDelete_RevokesItsSessions`.

### H.12 The failure table
- **Needs:** all above.
- **Read:** `10-heimdall.md` section 11.
- **Do:** one integration test per row, stopping the store with `testkit.Stack(t).Stop("rqlite")` and the like.
- **Stop if:** a row cannot be reproduced; say which and why.

### H.13 Bundled tools sign in through Heimdall
- **Needs:** H.4, H.9.
- **Read:** section 12.
- **Files:** `internal/auth/tools.go`, `internal/auth/oidc.go`.
- **Tests:** `TestToolClients_UpsertedFromFile`; `TestToolClients_RemovedWhenGoneFromFile`; `TestToolClient_CannotBeChangedFromPanel`; `TestMembersOnly_UserWithoutRole_AccessDenied`; `TestMembersOnly_MinRole`; `TestMembersOnly_RoleRemoved_RenewalRefused`; `TestIdTokenAndUserinfo_CarryRole`; `TestToolSecret_NeverLoggedOrReturned`.
- **Not exercised by tests:** the tool itself (Grafana, the key service's page) is not started; the flow is tested with a standard client library standing in for it. Say so in the report.

Cards that list only tests still follow the full form: the files are those of section 1 named after the routes, and "Do" is to build the routes of the sections under "Read" in the order they are written.

## 12. Bundled tools

**The rule.** Any outside program that ships with an installation and has a page a person opens signs that person in through Heimdall, with the same account and the same role as the console. Such a tool has no accounts of its own, and its own sign-in form is switched off. A tool that cannot sign in through OpenID Connect gets no address outside the cluster.

| Tool | Reachable by a person | How |
|---|---|---|
| Grafana | yes, when `saga.grafana.enabled` | its generic OAuth sign-in, pointed at Heimdall: PKCE on, the role read from the claim `role`, strict (no role, no entry), its own form off |
| The bundled key service's page | off by default; the owner only when switched on | its OIDC sign-in method, with a role bound to the claim `role = owner` |
| ClickHouse, the cache, the queue, rqlite, the object store's own console | no | not exposed; reached only by services inside the cluster |

Checked on 2026-12-11 in the two tools' own documentation: Grafana's generic OAuth reads a role with an expression over the identity token and then the user information, can refuse a user without a role, and supports PKCE; OpenBao's JWT/OIDC method signs in to its page by the code flow with PKCE and binds a role to claims. Not checked: whether the object store's console can sign in this way; until it is, it stays unexposed.

**What Heimdall does for it.**

1. A client has two more columns. `members_only = 1`: only a user who holds a role may sign in to it. `tool = 1`: the client is declared by the deployment and cannot be changed or deleted from the panel (`409 in_use`).
2. **Declared by the deployment.** The chart makes one random secret per tool, keeps it in a Kubernetes Secret, and gives it to the tool and to Heimdall. Heimdall reads the file named by `ODIN_TOOL_CLIENTS_FILE` at start and every 5 minutes:

   ```json
   [ { "id": "cli_grafana", "name": "Grafana", "secret": "...", "redirect_uris": ["<base>/grafana/login/generic_oauth"], "logout_uris": ["<base>/grafana/login"], "min_role": "reader" } ]
   ```

   For each entry it upserts the client (confidential, `first_party = 1`, `members_only = 1`, `tool = 1`, the secret stored as its hash). A tool client that is no longer in the file is deleted and its sessions revoked. `min_role` is kept in memory, not in the table. No product calls another for this, and no person types a secret.
3. **At `GET /heimdall/authorize` and at every token grant** for a `members_only` client: the user's role is read; none, or one below `min_role`: `access_denied` (at the token route, `invalid_grant`, and the session is revoked). So a member whose role is removed loses the tool at the next renewal, at most `heimdall.token.access_minutes` later.
4. **The role is where a tool can read it.** The identity token and `GET /heimdall/userinfo` carry `role` (absent when the user has none) whenever the scope `openid` was given. This holds for every client.
5. Sign-out: the tool's sign-out address is Heimdall's `GET /heimdall/logout` with the tool's registered return address.

**Roles in a tool.** Grafana: `owner` and `admin` are its admin, `developer` its editor, `reader` its viewer. What a member may see in a tool is still decided by what the tool itself can reach: Grafana's data source cannot read content (`41-saga-build.md` section 2), whatever the role.

# Odin specification, 10: Heimdall

Heimdall is sign-in for an installation: accounts, the ways to sign in, tokens, the panel's members and their roles, clients, and keys for servers.

It rests on `00-foundations.md`. Decided with the owner on 2026-12-11; section 14 lists what the designer chose alone and the owner may change.

The exact tables, cache values, requests, answers and task cards are in `11-heimdall-build.md`. A builder reads both.

## 1. Goal and limits

Heimdall does:

- registration and sign-in of users by email and password, by an outside OpenID Connect provider (SSO), by a code sent to the email address, and by passkey; an optional second factor by time-based code;
- sessions, access tokens and refresh tokens, and their revocation;
- the role of a standard OpenID Connect provider, so that any client library can sign users in;
- members of the panel, four fixed roles, invitations;
- groups of users and custom attributes on a user;
- keys for the tenant's servers, and a user's own keys.

Heimdall does not:

- keep two kinds of account. There is one pool. A member is a user who holds a role;
- bind a token to a device. There are no device keys, no signed list of devices and no recovery key;
- speak SAML (section 15);
- send mail itself. It asks Odin's mail service through the queue (section 8).

## 2. Services

One program, `heimdall`, with three run modes.

| Service | Run as | Duty | Load |
|---|---|---|---|
| auth | `heimdall auth` | sign-in, registration, the OpenID Connect routes, tokens, sessions, a user's own account | every sign-in and every token renewal |
| members | `heimdall members` | users as the panel sees them, groups, members, invitations, sign-in providers, clients | the panel only |
| keys | `heimdall keys` | keys for servers, and the published key record | the panel, and the upkeep of the record |

Prefixes at the entry:

| Path prefix | Service |
|---|---|
| `/heimdall/.well-known/`, `/heimdall/authorize`, `/heimdall/token`, `/heimdall/userinfo`, `/heimdall/revoke`, `/heimdall/logout` | auth |
| `/heimdall/v1/signin/`, `/heimdall/v1/register/`, `/heimdall/v1/password/`, `/heimdall/v1/me`, `/heimdall/v1/install/` | auth |
| `/heimdall/v1/users`, `/heimdall/v1/groups`, `/heimdall/v1/members`, `/heimdall/v1/invites`, `/heimdall/v1/providers`, `/heimdall/v1/clients` | members |
| `/heimdall/v1/keys` | keys |

## 3. Ids

| Prefix | Record |
|---|---|
| `usr` | user |
| `idn` | a user's identity at an outside provider |
| `idp` | an outside sign-in provider |
| `pky` | passkey |
| `ses` | session |
| `grp` | group |
| `inv` | invitation |
| `cli` | client |
| `key` | key |
| `sgk` | signing key |
| `txn` | sign-in transaction |

## 4. Data

### 4.1 Tables in rqlite

Every table also has `tenant_id TEXT NOT NULL`; it is left out below. Times are integer milliseconds.

**`heimdall_user`**

| Column | Type | Note |
|---|---|---|
| `id` | TEXT, primary key | `usr_...` |
| `email` | TEXT | as the user typed it |
| `email_norm` | TEXT, unique | NFC, lower case |
| `email_verified_at` | INTEGER, null | |
| `display_name` | TEXT | not unique; at most 100 characters |
| `locale` | TEXT, null | the user's language, as a BCP 47 tag; set from the portal; null means the installation's default |
| `status` | TEXT | `active`, `suspended` or `deleted` |
| `attributes` | TEXT | a JSON object; at most 4096 bytes; section 6.9 |
| `created_at`, `updated_at`, `last_signin_at` | INTEGER | `last_signin_at` is written at most once an hour per user |

A deleted user keeps the row with `status = deleted`, `email`, `email_norm` and `display_name` replaced by the id, and `attributes` emptied, so that ids in other products still resolve to "deleted user".

**`heimdall_password`**: `user_id` (primary key), `hash` (the Argon2id string), `updated_at`.

**`heimdall_provider`** (an outside sign-in provider)

| Column | Type | Note |
|---|---|---|
| `id` | TEXT, primary key | `idp_...` |
| `kind` | TEXT | `google`, `apple`, `microsoft`, `github` or `oidc` |
| `name` | TEXT | shown on the sign-in page |
| `issuer` | TEXT | the issuer's address; fixed for the named kinds |
| `client_id` | TEXT | |
| `client_secret_sealed` | BLOB | sealed with the key `odin-heimdall-secrets` (`20-odin.md` section 4) |
| `scopes` | TEXT | space separated; default `openid email profile` |
| `allowed_domains` | TEXT | a JSON list; empty means any |
| `join_verified_email` | INTEGER | 1: an account at this provider joins the existing user with the same verified address |
| `enabled` | INTEGER | |
| `created_at`, `updated_at` | INTEGER | |

**`heimdall_identity`**: `id`, `user_id`, `provider_id`, `subject` (the provider's id of the person), `created_at`, `last_used_at`. Unique on (`provider_id`, `subject`).

**`heimdall_passkey`**: `id`, `user_id`, `credential_id` (unique), `public_key`, `sign_count`, `name`, `created_at`, `last_used_at`.

**`heimdall_totp`**: `user_id` (primary key), `secret_sealed`, `confirmed_at` (null until the user proves a first code).

**`heimdall_group`**: `id`, `name` (unique), `created_at`. **`heimdall_group_member`**: `group_id`, `user_id`, primary key on both.

**`heimdall_member`**: `user_id` (primary key), `role` (`owner`, `admin`, `developer`, `reader`), `added_by`, `added_at`. Exactly one row has the role `owner`.

**`heimdall_invite`**: `id`, `email_norm`, `role` (null: an invitation to register only), `token_hash`, `expires_at`, `used_at`, `created_by`, `created_at`.

**`heimdall_client`**

| Column | Type | Note |
|---|---|---|
| `id` | TEXT, primary key | `cli_...`; this is the OpenID Connect `client_id` |
| `name` | TEXT | shown on the sign-in page |
| `kind` | TEXT | `public` (a browser or mobile app; PKCE, no secret) or `confidential` (a server; has a secret) |
| `secret_hash` | TEXT, null | SHA-256 of the secret |
| `redirect_uris` | TEXT | a JSON list; compared exactly |
| `first_party` | INTEGER | 1 for Yggdrasil, Draupnir and `odin-internal`; made at installation; cannot be deleted |
| `direct_signin` | INTEGER | 1: this client may start a sign-in with the direct API of section 7.1 |
| `created_at`, `updated_at` | INTEGER | |

**`heimdall_key`**

| Column | Type | Note |
|---|---|---|
| `id` | TEXT, primary key | `key_...` |
| `name` | TEXT | |
| `hash` | TEXT, unique | hex SHA-256 of the whole key string |
| `hint` | TEXT | the last four characters, for display |
| `owner_user` | TEXT, null | set for a user's own key (section 6.12); null for an installation key |
| `scopes` | TEXT | a JSON list; section 7.3 |
| `expires_at` | INTEGER, null | |
| `created_by`, `created_at` | | |
| `revoked_at` | INTEGER, null | |
| `last_used_on` | TEXT, null | a date; written at most once a day |

**`heimdall_signing_key`**: `id` (`sgk_...`, used as `kid`), `public_jwk`, `private_sealed` (sealed with `odin-heimdall-signing`; opened into the memory of the service `auth` at start and never written unsealed), `created_at`, `active_from`, `retired_at`.

**`heimdall_consent`**: `user_id`, `client_id`, `scopes`, `granted_at`: what a user allowed an application that is not first-party to see.

The record of migrations is the shared runner's table `heimdall_schema_migration`.

### 4.2 Entries in the cache

All under the prefix `heimdall:`. A lost cache signs every user out and loses codes in flight. Nothing else is lost.

| Key | Value | Life |
|---|---|---|
| `ses:<session id>` | user, client, created, last seen, how the user signed in, user agent family, expiry | `heimdall.session.max_days` |
| `user_ses:<user id>` | the set of that user's session ids | as the longest session |
| `rt:<SHA-256 of a refresh token>` | session id, generation number | as the session |
| `txn:<transaction id>` | the state of one sign-in (section 6.1) | 10 minutes |
| `code:<transaction id>` | hash of the email code, tries left | 10 minutes |
| `authcode:<SHA-256>` | session, client, redirect address, PKCE challenge, nonce | 60 seconds; read once |
| `reset:<SHA-256>` | user id | 30 minutes; read once |
| `verify:<SHA-256>` | user id, address | 24 hours; read once |
| `throttle:<what>:<who>` | a counter | section 6.8 |
| `revoked:ses:<id>`, `revoked:usr:<id>`, `revoked:key:<id>` | the time it was set | the longest access token life |
| `bs:<SHA-256 of the browser cookie>` | the browser's sign-in, which lets a second client skip the sign-in page | as the session |
| `key:<SHA-256 of a key string>` | **published**: section 5.4 | until revoked or expired |
| `mail:<user id>` | **published**: section 5.5 | while the user exists |

## 5. Contracts other products rely on

### 5.1 The access token

A JWT, `ES256`, header `kid`. Life: `heimdall.token.access_minutes` (default 10).

| Claim | Value |
|---|---|
| `iss` | `<base>/heimdall` |
| `sub` | the user's id |
| `tid` | the tenant's id |
| `aud` | `["odin", <client id>]` |
| `sid` | the session's id |
| `cid` | the client's id |
| `iat`, `exp` | seconds |
| `role` | the member's role; absent for a user with none |
| `groups` | the ids of the user's groups; absent if none |
| `attrs` | the user's attributes whose names are in `heimdall.token.attribute_names`; absent if none |
| `amr` | how the user signed in: `pwd`, `sso`, `otp` (email code), `passkey`, plus `mfa` when a second factor was passed |

The token is at most 4096 bytes. If `attrs` would make it larger, `attrs` is left out and the event `heimdall.token.attrs_dropped` is published once an hour at most.

A change of role, groups or attributes reaches a token when it is next renewed, so within `heimdall.token.access_minutes`. Removing a member or lowering a role also revokes that user's sessions, so it takes effect within 5 seconds.

### 5.2 The identity token

Issued on the OpenID Connect routes when the scope `openid` is asked. Claims: `iss`, `sub`, `aud` (the client), `iat`, `exp`, `nonce`, `auth_time`, `amr`; with the scope `email`: `email`, `email_verified`; with the scope `profile`: `name`.

### 5.3 The published keys

`GET /heimdall/.well-known/jwks.json`: every signing key that is active or was retired less than 24 hours ago.

### 5.4 The published key record

The cache entry `heimdall:key:<hash>`:

```json
{ "key_id": "key_...", "user": null, "scopes": ["huginn.call", "act_for_user"], "expires_at": null }
```

`user` is the owner of a user's own key, else null. A call with such a key is that user's call: the service sets `user` in the context and fills `groups` from the record's `groups` field, which Heimdall keeps up to date for such keys.

Written when a key is made. Deleted when it is revoked. The service `keys` checks every 60 seconds that each key of `heimdall_key` that is neither revoked nor expired has its entry, and writes the missing ones, so that a lost cache heals by itself.

### 5.5 The published mail record

The cache entry `heimdall:mail:<user id>`: the user's `locale`, and the user's address, sealed with the key `odin-mail-address`, which Heimdall may only encrypt with and only Odin's mail service may open. Written when a user is made or the address changes, removed when the user is deleted, and checked every 60 seconds like the key record. It lets the mail service reach a user by id, so that no message carries an address.

## 6. Flows and rules

### 6.1 A sign-in transaction

Every sign-in, by any way, runs inside a transaction.

1. `POST /heimdall/v1/signin/start` with the client, and for the OpenID Connect route the validated request. Heimdall makes `txn_...` and answers with the ways switched on.
2. The user passes one **first factor**: password, an outside provider, an email code or a passkey.
3. If the user has a confirmed time-based code and the first factor was not a passkey, the transaction waits for the **second factor**.
4. If the address is not verified and `heimdall.signin.require_verified_email` is on, the transaction waits for the verification.
5. `POST /heimdall/v1/signin/finish` makes the session and answers with tokens (direct API) or with an authorization code (OpenID Connect).

A transaction lives 10 minutes, is bound to the client it started with, and finishes once. A suspended or deleted user is refused at step 2 with the same answer as a wrong password.

### 6.2 Password

- A password has at least 10 characters and at most 256. No rule on its composition.
- Stored as Argon2id.
- A wrong address and a wrong password give the same answer (`401 invalid_credentials`) after the same time: when no user is found, a fixed dummy hash is checked.
- Reset: `POST /heimdall/v1/password/forgot` always answers `204`. If the address belongs to an active user, a link with a single-use token goes to that address. `POST /heimdall/v1/password/reset` sets the new password and revokes every session of the user.
- Changing one's own password needs the present one and revokes every other session.

### 6.3 An outside provider (SSO)

- The authorization code flow with PKCE and `nonce`, against the provider's discovery document. `github` has no discovery document; its addresses are fixed in the code and the email address is read from its API.
- The identity token's signature is checked against the provider's published keys; `iss`, `aud`, `exp` and `nonce` are checked.
- If `allowed_domains` is not empty, the address's domain must be in it.
- Finding the user:
  1. an identity with this provider and subject exists: that user;
  2. else, the provider says the address is verified, `join_verified_email` is 1, and a user with that address exists: a new identity joins that user;
  3. else, registration is allowed (section 6.6): a new user is made, with the address verified if the provider says so;
  4. else `403 registration_closed`.
- An address the provider does not call verified never joins an existing user.

### 6.4 Email code

- Six digits, valid 10 minutes, five tries, bound to the transaction. A new code kills the old one.
- `POST .../send` always answers `204`, whether or not the address is known. If registration is open, an unknown address gets a code too, and passing it makes the user.
- The mail holds the code and the client's name, and no link.

### 6.5 Passkey and the second factor

- Passkeys follow WebAuthn, with the base address's host as the relying party. A passkey is added only by a signed-in user. Signing in with a passkey counts as two factors.
- The time-based code follows RFC 6238: 6 digits, 30 seconds, one step of tolerance each way. A code is accepted once. Enrolling shows the secret once and is confirmed by a first correct code. Removing it needs a present code or a fresh sign-in.

### 6.6 Registration

`heimdall.registration.policy`:

| Value | Who may make an account |
|---|---|
| `closed` | nobody; only a member with `heimdall.users.create` |
| `invite` | whoever holds an unused invitation for that address |
| `open` | anybody |

An invitation is bound to one address, is used once and lives `heimdall.invite.days` (default 7). An invitation with a role makes the user a member when it is used.

### 6.7 Sessions and tokens

- A session lives `heimdall.session.max_days` (default 30) and ends earlier after `heimdall.session.idle_days` (default 14) with no renewal.
- A refresh token is 43 random characters, kept only as a hash, and used once: each renewal answers with a new one. Presenting an old one revokes the whole session (`401 invalid_grant`), because it means the token was copied.
- A user sees their sessions (client, user agent family, created, last seen) and may revoke any.
- Revoking writes `revoked:ses:<id>` and publishes `odin.heimdall.session.revoked`.
- Signing keys: one active key. A new one is made every `heimdall.token.signing_key_days` (default 90), published 24 hours before it signs, and the old one stays published 24 hours after it stops.

### 6.8 Throttles

| What | Limit |
|---|---|
| Wrong passwords for one address | 10 in 15 minutes, then refused for 15 minutes |
| Email codes sent to one address | 5 an hour |
| Reset mails to one address | 3 an hour |
| Sign-in starts from one network address | 60 a minute |
| Registrations from one network address | 10 an hour |

A refusal is `429 rate_limited` and never says whether the address exists.

### 6.9 Attributes and groups

- `attributes` is a JSON object with string keys (`^[a-z][a-z0-9_]{0,39}$`) and values that are strings, numbers, booleans or null. At most 4096 bytes in all.
- Written by a member with `heimdall.users.write` or a key with the scope `heimdall.users.write`. Read by those and by the user. Never written by the user.
- The names in `heimdall.token.attribute_names` (at most 10) are copied into the token's `attrs`.
- A user may be in at most 20 groups.

### 6.10 The first owner

While `heimdall_member` has no `owner`, the installer's first page calls `POST /heimdall/v1/install/first-owner` with the setup code, an address and a password. Heimdall checks the code against the hash in the published entry `odin:install` (`20-odin.md` section 6.2), in constant time, and that the state is `fresh`. It makes the user, verified, with the role `owner`. A wrong code answers `403 setup_code_invalid`; at most 5 tries a minute per network address. Once an owner exists the route answers `409 owner_exists` forever. This route and the sign-in routes are open during installation.

The owner's role moves only by `POST /heimdall/v1/members/transfer-owner`, called by the owner after a fresh sign-in. The former owner becomes `admin`.

### 6.11 Deleting and exporting a user

- A user may delete their own account; a member with `heimdall.users.delete` may delete any user but the owner.
- Deletion revokes every session, removes the password, identities, passkeys, time-based code and group memberships, blanks the row (section 4.1) and publishes `odin.heimdall.user.deleted`, on which every other product removes that user's data.
- `GET /heimdall/v1/me/export` answers with the user's own record, identities (provider and date only), passkey names, groups and attributes.

### 6.12 A user's own keys

- While `heimdall.keys.user_keys` is on, a signed-in user may make keys for themselves: `GET`, `POST /heimdall/v1/me/keys`, `DELETE /heimdall/v1/me/keys/{id}`. At most 10 per user.
- Such a key acts as its owner and nobody else. It may hold only the scopes other products mark as allowed for a user's key (`30-huginn.md`: `huginn.call`; `50-muninn.md`: `muninn.user`). It never holds `act_for_user` or any scope of Heimdall.
- It stops working when its owner is suspended or deleted: Heimdall removes the published records of that user's keys.
- A member with `heimdall.users.write` may list and revoke a user's keys, never see their secrets.

## 7. Permissions

### 7.1 Routes and who may call them

`U` a signed-in user, for their own account. `anon` no credentials.

**OpenID Connect (auth)**

| Route | Caller | Does |
|---|---|---|
| `GET /heimdall/.well-known/openid-configuration` | anon | the discovery document |
| `GET /heimdall/.well-known/jwks.json` | anon | the published keys |
| `GET /heimdall/authorize` | anon | validates `client_id`, `redirect_uri` (exact match), `response_type=code`, `code_challenge` (S256, required), `scope`, `state`, `nonce`; starts a transaction and sends the browser to Draupnir's sign-in page |
| `POST /heimdall/token` | client | `authorization_code` (with the PKCE verifier; a confidential client also proves its secret) and `refresh_token` |
| `GET /heimdall/userinfo` | U | `sub`, `role` if the user holds one, and `email`, `email_verified`, `name` by scope |
| `POST /heimdall/revoke` | client | revokes the session of a refresh token |
| `GET /heimdall/logout` | anon | ends the browser's session and returns to a registered address |

**Sign-in routes (auth).** They serve a transaction made by `GET /heimdall/authorize` for any client; `signin/start` makes one without the OpenID Connect routes and is only for a client with `direct_signin = 1`

| Route | Caller | Does |
|---|---|---|
| `POST /heimdall/v1/signin/start` | anon | section 6.1 |
| `POST /heimdall/v1/signin/password` | anon | first factor |
| `POST /heimdall/v1/signin/email-code/send`, `.../verify` | anon | first factor |
| `POST /heimdall/v1/signin/passkey/options`, `.../verify` | anon | first factor |
| `GET /heimdall/v1/signin/sso/{provider id}` | anon | sends the browser to the provider |
| `GET /heimdall/v1/signin/sso/callback` | anon | the provider's return |
| `POST /heimdall/v1/signin/totp` | anon | second factor |
| `POST /heimdall/v1/signin/consent` | anon | the user allows or refuses an application that is not first-party |
| `POST /heimdall/v1/signin/finish` | anon | tokens, or an authorization code |
| `POST /heimdall/v1/register` | anon | by the policy of section 6.6; sends the verification mail |
| `POST /heimdall/v1/register/verify` | anon | proves the address |
| `POST /heimdall/v1/password/forgot`, `.../reset` | anon | section 6.2 |

**A user's own account (auth)**

| Route | Does |
|---|---|
| `GET /heimdall/v1/me`, `PATCH /heimdall/v1/me` | reads; changes the display name and the language |
| `POST /heimdall/v1/me/password` | changes the password |
| `POST /heimdall/v1/me/email` | starts a change of address; it takes effect when the new address is proved |
| `GET`, `POST`, `DELETE /heimdall/v1/me/passkeys[/{id}]` | |
| `POST /heimdall/v1/me/totp`, `POST .../confirm`, `DELETE` | |
| `GET`, `DELETE /heimdall/v1/me/identities[/{id}]` | the last way to sign in cannot be removed |
| `GET`, `DELETE /heimdall/v1/me/sessions[/{id}]` | |
| `GET`, `POST`, `DELETE /heimdall/v1/me/keys[/{id}]` | section 6.12 |
| `GET /heimdall/v1/me/export`, `DELETE /heimdall/v1/me` | section 6.11 |

**The panel (members, keys)**

| Route | Permission |
|---|---|
| `GET /heimdall/v1/users`, `GET .../{id}` | `heimdall.users.read` |
| `POST /heimdall/v1/users` | `heimdall.users.create` |
| `PATCH /heimdall/v1/users/{id}` (display name, status, attributes, groups) | `heimdall.users.write` |
| `DELETE /heimdall/v1/users/{id}` | `heimdall.users.delete` |
| `DELETE /heimdall/v1/users/{id}/sessions` | `heimdall.users.write` |
| `GET /heimdall/v1/groups` | `heimdall.users.read` |
| `POST`, `PATCH`, `DELETE /heimdall/v1/groups[/{id}]` | `heimdall.groups.write` |
| `GET /heimdall/v1/members`, `GET /heimdall/v1/invites` | `heimdall.members.read` |
| `PUT`, `DELETE /heimdall/v1/members/{user id}` | `heimdall.members.write` |
| `POST`, `DELETE /heimdall/v1/invites[/{id}]` | `heimdall.members.write` for an invitation with a role, else `heimdall.users.create` |
| `POST /heimdall/v1/members/transfer-owner` | `heimdall.owner.transfer` |
| `GET /heimdall/v1/providers`, `GET /heimdall/v1/clients` | `heimdall.config.read` |
| `POST`, `PATCH`, `DELETE /heimdall/v1/providers[/{id}]`, `POST .../{id}/test` | `heimdall.config.write` |
| `POST`, `PATCH`, `DELETE /heimdall/v1/clients[/{id}]`, `POST .../{id}/secret` | `heimdall.config.write` |
| `GET /heimdall/v1/keys` | `heimdall.keys.read` |
| `POST /heimdall/v1/keys`, `DELETE /heimdall/v1/keys/{id}` | `heimdall.keys.write` |

A key's secret and a client's secret are shown once, in the answer that makes them. A provider's secret is never returned.

### 7.2 What each role holds

| Permission | owner | admin | developer | reader |
|---|---|---|---|---|
| `heimdall.users.read` | yes | yes | yes | yes |
| `heimdall.users.create`, `.write`, `.delete` | yes | yes | no | no |
| `heimdall.groups.write` | yes | yes | no | no |
| `heimdall.members.read` | yes | yes | yes | yes |
| `heimdall.members.write` | yes | yes | no | no |
| `heimdall.owner.transfer` | yes | no | no | no |
| `heimdall.config.read` | yes | yes | yes | yes |
| `heimdall.config.write` | yes | yes | no | no |
| `heimdall.keys.read` | yes | yes | yes | yes |
| `heimdall.keys.write` | yes | yes | yes | no |

An `admin` cannot change or remove the `owner`, and cannot give the role `owner`. Nobody removes their own role except by leaving (`DELETE /heimdall/v1/members/{own id}`), which the owner cannot do.

The general rule for every product: `reader` holds every `*.read`; `developer` adds keys and the things a developer sets up (each product says which); `admin` holds everything but the owner's acts; `owner` holds everything.

### 7.3 Key scopes

A key holds a list of scopes. A scope is a permission's name, or `act_for_user`. Heimdall's own: `heimdall.users.read`, `heimdall.users.create`, `heimdall.users.write`, `heimdall.users.delete`, `heimdall.groups.write`. A key never holds `heimdall.members.*`, `heimdall.config.*`, `heimdall.keys.*` or `heimdall.owner.*`. Other products list their scopes in their own specifications.

## 8. The queue

Published by Heimdall. `data` holds ids only.

| Subject | When | `data` |
|---|---|---|
| `odin.heimdall.user.created` | an account is made | `user` |
| `odin.heimdall.user.updated` | status, groups or attributes change | `user`, `fields` |
| `odin.heimdall.user.deleted` | section 6.11 | `user` |
| `odin.heimdall.user.signed_in` | a session is made | `user`, `session`, `client`, `amr` |
| `odin.heimdall.signin.failed` | a first or second factor fails | `reason`; `user` if known |
| `odin.heimdall.group.deleted` | a group is removed | `group` |
| `odin.heimdall.session.revoked` | one or all sessions of a user end | `user`, `sessions` |
| `odin.heimdall.member.changed` | a role is given, changed or removed | `user`, `role` (empty when removed), `by` |
| `odin.heimdall.key.created`, `.revoked` | | `key`, `by` |
| `odin.heimdall.config.changed` | a provider or a client changes | `kind`, `id`, `by` |
| `odin.heimdall.token.attrs_dropped` | section 5.1 | `user` |

Asked of Odin's mail service with the command `odin.cmd.mail.send` (`20-odin.md` section 10): the email code, the verification link, the reset link, the invitation, and a notice to the user when a password, an address or a second factor changes. A request names the user by id. For an address that is not yet a user's, it carries the address sealed for the mail service.

Listened to: `odin.odin.setting.changed` for Heimdall's own settings.

## 9. Settings

| Name | Type | Default | Limits |
|---|---|---|---|
| `heimdall.registration.policy` | text | `invite` | `closed`, `invite`, `open` |
| `heimdall.signin.password.enabled` | bool | true | |
| `heimdall.signin.email_code.enabled` | bool | false | needs mail set up |
| `heimdall.signin.passkey.enabled` | bool | true | |
| `heimdall.signin.totp.enabled` | bool | true | |
| `heimdall.signin.require_verified_email` | bool | true | forced to false while mail is not set up |
| `heimdall.token.access_minutes` | number | 10 | 1 to 60 |
| `heimdall.token.attribute_names` | list | empty | at most 10 names |
| `heimdall.token.signing_key_days` | number | 90 | 7 to 365 |
| `heimdall.session.max_days` | number | 30 | 1 to 365 |
| `heimdall.session.idle_days` | number | 14 | 1 to `max_days` |
| `heimdall.invite.days` | number | 7 | 1 to 30 |
| `heimdall.keys.user_keys` | bool | true | |

At least one first factor must stay on. The setting that would switch the last one off is refused (`409 last_signin_method`).

Outside providers are records (`heimdall_provider`), not settings.

## 10. Pages

Heimdall serves no page. The pages are in the two front ends and call the routes above.

| Front end | Pages |
|---|---|
| Draupnir | sign in (lists the ways that are on), register, verify the address, forgot and reset the password, the second factor, consent to return to a client; my account: profile, password, passkeys, second factor, linked providers, sessions, export, delete |
| Yggdrasil | users (search, filter by group, status and attribute; one user's page with sessions and attributes), groups, members and invitations, sign-in methods and outside providers (with a "test" button), clients, keys |

Their look and layout are in `60-yggdrasil.md` and `70-draupnir.md`.

## 11. Limits and failure

| If | Then |
|---|---|
| rqlite has no leader | sign-in with an existing session and token renewal still work (they need only the cache and a read). Registration, password change and every panel write answer `503 store_unavailable` |
| The cache is down | every sign-in and renewal answers `503 cache_unavailable`. Tokens already issued keep working until they expire, and revocations do not take effect while it is down |
| The cache was emptied | every user signs in again; the published key records are rewritten within 60 seconds (section 5.4) |
| An outside provider is down | that way answers `502 provider_unavailable`; the others work |
| Mail is not set up | email code, verification and reset are off; the panel says so |

Heimdall's limits: 20 outside providers, 100 clients, 500 keys, 1000 groups.

## 12. Error codes

| Code | Status | Meaning |
|---|---|---|
| `invalid_credentials` | 401 | the address, the password or the code is wrong |
| `invalid_token` | 401 | `00-foundations.md` section 6.1 |
| `invalid_key` | 401 | `00-foundations.md` section 6.2 |
| `invalid_grant` | 401 | a code or a refresh token is wrong, used or expired |
| `second_factor_required` | 401 | the transaction waits for the second factor |
| `email_not_verified` | 403 | the transaction waits for the verification |
| `registration_closed` | 403 | section 6.6 |
| `domain_not_allowed` | 403 | section 6.3 |
| `direct_signin_not_allowed` | 403 | the client may use only the OpenID Connect routes |
| `forbidden` | 403 | the caller lacks the permission |
| `transaction_expired` | 410 | section 6.1 |
| `email_taken` | 409 | only on routes of the panel and of a signed-in user; never on registration, which answers alike for a known and an unknown address |
| `owner_exists` | 409 | section 6.10 |
| `setup_code_invalid` | 403 | section 6.10 |
| `last_signin_method` | 409 | the last way to sign in cannot be removed or switched off |
| `provider_unavailable` | 502 | section 11 |
| `store_unavailable`, `cache_unavailable` | 503 | section 11 |

## 13. Tasks

Each task's full card (needs, files, steps, tests by name) is in `11-heimdall-build.md` section 11; this table is the summary. All are in the repository `heimdall`, except H.0, whose packages are defined in `01-engineering.md` section 5.

| # | Task | Read | Done when |
|---|---|---|---|
| H.0 | In the repository `odin`: the shared packages `ids`, `errs`, `httpx` (errors, paging, idempotency, request id), `credential` (sections 6.1 to 6.3 of the foundations), `authz`, `rq` (the rqlite client with repeat-safe writes), `migrate`, `settings` (a stand-in that reads defaults until `20-odin.md` is built) | `00-foundations.md` | each package has tests for every rule of its section; `credential` passes the four refusals of section 13 point 4 |
| H.1 | The program's skeleton: three run modes, health routes, migrations for every table of section 4.1 | 2, 4.1 | `heimdall migrate` twice against `dev/compose.yaml` leaves the same tables; a second runner at the same time does no harm |
| H.2 | Signing keys and the published set; issuing and renewing tokens; sessions in the cache; revocation | 5.1, 5.3, 6.7 | a token passes `credential`; an old refresh token revokes the session; a revoked session is refused within 5 seconds; key rotation keeps old tokens valid |
| H.3 | Sign-in transactions, password, registration by policy, verification, reset, throttles | 6.1, 6.2, 6.6, 6.8 | every row of 6.8 is tested; a known and an unknown address answer alike in body, status and time within 50 ms |
| H.4 | The OpenID Connect routes | 5.2, 7.1 | a standard client library completes the code flow with PKCE against it; a wrong redirect address, a missing challenge and a reused code are refused |
| H.5 | Outside providers: discovery, the four named kinds and `oidc`, joining and domains | 6.3 | each rule of "finding the user" has a test against a fake provider; an unverified address never joins |
| H.6 | Email code, passkey, time-based code | 6.4, 6.5 | a code works once, expires, and dies when a new one is sent; a passkey signs in; a time-based code is refused the second time |
| H.7 | A user's own account, export and deletion | 6.11, 7.1 | deletion publishes the event once and leaves no personal value in any table |
| H.8 | Users, groups and attributes for the panel; attributes in the token | 6.9, 5.1 | a token over 4096 bytes drops `attrs`; a user cannot write their own attributes |
| H.9 | Members, invitations, the first owner, the transfer | 6.10, 7.2 | every cell of 7.2 is tested; the first-owner route works once; an admin cannot touch the owner |
| H.10 | Keys and the published key record | 5.4, 7.3 | a revoked key is refused by `credential` within 5 seconds; an emptied cache is refilled within 60 seconds; a forbidden scope is refused |
| H.10b | A user's own keys | 6.12, 5.4 | a user's key acts only as that user; suspending the user stops the key within 5 seconds; a forbidden scope is refused |
| H.11 | Clients | 4.1, 7.1 | a first-party client cannot be deleted; a secret is shown once |
| H.12 | The failure table | 11 | each row is reproduced in a test by stopping the store named |
| H.13 | Bundled tools (Grafana, the key service's page) sign in through Heimdall | `11-heimdall-build.md` section 12 | a user without a role is refused at a tool client; a removed role ends access at the next renewal; the identity token carries the role |

Stop and ask the owner if a task would need a table of another product, a call to another product's service, or a secret in a log or a message.

## 14. Chosen by the designer, open to the owner

1. Sessions and refresh tokens live in the cache, not in rqlite, because every renewal writes. The price: an emptied cache signs every user out.
2. Other products check a key by reading the published key record in the cache (section 5.4), not by asking Heimdall.
3. The default registration policy is `invite`.
4. Email code is off by default; password and passkey are on.
5. A removed or lowered role revokes that user's sessions.
6. The limits of sections 6.8 and 11.

## 15. Later

- SAML. A provider of kind `saml` would be one more row of `heimdall_provider` and one more first factor; no table above changes.
- Roles made by the owner. Permissions are already separate strings; a role would become a row with a list of them.
- Provisioning of users from a directory (SCIM).
- A device layer for end-to-end encryption, as a feature of its own.

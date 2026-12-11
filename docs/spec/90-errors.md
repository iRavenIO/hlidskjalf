# Odin specification, 90: Error codes

Every code an installation can answer. One code has one status and one meaning everywhere (`00-foundations.md` section 7). A product's specification is the place that defines its own codes; this file is their union and is checked against them by a test.

## 1. Codes every product shares

| Code | Status | Meaning |
|---|---|---|
| `invalid_request` | 400 | the request is not well formed, or holds an unknown field; `details.field` names it |
| `missing_credentials` | 401 | the route needs a caller and got neither a token nor a key |
| `invalid_token` | 401 | a token failed a check; no word on which |
| `invalid_key` | 401 | a key is unknown, revoked or expired |
| `forbidden` | 403 | the caller is known and may not do this |
| `not_found` | 404 | no such thing, or the caller may not see it. A product may use a more exact code of its own, such as `trace_not_found` |
| `idempotency_conflict` | 409 | the same `Idempotency-Key` with another body |
| `version_conflict` | 409 | the thing changed since the caller read it; `details` gives its present version |
| `rate_limited` | 429 | with `Retry-After` |
| `internal_error` | 500 | a fault of the service; the request id finds it in the logs |
| `not_installed` | 503 | the installation is not set up yet (`20-odin.md` section 6.2) |
| `store_unavailable` | 503 | a store the route needs does not answer; `details.store` is `small` (rqlite), `trace` (ClickHouse) or `object` |
| `cache_unavailable` | 503 | the cache does not answer |
| `queue_unavailable` | 503 | the queue does not answer and what waits for it is full |
| `key_service_unavailable` | 503 | the key service does not answer; nothing sealed can be opened |
| `setup_code_invalid` | 403 | the setup code is wrong, used, or the installation already has an owner |

## 2. Heimdall

Defined in `10-heimdall.md`.

| Code | Status | Meaning |
|---|---|---|
| `invalid_credentials` | 401 | the address, the password or the code is wrong |
| `invalid_grant` | 401 | a code or a refresh token is wrong, used or expired |
| `second_factor_required` | 401 | the transaction waits for the second factor |
| `email_not_verified` | 403 | the transaction waits for the verification |
| `registration_closed` | 403 | `10-heimdall.md` section 6.6 |
| `domain_not_allowed` | 403 | `10-heimdall.md` section 6.3 |
| `direct_signin_not_allowed` | 403 | the client may use only the OpenID Connect routes |
| `transaction_expired` | 410 | `10-heimdall.md` section 6.1 |
| `email_taken` | 409 | only on routes of the panel and of a signed-in user; never on registration, which answers alike for a known and an unknown address |
| `owner_exists` | 409 | `10-heimdall.md` section 6.10 |
| `last_signin_method` | 409 | the last way to sign in cannot be removed or switched off |
| `provider_unavailable` | 502 | `10-heimdall.md` section 11 |

## 3. Odin

Defined in `20-odin.md`.

| Code | Status | Meaning |
|---|---|---|
| `setting_unknown` | 404 | no product declared it |
| `setting_invalid` | 400 | it breaks a limit or a constraint; `details` names which |
| `setting_locked` | 409 | set by the deployment |
| `resource_test_failed` | 422 | `details.cause` is one of `no_address`, `refused`, `wrong_credentials`, `timeout`, `not_allowed` (netguard) |
| `install_step_missing` | 409 | a required step is not ready |

## 4. Huginn

Defined in `30-huginn.md`.

| Code | Status | Meaning |
|---|---|---|
| `name_not_found` | 404 | no such name, or not visible to the caller, or none of its models serves this door |
| `model_unavailable` | 503 | no eligible candidate |
| `upstream_error` | 502 | every candidate failed; `details.tries` |
| `upstream_timeout` | 504 | see `30-huginn.md` |
| `ceiling_reached` | 429 | `details`: `subject_kind`, `window`, `resets_at` |
| `meter_unavailable` | 503 | `30-huginn.md` section 7.1 |
| `price_missing` | 503 | `30-huginn.md` section 7.2 |
| `guard_refused` | 400 | `details`: `guard`, and `detector` or `reason` |
| `rule_refused` | 403 | `details.reason` |
| `override_not_allowed` | 403 | `30-huginn.md` section 6.5 |
| `body_too_large` | 413 | see `30-huginn.md` |
| `in_use` | 409 | `30-huginn.md` section 11.1 |
| `catalogue_invalid` | 400 | a write that would leave the catalogue inconsistent; `details` says why |

## 5. Saga

Defined in `40-saga.md`.

| Code | Status | Meaning |
|---|---|---|
| `trace_not_found` | 404 | also for a trace the caller may not see, and for an ended link |
| `content_not_kept` | 409 | the action needs content and the level is `facts` |
| `evals_key_missing` | 409 | `40-saga.md` section 11.1 |
| `media_type_refused` | 415 | `40-saga.md` section 6 |
| `media_too_large` | 413 | see `40-saga.md` |
| `span_invalid` | 400 | `details` names the span and the field |
| `prompt_not_found` | 404 | see `40-saga.md` |

## 6. Muninn

Defined in `50-muninn.md`.

| Code | Status | Meaning |
|---|---|---|
| `space_not_found` | 404 | also for what the caller may not see |
| `file_not_found` | 404 | also for what the caller may not see |
| `space_full` | 413 | see `50-muninn.md` |
| `file_too_large` | 413 | see `50-muninn.md` |
| `path_invalid` | 400 | `details.reason` |
| `sql_refused` | 400 | a statement outside the rules of `50-muninn.md` section 8; `details.reason` |
| `sql_timeout` | 408 | see `50-muninn.md` |
| `dimension_mismatch` | 400 | a vector of the wrong length |
| `embed_unavailable` | 409 | the action needs the embedding name |
| `consent_needed` | 403 | `50-muninn.md` section 5.2 |
| `content_closed` | 403 | `muninn.members.access` is `never` |

## 7. Rules

- A new code is added to its product's specification and to this file in the same change.
- A code is never reused for another meaning, and never removed while a released client library names it.
- On Huginn's doors an error is wrapped in the door's own error shape, so that a provider's library reads it; the code of this file is inside it (`30-huginn.md` section 16).
- The front ends and the client libraries show the words of `message` and branch only on `code`.

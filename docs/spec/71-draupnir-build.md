# Odin specification, 71: Draupnir, the build file

`70-draupnir.md` says what the portal is and why. This file says exactly what to build: the files, each page with the routes it calls and in what order, how a section of the safe reads and writes, the table `muninn_view`, and the tasks as cards.

Read `00-foundations.md`, `60-yggdrasil.md`, `61-yggdrasil-build.md` (the portal follows its sections 3 to 5: components, the client of the API, how a page is written) and `70-draupnir.md`. Where files differ, stop and ask.

## 1. Files

```
draupnir/
  package.json, .nvmrc, tsconfig.json, eslint.config.js      as in yggdrasil; @odin/ui is a dependency
  api/                       copies of heimdall.yaml, odin.yaml, huginn.yaml, muninn.yaml, with api/SOURCES
  app/
    index.html, vite.config.ts (base: '/')
    src/main.tsx, src/router.tsx
    src/auth/                oidc.ts, AuthProvider.tsx (as the console's, client cli_draupnir, redirect <origin>/callback)
    src/api/                 client.ts, generated/, hooks/
    src/boot/                publicSettings.ts (brand and portal), language.ts
    src/shell/               Shell.tsx, SignInShell.tsx
    src/pages/signin/        SignIn.tsx, SecondFactor.tsx, Register.tsx, Verify.tsx, Forgot.tsx, Reset.tsx, Consent.tsx, SignedOut.tsx, ErrorPage.tsx, useTransaction.ts
    src/pages/account/       Profile.tsx, Security.tsx, Sessions.tsx, Keys.tsx, Data.tsx
    src/pages/usage/Usage.tsx, src/pages/access/Access.tsx
    src/pages/safe/          SafeHome.tsx, Section.tsx, kinds/Notes.tsx, Files.tsx, Table.tsx, Form.tsx, Memory.tsx,
                             sql.ts (builds statements), inputs.tsx (one input and one display per column input), conflict.ts
    src/mocks/, e2e/
  locales/en.json, nl.json, de.json
  mail/<language>/<mail>.html, .txt; mail/sample.json
  serve/                     the same program as yggdrasil's serve/ (61-yggdrasil-build.md section 8), copied
  Dockerfile
```

## 2. Start-up

1. `GET /odin/v1/install`: not `installed` → the one page "This installation is being set up".
2. `GET /odin/v1/brand` → `applyBrand`, the logo, the name in the title. `GET /odin/v1/portal` → which parts exist and the texts.
3. The language (`boot/language.ts`): the signed-in user's `locale` if it is offered; else the first of `navigator.languages` whose primary tag is offered; else `default_language`. "Offered" is `odin.portal.languages` cut to the files that exist. The words of a language are loaded when chosen. Changing it in the menu calls `PATCH /heimdall/v1/me {"locale"}` when signed in, and keeps it in `localStorage` otherwise.
4. A part switched off (`show_safe`, `show_usage`, `show_keys`, `show_access`) is absent from the router's table, so its address answers the "not found" page.
5. `/` goes to: the sign-in when there is no session; else `odin.portal.home` (`/safe`, `/account`, or the outside address, which must begin with `https://`).

## 3. Signing in

The pages are driven by one transaction (`11-heimdall-build.md` section 4). `useTransaction(txn)` calls `GET /heimdall/v1/signin/transaction/{id}` and, after every step, takes the transaction body from the step's answer and routes by its `state`:

| State | Page |
|---|---|
| `first_factor` | `/signin?txn=` |
| `second_factor` | `/signin/second?txn=` |
| `verify_email` | `/verify?txn=` ("we sent you a mail"; a "send again" button with a 60 second wait) |
| `consent` | `/consent?txn=` |
| `ready` | no page: `POST /heimdall/v1/signin/finish`, then `location.replace(redirect_to)` |
| `410 transaction_expired` | `/error?code=transaction_expired` with "start again", which returns to the application named by the client if known, else to `/` |

A user who opens `/signin` without `txn` is sent to `/` (which starts the portal's own sign-in through `/heimdall/authorize`, and so comes back with a transaction).

**Sign in** (`/signin`), from `ways`, in this order, each shown only if on:

1. "Sign in with a passkey": `POST .../passkey/options`, `navigator.credentials.get`, `POST .../passkey/verify`. Also offered through the browser's autofill on the address field (conditional mediation) where the browser supports it.
2. One button per outside provider: a plain link to `/heimdall/v1/signin/sso/{id}?txn=`.
3. Address and password: `POST .../password`. The fields carry `autocomplete="username"` and `"current-password"`.
4. "Mail me a code": `POST .../email-code/send`, then a field of six digits (`autocomplete="one-time-code"`, `inputmode="numeric"`), `POST .../email-code/verify`.

Above the form: `signin_title` and `signin_text` in the language, and "to continue to <client name>" when the client is not the portal. Under it: "Forgot password", "Register" when `registration` is not `closed`, the links of terms, privacy and help.

**Errors**: `invalid_credentials` under the form in one sentence that never says which part was wrong; `rate_limited` with the wait from `Retry-After`, counting down, the button disabled meanwhile; `domain_not_allowed`, `provider_unavailable`, `email_not_verified` in words; anything else as `ErrorState`.

**Second factor**: six digits to `POST .../totp`; a link "use a recovery code" switches the field to free text.

**Register** (`/register?txn=&invite=`): address (filled and locked when the invitation's link carries it), display name, password with a "show" switch and the one rule the server has (its length, taken from the server's `invalid_request` details), the box of terms when a link is set. `POST /heimdall/v1/register`, then the transaction's state. The page says the same thing whatever the address.

**Verify** (`/verify?token=&txn=`): with a token, `POST /heimdall/v1/register/verify`; then the transaction if one is given, else "your address is confirmed" with a link to sign in.

**Forgot, reset**: `POST .../password/forgot` always shows "if that address has an account, a mail is on its way"; `/reset?token=` asks for a new password and calls `POST .../password/reset`, then links to sign in.

**Consent**: the client's name, the scopes in words (`scopes.openid` and so on in the locale file), "Allow" and "Refuse": `POST .../signin/consent`.

**Signed out**, **Error** (`/error?code=&txn=`): the words of the code, the code, and a way back.

No page of this section shows navigation. None keeps a typed password in state after its request ends.

## 4. Signed-in pages

| Page | Calls | Notes |
|---|---|---|
| Profile | `GET`, `PATCH /heimdall/v1/me`; `POST /heimdall/v1/me/email` | the change of address asks for the password, then says "confirm from the mail we sent to the new address" |
| Security | `POST /heimdall/v1/me/password`; `GET /heimdall/v1/me/passkeys`, `POST .../passkeys/options`, `navigator.credentials.create`, `POST .../passkeys`, `DELETE`; `POST /heimdall/v1/me/totp` (the `uri` drawn as a QR code by a small encoder written in the app, and shown as text), `POST .../totp/confirm` (the recovery codes in `SecretOnce`, with "download as a text file"), `DELETE`; `GET`, `DELETE /heimdall/v1/me/identities` | `409 last_signin_method` is explained in words beside the control |
| Sessions | `GET /heimdall/v1/me/sessions`, `DELETE .../{id}`, `DELETE` (all others) | the present one is marked |
| My keys | `GET`, `POST`, `DELETE /heimdall/v1/me/keys` | shown when `show_keys`; a `403` because `heimdall.keys.user_keys` is off hides the page. The new key in `SecretOnce`, with a short example of a call |
| My data | `GET /heimdall/v1/me/export` and `GET /muninn/v1/spaces/me/export`, each saved as a file by the browser; `DELETE /heimdall/v1/me` | deletion: a dialog that lists what is lost (the account, the keys, the safe), asks for the password (or a fresh sign-in when the user has none: the page starts sign-in with `prompt=login` and returns), and the typed address |
| My usage | `GET /huginn/v1/usage/me`, and `GET /huginn/v1/usage/me?group_by=day,name&from=&to=` | a bar chart by day, a table by name, a bar per ceiling with "renews on <date>". Money in dollars |
| Who saw my data | `GET /muninn/v1/spaces/me/access`, `GET .../access/requests`, `POST .../requests/{id}/answer`, `DELETE .../grants/{id}` | open requests on top, each with the reason and two buttons; live grants with "end now"; then the record as a list: when, who (the member's id, shortened), what kind of thing |

`GET /huginn/v1/usage/me` takes `group_by`, `from` and `to` as `GET /huginn/v1/usage` does, limited to the caller's own rows and to `day` and `name`; this is added to `31-huginn-build.md` section 11.

## 5. The safe

### 5.1 The table `muninn_view` (task D.9, in the repository `muninn`)

```sql
CREATE TABLE muninn_view (
  id TEXT PRIMARY KEY, tenant_id TEXT NOT NULL, position INTEGER NOT NULL,
  title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '{}', icon TEXT NOT NULL DEFAULT 'folder',
  kind TEXT NOT NULL CHECK (kind IN ('notes','table','form','memory','files')),
  source TEXT NOT NULL, config TEXT NOT NULL DEFAULT '{}', visible_to TEXT NOT NULL DEFAULT '"all"',
  can_edit INTEGER NOT NULL DEFAULT 1, enabled INTEGER NOT NULL DEFAULT 1, min_template_version INTEGER NOT NULL DEFAULT 1,
  version INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
) STRICT;
```

`title` and `description` are JSON objects of language to text; `title` must have the installation's default language.

| Kind | `source` | `config` |
|---|---|---|
| `notes` | `{"space"?: "spc_...", "folder": "notes"}` | `{"sort": "name" or "changed", "subfolders": bool, "starter": "<text of a new note>"}` |
| `files` | `{"space"?, "folder"}` | `{"types": ["image/*","application/pdf"], "max_mb": 25, "subfolders": bool}` |
| `table` | `{"space"?, "file": "data/main.db", "table": "contacts"}` | `{"columns": [Column], "sort": {"column","dir"}, "page_size": 50, "key": "id"}` |
| `form` | `{"space"?, "file", "table", "row": "first" or {"key": "<value>"}}` | `{"columns": [Column], "key": "id"}` |
| `memory` | `{}` | `{"kinds": ["fact","preference"], "labels": {"fact": {"en": "Facts"}}, "group_by": "kind" or "month", "can_add": bool}` |

`Column`: `{"name","label": {"en": "..."},"input","required": bool,"read_only": bool,"in_list": bool,"choices": [{"value","label": {...}}]}`. `key` names the column that identifies a row (default: SQLite's `rowid`).

Routes: `GET /muninn/v1/views` (a user's token) → `{"views":[...]}`: enabled, and visible (`all` or a shared group), in order of position. `GET`, `POST`, `PATCH`, `DELETE /muninn/v1/admin/views[/{id}]`, `POST /muninn/v1/admin/views/order` `{"ids"}`. At most 30.

Validation on write (`400 invalid_request` with `details.field`): the kind's `source` and `config` have the shape above; for `table` and `form`, the file, the table and every column exist in the newest active version of the default user template, read from its steps (a `spc_` source is checked against that space's file instead, through `sqlbox`'s schema); an input is one of the fourteen; `choice` and `many_choices` have choices; `visible_to` groups are ids.

### 5.2 How the portal renders a section

`Section.tsx` loads `GET /muninn/v1/views` (kept for 60 seconds), picks the section, and renders the component of its kind with `space = source.space ?? 'me'`. For a shared space, writing controls are shown only when `GET /muninn/v1/spaces` says the user may write there and `can_edit` is on.

**Notes.** List: `GET .../files?prefix=<folder>/&kind=note`; with `subfolders` off, only paths with no further `/`. Shown by the file's name without `.md`. Search box: `POST .../search` with `prefix`. A note opens at `/safe/{section}/{file id}`: `GET .../files/{id}` (keep `odin-version`); the editor is `CodeEditor` in Markdown mode with a preview tab. Saving: 1.5 seconds after the last key, and on leaving, `PUT .../files/path:<path>` with `odin-base`. New: a dialog for the name → `PUT` with `odin-base: 0` and the starter text. Rename: `POST .../move`. Delete: to the trash, with an "undo" toast that calls `restore`.

**Files.** The same listing without the kind filter. Upload: `PUT` with the file as the body, one at a time, with progress, refused in the browser when the type or the size is outside the section's config. A picture is shown from an object URL; a PDF opens in a new tab from an object URL; anything else downloads.

**Table.** Statements are built only by `sql.ts`:

```ts
function q(name: string): string                // "name" with every " doubled; refuses a name that is not in the schema
function selectPage(s: Schema, cfg: TableConfig, f: { search?: string; sort; offset: number }): { sql: string; params: unknown[] }
// SELECT <key> AS __key, <shown columns> FROM <table> [WHERE (<col> LIKE ? ESCAPE '\' OR ...)] ORDER BY <col> <dir> LIMIT ? OFFSET ?
function insertRow(s, cfg, values): Stmt        // INSERT INTO <table> (<cols>) VALUES (?, ...)
function updateRow(s, cfg, key, changed): Stmt  // UPDATE <table> SET <col> = ?, ... WHERE <key> = ?
function deleteRow(s, cfg, key): Stmt           // DELETE FROM <table> WHERE <key> = ?
```

The schema comes from `GET .../sql/schema?file=` once per visit. A column of the config that the schema lacks is left out of every statement and listed in a line "some fields are not available". Every value goes in `params`; `search` is applied to the text columns shown in the list, with `%`, `_` and `\` escaped. Reads use `POST .../sql/query` and remember the answer's `version`; writes use `POST .../sql/exec` with `base` = that version and one statement.

Wide screens show a grid with the `in_list` columns; under 640 px each row is a card with the first column as its title. A row opens a drawer with the form of all columns.

**Form.** One row: `row: "first"` reads `LIMIT 1`; if there is none and the user may edit, saving inserts. Otherwise as the table's drawer, as a page.

**Inputs** (`inputs.tsx`), each with an editor, a display, and how the value is stored:

| Input | Editor | Stored as |
|---|---|---|
| `text`, `email`, `phone`, `link` | `Input` with the matching `type` and `autocomplete` | text |
| `long_text` | `Textarea` | text |
| `number` | `NumberInput` | number |
| `money` | `NumberInput` with two decimals | integer of cents |
| `date`, `time`, `date_time` | the browser's own pickers | ISO 8601 text; `date_time` in UTC |
| `yes_no` | `Switch` | 1 or 0 |
| `choice` | `Select` | the value's text |
| `many_choices` | `MultiSelect` | a JSON list as text |
| `file` | `FileDrop` that uploads to `files/<section id>/` of the space, then keeps the file's id | the file id; the column's name should end in `_ref` so that Muninn sees the reference |

**Memory.** List: `GET .../memory?kind=` for each shown kind (or one call and grouping in the page), by `group_by`. Search: `POST .../memory/recall`. Each item: its text, its date, "written by you" or "written by an assistant" (from `author`), "forget" (`DELETE`, with an "are you sure"). "Forget all": a `ConfirmDialog` with a typed word, then a second dialog, then one `DELETE` per item with progress. Add and change when `can_add`.

**The home** (`/safe`): a card per section with its title, description and a count (`files` and `notes`: the listing's length up to 100, then "100+"; `table`: `SELECT count(*)`; `memory`: the listing's length; `form`: none).

### 5.3 A conflict (`conflict.ts`)

On `409 version_conflict`:

- **A table or a form**: read the row again by its key at the newest version. If the columns the user changed still hold the values the user started from, send the same statement again with the new `base`, once. Otherwise show a dialog with the two values of each clashing field and let the user choose per field; then send. An insert is simply sent again with the new `base`.
- **A note**: fetch the newest text. If the user's edit and the other change touch different lines (a three-way merge by lines against the text the user started from), save the merge with the new base. Otherwise show both texts side by side with `Diff` and three choices: keep mine, keep theirs, edit by hand.
- Nothing is ever sent with a base the page did not just read.

### 5.4 Sections that cannot be shown

- The source is missing: the empty state with the description; `notes` and `files` create the folder at the first write; a missing table shows "not available yet".
- The user's space is behind the template version the section needs (`min_template_version` above the version of `GET /muninn/v1/spaces/me`): "not available yet".
- Muninn is down: the error state on the safe; the account pages work.

## 6. The page "Safe" of the console (task D.10, in `yggdrasil`)

`apps/console/src/pages/data/SafeDesign.tsx`, with the routes of section 5.1 and `GET /muninn/v1/admin/templates` (the default user template, for the pickers).

- The list of sections, sortable; each row: icon, title, kind, source, visible to, on or off.
- The editor in a drawer: kind; source chosen from the template's folders and tables; for `table` and `form`, the columns read from the template's `CREATE TABLE` statements, each with label per language, input, required, read only, in list, drag to order; visibility; `can_edit`.
- **The preview**: the portal's own section components are not imported from `draupnir` (the repositories stay apart). The preview is a frame that loads `/_preview/section` of the portal with the section's definition and sample rows sent by `postMessage`; the portal's page renders the section from that message instead of from Muninn, and accepts messages only from its own origin's `/console/`. Switches: language, wide or narrow, light or dark.
- "Start from a template": for each folder a `notes` section, for each table a `table` section with every column as `text` (or `number`, `yes_no`, `date` by the declared type), all switched off until the owner turns them on.

The content policy of the console allows frames from its own origin for this (`frame-src 'self'`), and the portal allows being framed by its own origin on `/_preview/` only.

## 7. Mail templates

`mail/<language>/` for `en`, `nl`, `de`: the six mails of `70-draupnir.md` section 8, each as HTML and text, built as `61-yggdrasil-build.md` section 7 says. A test renders every mail in every language with `mail/sample.json` and checks its required variables.

## 8. Tasks

Each card follows `01-engineering.md` section 9, with `npm run check` and `npm test`.

### D.1 The app, the build, the design package, the languages, the public settings
- **Needs:** Y.1 to Y.3, Y.5.
- **Read:** sections 1, 2.
- **Tests:** `Language_Order` (profile, browser, default); `Language_OnlyOfferedAndPresent`; `PartSwitchedOff_NotInNavigation_NotByAddress` (each of the four); `NotInstalled_OnePage`; `Home_FollowsSetting`; `Locales_EveryKeyInEveryLanguage`; `BrandApplied`.

### D.2 The signing-in pages
- **Needs:** D.1; H.3 to H.6 for the end-to-end runs.
- **Read:** section 3; `11-heimdall-build.md` sections 4, 6.
- **Tests:** per state, the right page; each way against msw, asserting the requests in order; `Errors_InWords_NeverWhichPart`; `RateLimited_CountsDown`; `Register_SameWordsForAnyAddress`; `Forgot_SameWords`; `PasswordNotKeptAfterRequest`; `FormsWorkByKeyboard` and axe on each page, wide and narrow; `e2e/signin-<password|email-code|passkey|totp|sso>.spec.ts` against the stack (the mail read from the development mail box, a virtual authenticator, a fake issuer); `e2e/timing.spec.ts`: a known and an unknown address differ by less than 50 ms over 20 runs.

### D.3 Consent and the return to an application
- **Tests:** `Consent_AllowAndRefuse`; `e2e/third-party.spec.ts`: a standard OpenID Connect client (a small test page using `oidc-client-ts`) completes its flow through the pages, is asked once, and not the second time.

### D.4 My account
- **Read:** section 4. **Tests:** each action against msw; `RecoveryCodes_ShownOnce`; `Key_ShownOnce`; `LastSigninMethod_Explained`; `Delete_AsksPasswordAndAddress`; `QrEncoder_KnownVectors`.

### D.5 My usage; who saw my data
- **Tests:** `Usage_BarsAndCeilings_NoProviderNames`; `Access_AnswerYesAndNo`; `Access_EndEarly`; `Access_RecordNewestFirst`.

### D.6 The safe: the home, `notes` and `files`
- **Needs:** D.9; M.4, M.13.
- **Read:** sections 5.2 to 5.4.
- **Tests:** per kind: reading, writing, the empty state, `can_edit: false` hides every writing control; `Note_SavesAfterPause_WithBase`; `Note_Conflict_MergesDifferentLines`; `Note_Conflict_SameLines_AsksUser`; `Delete_Undo`; `Upload_RefusedTypeAndSize`; `Home_Counts`.

### D.7 The safe: `table` and `form`, every input
- **Tests:** `Sql_<each builder>` with names that need quoting; `Sql_NoTypedValueOutsideParams` (a property test: for random values with quotes, percent signs and semicolons, the statement text is the same as for a plain value); `Sql_RefusesUnknownColumn`; `Input_<each of the fourteen>_ShowsAndSaves`; `Table_Conflict_OtherRow_Resends`; `Table_Conflict_SameField_AsksUser`; `Form_FirstRow_InsertsWhenNone`; `MissingColumn_LeftOutAndSaid`; `Narrow_Cards`.

### D.8 The safe: `memory`
- **Tests:** `Memory_Grouping`; `Forget_DeletesAndRemoves`; `ForgetAll_AsksTwice`; `AddOnlyWhenAllowed`; `Author_Words`.

### D.9 In `muninn`: `muninn_view` and its routes
- **Needs:** M.8, M.15.
- **Read:** section 5.1.
- **Files (repository `muninn`):** `migrations/0002_view.sql`, `internal/rqstore/view.go`, `internal/store/views.go`.
- **Tests:** `TestViews_UserGetsOnlyVisibleAndEnabled`; `TestViews_Validate_<kind>`; `TestViews_UnknownColumnRefused`; `TestViews_Limit30`; `TestViews_Order`; `TestViews_GroupDeleted_LeavesVisibleTo`.

### D.10 In `yggdrasil`: the page "Safe"
- **Needs:** D.6 to D.9, Y.15.
- **Read:** section 6.
- **Tests:** the editor for each kind; `StartFromTemplate`; `Preview_MessageOnlyFromOwnOrigin`; `e2e/safe-design.spec.ts`: a section made in the page is shown by the portal with the same fields as the preview showed.

### D.11 Mail templates in each language
- **Tests:** section 7.

### D.12 The container
- **Tests:** as Y.18, with the base path `/`; `/_preview/` may be framed only by the same origin; every other page refuses framing.

# Odin specification, 70: Draupnir

Draupnir is the portal: the web application the users of an installation see. It signs them in, lets them manage their account, and shows them their safe: their own data in Muninn, laid out as the installation's owner designed it.

It rests on `00-foundations.md`, on the design system of `60-yggdrasil.md` section 5, and on the routes of Heimdall, Muninn and Huginn. Decided with the owner on 2026-12-11; section 13 lists what the designer chose alone and the owner may change.

## 1. Goal and limits

Draupnir does:

- hold every page of signing in and registering, for every application that signs users in through Heimdall;
- let a user manage their account, their sessions and their own keys;
- show the **safe**: sections the owner defined, each a view on the user's space;
- show a user who looked at their data, and let them answer a request to look;
- show a user their own usage;
- follow the installation's brand and the owner's choices, set in the console without code.

Draupnir does not:

- have routes or server logic of its own. Like the console it calls the products' public routes;
- show a file browser. A user sees sections, not files;
- build applications. The safe has five kinds of view, without logic and without formulas;
- have to be used. It is a complete sample: an installation may change its code, or replace it with its own front end on the same routes and the same design package.

## 2. Two ways to make it one's own

| Way | Who | What |
|---|---|---|
| Settings, from the console | the owner, without code | the brand; the languages; which parts are shown; the texts and links of the sign-in page; the sections of the safe |
| Code | a developer | fork the repository and change it, or write another front end. The chart takes the image to serve at `/` as a value |

Everything a setting can do is in sections 4 and 6.

## 3. The repository and how it runs

`draupnir` holds `app/` (the portal), `mail/` (the mail templates `draupnir/*` of `20-odin.md` section 10) and `locales/` (the words).

- The stack is that of `60-yggdrasil.md` section 3, with the design package `packages/ui` as a dependency and the density `comfortable`.
- Served as static files at `/` by a small container, with the same headers and the same rule of no request to another origin (`60-yggdrasil.md` section 4.1). Every path that no product and not the console claims answers `index.html`.
- It is the first-party public client `draupnir` of Heimdall. Signed-in pages keep tokens as the console does (`60-yggdrasil.md` section 4.2).
- It must work well on a phone: every page is laid out for a narrow screen first.
- Before sign-in it reads `GET /odin/v1/brand` and `GET /odin/v1/portal` (section 4), both public.

### 3.1 Languages

- Every word is in `locales/<language>.json`. Version 1 ships English, Dutch and German. English is complete by definition; a test fails when another language lacks a key.
- Only languages written left to right in the Latin, Greek or Cyrillic scripts are supported. Right-to-left languages are not supported in version 1.
- The language is chosen in this order: the user's own choice (kept in their profile), the browser's languages, the installation's default.
- An installation adds a language by adding a file and naming it in `odin.portal.languages`.
- Dates, numbers and money follow the language through the browser's `Intl`.
- The mail templates exist once per language: `mail/<language>/<mail>.html` and `.txt`. A mail is sent in the user's language, else the default (`20-odin.md` section 10). The container serves them at `/_mail/`, an address the entry never exposes.

## 4. The portal's settings

Declared by Odin's config service (`20-odin.md`), because Draupnir has no service. `GET /odin/v1/portal` answers them without a credential; none is secret.

| Name | Type | Default | Meaning |
|---|---|---|---|
| `odin.portal.languages` | list | `en`, `nl`, `de` | the languages offered |
| `odin.portal.default_language` | text | `en` | |
| `odin.portal.show_safe` | bool | true | the safe |
| `odin.portal.show_usage` | bool | true | "My usage" |
| `odin.portal.show_keys` | bool | true | "My keys"; also needs `heimdall.keys.user_keys` |
| `odin.portal.show_access` | bool | true | "Who saw my data"; cannot be switched off while `muninn.members.access` is `logged` or `consent` |
| `odin.portal.signin_title`, `odin.portal.signin_text` | text per language | empty | words above the sign-in form |
| `odin.portal.terms_url`, `odin.portal.privacy_url` | text | empty | links under the forms; when set, registration shows a box to tick |
| `odin.portal.support_url` | text | empty | a "Help" link |
| `odin.portal.home` | text | `safe` | where a signed-in user lands: `safe`, `account`, or an address of the customer's own application |

## 5. Pages

### 5.1 Signing in

All of these call Heimdall's routes (`10-heimdall.md` sections 6 and 7) and add no rule of their own.

| Page | Path | Does |
|---|---|---|
| Sign in | `/signin` | shows the ways Heimdall says are on for this transaction, in this order: passkey, outside providers as buttons, password, email code. Names the application the user is signing in to |
| Second factor | `/signin/second` | the code of the authenticator, or a passkey |
| Register | `/register` | only when registration is on; the fields Heimdall asks for; the box of terms; an invitation fills the address |
| Verify the address | `/verify` | from the link of a mail |
| Forgot, reset | `/forgot`, `/reset` | always answers "if that address exists, a mail was sent" |
| Consent | `/consent` | when an application that is not first-party asks: its name, what it asks to see, yes or no |
| Signed out | `/signed-out` | |
| Error | `/error` | a failed transaction: words, the code, a way back to the application |

Rules: the same answer and the same timing whether an address exists or not; a password field with a "show" switch and no rule the server does not have; the errors of Heimdall shown in words beside the field they belong to; after too many tries, the wait that Heimdall states; every form works with a password manager and with the keyboard alone.

### 5.2 My account

| Page | Path | Does |
|---|---|---|
| Profile | `/account` | display name, address (a change is proved by mail), language |
| Security | `/account/security` | password; passkeys (add, name, remove); the authenticator (set up with a QR code, recovery codes shown once, remove); linked providers (the last way to sign in cannot be removed) |
| Sessions | `/account/sessions` | where the user is signed in; end one or all others |
| My keys | `/account/keys` | make a key (shown once), see last use, revoke; shown by `odin.portal.show_keys` |
| My data | `/account/data` | export (the account from Heimdall, the space from Muninn as one archive); delete the account, which asks for the password or a passkey again and says what is lost |

### 5.3 My usage

`/usage`, from `GET /huginn/v1/usage/me`: what the user spent by day and by name, and how much is left under each ceiling that applies, as bars with the date each renews. No prices of providers and no names of providers.

### 5.4 Who saw my data

`/access`, from Muninn (`50-muninn.md` section 5):

- the record: who opened the user's data, when, and what (the kind of thing, not its content);
- open requests in the mode `consent`: who asks, their reason, for how long; yes or no. A yes can be ended early.

A new request is also sent by mail (`draupnir/access_request`).

## 6. The safe

### 6.1 The idea

The owner defines **sections**. Each section is a view on a part of every user's own space in Muninn. A Muninn template (`50-muninn.md` section 13) creates the data a new space starts with; the sections say how it is shown. A user sees a tidy application with the installation's own words, and never a path or a file name.

### 6.2 Sections

A section is a row of `muninn_view`, a table this file adds to Muninn (section 11):

| Column | Meaning |
|---|---|
| `id`, `position` | `viw_...`; the order in the navigation |
| `title`, `description` | text per language |
| `icon` | a name from the icon set |
| `kind` | `notes`, `table`, `form`, `memory`, `files` |
| `source` | what it shows (below) |
| `config` | the kind's own settings (below) |
| `visible_to` | `all`, or a list of group ids |
| `can_edit` | whether the user may change what it shows |
| `enabled` | |
| `min_template_version` | the template version a user's space must have reached for the section to be shown (default 1) |

| Kind | `source` | Shows | `config` |
|---|---|---|---|
| `notes` | a folder of the space | the notes of that folder as a list with a search box; a note opens in an editor with a preview. New, rename, delete | sort by name or by change; whether sub-folders are shown; a note to start new notes from |
| `table` | a table file and a table in it | rows as a grid on a wide screen and as cards on a phone; sort, filter, search in the shown rows; a form to add and change a row | the columns shown, in order; for each: a label per language, an input (below), required, read only, shown in the list or only in the form; the default sort; the page size |
| `form` | a table file, a table, and one row (the first, or the one with a given key) | one row as a form: "My details" | the fields, as for `table` |
| `memory` | the folder `memory/` | what was remembered about the user, grouped by `kind` or by month, with a search box; each item with its date and who wrote it; "forget" on each, "forget all" with a second question | which kinds are shown; the label of each kind per language; whether the user may add or change an item |
| `files` | a folder of the space | files with name, size and date; upload, download, delete; a picture is shown, a PDF opens in the browser | allowed types; the largest size; whether sub-folders can be made |

**Inputs of a column:** `text`, `long_text`, `number`, `money`, `date`, `time`, `date_time`, `yes_no`, `choice` (with its values and their labels), `many_choices`, `email`, `phone`, `link`, `file` (a file of the space, kept as a reference). The input also sets how a value is shown.

At most 30 sections. A section whose source does not exist in a user's space shows the empty state with the section's description, and for `notes` and `files` creates the folder on first use. A missing table is not created by the portal: that is the template's part.

### 6.3 How a section reads and writes

Only through Muninn's routes for the caller's own space (`{space}` is `me`):

| Kind | Reads | Writes |
|---|---|---|
| `notes`, `files` | `GET .../files?prefix=`, `GET .../files/{id}`, `POST .../search` with the prefix | `PUT .../files/{path}` with `odin-base`, `DELETE`, `move` |
| `table`, `form` | `POST .../sql/query` with a statement the portal builds from the section's columns | `POST .../sql/exec` with `base`, one statement per change, values always as parameters |
| `memory` | `GET .../memory`, `POST .../memory/recall` | `DELETE .../memory/{id}`; `POST`, `PATCH` when allowed |

Rules:

1. The portal builds every statement itself from the section's definition; the user types no SQL. Table and column names are checked against the file's schema and quoted.
2. On `409 version_conflict` the portal reads the newest version, applies the user's change again if it touches other rows or other text, and otherwise shows both and lets the user choose. Nothing is overwritten silently.
3. A note the user is writing is kept in the browser's memory and saved after a pause; the page says "saved" or "not saved".
4. `can_edit: false` hides every control that writes. It is a matter of display: the space is the user's own, and a user's key or another program can still write to it.
5. The safe's home, `/safe`, shows each section as a card with its title, description and a count.

Paths: `/safe`, `/safe/{section id}`, `/safe/{section id}/{item}`.

### 6.4 Designing the safe in the console

A page of the console, "Safe" (under Data, permission `muninn.config.write`; an addition to `60-yggdrasil.md` section 7.5):

- the list of sections, reordered by drag;
- the editor of one section: kind, source (chosen from the default template's folders and tables), the columns with their labels and inputs, read from the template's table;
- a preview that shows the section as a user would see it, on sample rows, in each language, wide and narrow;
- "start from a template": makes sections for every folder and table of a Muninn template, to adjust afterwards.

### 6.5 Shared spaces

A section may name a shared space instead of the user's own (`source.space`). It is then shown read only unless the user's groups may write there. This is how an installation shows every user the same reference data.

## 7. The shell

- A top bar with the installation's logo and name, the sections of the safe (a menu on a phone), and the user's menu: account, usage, who saw my data, language, theme, help, sign out.
- Signing-in pages have no navigation: the logo, the form, the links of terms and privacy.
- The states of every page are those of `60-yggdrasil.md` section 8.

## 8. Mail templates

`mail/<language>/`: `signin_code`, `verify_email`, `reset_password`, `account_changed`, `invite_user`, `access_request`. Each as HTML and as text, with variables only. They are a sample; an installation replaces them freely.

## 9. Tests owed

1. Every page against fake answers: loading, empty, error; wide and narrow; each language; both themes; axe.
2. Signing in end to end against the development stack, by every way that can run there: password, email code (read from the development mail box), passkey (a virtual authenticator), the authenticator code, an outside provider (a fake issuer).
3. The sign-in pages give the same words and take the same time for a known and an unknown address.
4. Each kind of section: reading, writing, the conflict of two tabs, the empty state, `can_edit: false`.
5. No statement sent to Muninn contains a value typed by the user outside a parameter.
6. Every language has every key.
7. No request leaves the origin.

## 10. Tasks

In the repository `draupnir`, except D.9 and D.10. Each task's full card is in `71-draupnir-build.md` section 8; this table is the summary.

| # | Task | Read | Done when |
|---|---|---|---|
| D.1 | The app, the build, the design package, the languages, the public settings | 3, 4 | the language follows the order of 3.1; a switched-off part is not in the navigation and not reachable by address |
| D.2 | The signing-in pages | 5.1 | test 2 passes for each way; test 3 passes |
| D.3 | Consent and the return to an application | 5.1 | a standard OpenID Connect client completes its flow through the pages |
| D.4 | My account | 5.2 | each action against fake answers; a secret is shown once |
| D.5 | My usage; who saw my data | 5.3, 5.4 | a request is answered and can be ended early |
| D.6 | The safe: the home, `notes` and `files` | 6 | test 4 for both kinds |
| D.7 | The safe: `table` and `form`, every input | 6.2, 6.3 | test 4 and test 5; every input shows and saves its value |
| D.8 | The safe: `memory` | 6.2 | "forget" leaves nothing; "forget all" asks twice |
| D.9 | In `muninn`: the table `muninn_view` and its routes | 11 | a user gets only the sections visible to their groups; a section with an unknown column is refused |
| D.10 | In `yggdrasil`: the page "Safe" | 6.4 | a section made in the page is shown by the portal as the preview showed it |
| D.11 | Mail templates in each language | 8 | each renders with sample data |
| D.12 | The container | 3 | headers present; test 7 passes |

Stop and ask the owner if a page needs a route no product offers, or if a section would need logic beyond section 6.

## 11. What this file asks of other specifications

- **Odin:** the settings of section 4, and the public route `GET /odin/v1/portal`. The mail `draupnir/access_request`, which must contain `link`.
- **Muninn:** the table `muninn_view` (section 6.2) in rqlite. `GET /muninn/v1/views` answers a signed-in user the enabled sections visible to them. `GET`, `POST`, `PATCH`, `DELETE /muninn/v1/admin/views[/{id}]` with `muninn.spaces.read` and `muninn.config.write`. For a user: `GET /muninn/v1/spaces/me/access/requests`, `POST .../{id}/answer` (`yes` or `no`), `DELETE /muninn/v1/spaces/me/access/grants/{id}`.
- **Yggdrasil:** the page "Safe" (section 6.4) and a page "Portal" under Platform for the settings of section 4, with a preview. The design system supports left-to-right languages only.

## 12. Limits and failure

| If | Then |
|---|---|
| Heimdall is down | no sign-in; the page says so and offers to try again |
| Muninn is down | the safe shows the error state; account pages work |
| Huginn is down | "My usage" shows the error state |
| The user's space could not be brought to the template's present version (`80-migrations.md` section 7.4) | sections that need the new version show "not available yet"; the others work |
| A section's definition no longer fits the user's table | the section shows what fits and a line that some fields are not available; nothing is written to a column that is missing |
| The installation is not installed | every page shows "This installation is being set up" |

## 13. Chosen by the designer, open to the owner

1. The portal's settings and the sections of the safe are data, set in the console. Sections belong to Muninn; the other settings to Odin.
2. `can_edit` and the choice of columns are display, not protection: the space is the user's own.
3. Five kinds of section and fourteen inputs, without logic.
4. A section may show a shared space.
5. Version 1 ships English, Dutch and German.
6. The order of the ways on the sign-in page.
7. Phone first.
8. "Who saw my data" cannot be hidden while members can open users' data.

## 14. Later

- A file browser for users.
- Right-to-left languages.
- More kinds of section: a calendar, a board, a chart.
- A user's own traces and feedback (`40-saga.md` section 20).
- Sharing a section's item with another user.

# Odin specification, 61: Yggdrasil, the build file

`60-yggdrasil.md` says what the console and the design system are and why. This file says exactly what to build: the files, the tokens as values, how a component and a page are written, the client of the API, every page with the routes it calls, and the tasks as cards.

Read `00-foundations.md`, `60-yggdrasil.md`, and for a page the build file of its product (`11`, `21`, `31`, `41`, `51`). Where files differ, stop and ask.

## 1. The workspace

```
yggdrasil/
  package.json                 npm workspaces: packages/*, apps/*
  .nvmrc                       the Node release in long-term support on the day of the build
  tsconfig.base.json           strict, noUncheckedIndexedAccess, exactOptionalPropertyTypes
  eslint.config.js, prettier.config.js
  scripts/check-tokens.mjs     fails on a raw colour or a pixel value outside tokens.css
  scripts/check-licences.mjs   fails on a dependency whose licence is not in the allowed list
  scripts/gen-api.mjs          openapi-typescript over the five descriptions
  api/                         heimdall.yaml, odin.yaml, huginn.yaml, saga.yaml, muninn.yaml: copies of each product's openapi.yaml, with the commit each was copied from in api/SOURCES
  packages/ui/
    package.json               name @odin/ui (checked against the registry at the first release)
    src/tokens.css, src/theme.ts (themes, the brand colour), src/fonts/
    src/<Component>/<Component>.tsx, .stories.tsx, .test.tsx, index.ts
    src/index.ts               every export
    .storybook/
  apps/console/
    index.html, vite.config.ts (base: '/console/')
    src/main.tsx, src/router.tsx, src/permissions.ts
    src/auth/                  oidc.ts, AuthProvider.tsx, useMember.ts
    src/api/                   client.ts, errors.ts, paging.ts, generated/<product>.ts, hooks/<product>.ts
    src/shell/                 Shell.tsx, nav.ts, CommandMenu.tsx, Banners.tsx
    src/pages/<group>/<Page>.tsx, <Page>.test.tsx
    src/locales/en.json
    src/mocks/                 msw handlers built from the descriptions, and fixtures
    e2e/                       Playwright
  mail/                        invite_member.html, .txt, alert.html, .txt, test.html, .txt
  serve/                       main.go: the container's program (section 8)
  Dockerfile
```

Scripts at the root: `npm run check` (types, lint, the two checks), `npm test` (Vitest), `npm run e2e` (Playwright; skipped, saying so, without `dev/stack.env`), `npm run build`, `npm run storybook`, `npm run gen:api`.

Allowed licences: MIT, ISC, BSD-2-Clause, BSD-3-Clause, Apache-2.0, 0BSD, OFL-1.1, CC0-1.0, Unlicense.

## 2. Tokens

`packages/ui/src/tokens.css` defines every value as a CSS variable on `:root` (light) and `[data-theme="dark"]`. Tailwind's theme maps its names to these variables and to nothing else.

| Token | Light | Dark |
|---|---|---|
| `--color-background` | `#ffffff` | `#0b0d12` |
| `--color-surface` | `#f7f8fa` | `#12151c` |
| `--color-surface-raised` | `#ffffff` | `#1a1e27` |
| `--color-border` | `#e3e6ec` | `#2a2f3a` |
| `--color-text` | `#14171f` | `#eef0f4` |
| `--color-text-muted` | `#5b6474` | `#9aa3b2` |
| `--color-success` | `#15803d` | `#4ade80` |
| `--color-warning` | `#b45309` | `#fbbf24` |
| `--color-danger` | `#b91c1c` | `#f87171` |
| `--color-info` | `#1d4ed8` | `#60a5fa` |
| `--color-primary` and its family | from the brand colour, below | |
| `--chart-1` to `--chart-8` | `#4f46e5 #0891b2 #16a34a #d97706 #dc2626 #9333ea #0d9488 #64748b` | `#818cf8 #22d3ee #4ade80 #fbbf24 #f87171 #c084fc #2dd4bf #94a3b8` |

Space `--space-1` to `--space-8`: 4, 8, 12, 16, 24, 32, 48, 64 px. Type `--text-xs` to `--text-3xl`: 12/16, 13/18, 14/20, 16/24, 20/28, 24/32, 32/40 (size/line height). Radius 4, 6, 10, 9999. Shadows: `0 1px 2px rgb(0 0 0 / .06)`, `0 4px 12px rgb(0 0 0 / .10)`, `0 12px 32px rgb(0 0 0 / .16)`. Motion 120 ms and 200 ms, `ease-out`; both 0 under `prefers-reduced-motion`. Density: `[data-density="compact"]` sets the control height to 32 px and the table row to 36 px; `comfortable` to 40 and 48.

**The brand colour** (`theme.ts`, `applyBrand(hex: string)`), run when `GET /odin/v1/brand` answers, on a value that matches `^#[0-9a-fA-F]{6}$` (anything else: the default `#4f46e5`):

1. `--color-primary` = the colour.
2. `--color-primary-text` = `#ffffff` if its contrast with the colour is at least 4.5, else `#14171f`. (One of the two always passes.)
3. `--color-primary-hover` and `--color-primary-pressed` = the colour with its lightness in OKLCH lowered by 0.06 and 0.12 (raised, when the colour's lightness is under 0.35).
4. `--color-primary-subtle` = the colour mixed at 12 percent into `--color-background`.
5. `--color-primary-on-surface` (for links and outlines) = the colour, its OKLCH lightness moved in steps of 0.02 away from the background's until the contrast with `--color-background` is at least 4.5. Computed for each theme.

Contrast is the WCAG 2 formula. The functions are plain TypeScript in `theme.ts`; no colour library is added.

## 3. How a component is written

- One folder per component with the component, its stories and its test. Props are a typed interface exported beside it. No default export.
- Behaviour comes from Radix; styles are Tailwind classes that use only token names. The class list is composed with one small helper `cn()`.
- Every interactive element is reachable by the keyboard, has a visible focus ring (`2px` of `--color-primary-on-surface`), and a name for a screen reader. Text comes in through props; a component holds no word of its own except through the `labels` prop with English defaults.
- Layout uses logical properties only.
- A story per state: default, hover and focus where they differ, loading, empty, error, disabled, with a long German label, in both themes. The test of a component renders each story, runs axe, and drives it by the keyboard.

Props of the components that are ours alone:

```ts
// DataTable
interface DataTableProps<T> {
  columns: ColumnDef<T>[];              // TanStack column definitions; each has id, header, cell, and may have sortKey, align, width, hideable
  rows: T[]; rowId: (row: T) => string;
  loading?: boolean; error?: ApiError;
  onRowOpen?: (row: T) => void;
  hasMore?: boolean; onLoadMore?: () => void;   // paging by cursor: "load more" at the end and on reaching it
  sort?: { key: string; dir: 'asc' | 'desc' }; onSortChange?: (s) => void;
  selection?: { selected: Set<string>; onChange: (s: Set<string>) => void };
  empty: { title: string; text?: string; action?: ReactNode };
  storageKey?: string;                  // remembers chosen columns in localStorage
}
// FilterBar: the filter lives in the address
interface FilterDef { key: string; label: string; kind: 'text' | 'select' | 'multi' | 'date_range' | 'number_range' | 'user' | 'group' | 'tags'; options?: { value: string; label: string }[] }
function useUrlFilters<F>(defs: FilterDef[]): [F, (next: Partial<F>) => void]   // reads and writes the query string; back and forward work

// PolicyEditor
interface PolicyCandidate { id: string; label: string; sublabel?: string; priority: number; weight: number; estCredits?: number; avgMs?: number; failShare?: number; state?: 'closed' | 'open' }
interface PolicyEditorProps { policy: Policy; candidates: PolicyCandidate[]; retries?: number; onChange: (v: { policy: Policy; candidates: { id: string; priority: number; weight: number }[]; retries?: number }) => void; readOnly?: boolean }
// weights: moving one slider scales the others in proportion so that the sum stays 100; a candidate may be 0

// RuleBuilder: value is exactly the JSON of 30-huginn.md section 8
interface RuleBuilderProps { value: { when: Condition[]; then: Then }; onChange: (v) => void; names: { id: string; name: string }[]; groups: {...}[]; attributeNames: string[] }

// Trace components
interface SpanNode { span: string; parent: string; kind: string; name: string; at: number; ms: number; status: 'ok' | 'error'; credits: number; children: SpanNode[] }
interface TraceTreeProps { root: SpanNode[]; selected?: string; onSelect: (span: string) => void }      // virtual; branches closed below depth 2 at first; arrow keys move and open
interface TraceTimelineProps { spans: SpanNode[]; selected?: string; onSelect: (span: string) => void } // one axis from the first start to the last end
interface ConversationProps { door: string; input: string; output: string; mediaUrl: (ref: string) => string }  // parses the door's body into turns; falls back to JsonView
interface MediaViewProps { reference: string; url: string }    // an image, an audio or a video element by the reference's type; a PDF as a link

interface SecretOnceProps { secret: string; label: string; onDone: () => void }   // the dialog cannot be closed until "I have copied it" is ticked
interface SettingFieldProps { setting: Setting; onSave: (value: unknown, ifVersion: number) => Promise<void> }  // picks the input by type and limits (section 6.6)
```

`Conversation` understands the bodies of the doors `openai_chat`, `openai_responses` and `anthropic_messages`: system text, turns by role, text and picture parts, tool calls and tool results; a stream's joined events are folded into one answer. Anything it cannot read is shown as JSON, never dropped.

## 4. The console's plumbing

### 4.1 Sign-in (`auth/`)

`oidc-client-ts` `UserManager` with: `authority = origin + '/heimdall'`, `client_id = 'cli_yggdrasil'`, `redirect_uri = origin + '/console/callback'`, `post_logout_redirect_uri = origin + '/console/'`, `response_type = 'code'`, `scope = 'openid profile email offline_access'`, `automaticSilentRenew = false`, the user store in `sessionStorage` holding only the refresh token (a custom store that drops the access token before writing).

`AuthProvider` states: `loading`, `signed_out` (redirects to sign-in, remembering the path), `not_member` (the token has no `role`), `member`. `useMember()` gives `{ id, name, email, role, can(permission): boolean }`.

**Renewal** (`api/client.ts`): one promise at a time. A request that finds the access token within 30 seconds of its end, or gets a `401`, awaits the shared renewal, then runs once more. A second `401` signs out. So many requests at once make one renewal.

### 4.2 The client of the API

```ts
async function api<T>(method: string, path: string, opts?: { query?: Record<string, unknown>; body?: unknown; signal?: AbortSignal; idempotencyKey?: string }): Promise<T>
class ApiError extends Error { status: number; code: string; message: string; details?: unknown; requestId: string }
```

- Adds `Authorization`, `Accept: application/json`, and on `POST`, `PUT`, `PATCH`, `DELETE` an `Idempotency-Key` (a UUID, the same for the retries of one user action).
- A failure is read in the shape of `00-foundations.md` section 7 into `ApiError`; a body that is not that shape gives the code `internal`.
- `hooks/<product>.ts` wraps each route in a React Query hook. Query keys are `[product, resource, params]`. A write invalidates its resource's lists. Lists use `useInfiniteQuery` with `cursor`.
- The words of an error come from `en.json` under `errors.<code>`; an unknown code shows the server's message. `ErrorState` and the toast of a failed write always show the code and the request id.
- Types come from `generated/`; a hand-written type for a body of the API is not allowed (a lint rule forbids `as` on an API answer).

### 4.3 Permissions (`permissions.ts`)

One object: for each permission of every product, the roles that hold it, copied from the tables of the specifications. `scripts/check-permissions.mjs` parses those tables from the workspace's `docs/spec/*.md` (given by the environment variable `ODIN_SPEC_DIR`; skipped, saying so, when unset) and fails on any difference.

### 4.4 Routing and the shell

`router.tsx` is one table: path, the page's lazy import, the permission that shows it, its group and label for the navigation, and whether it is in the command menu. `nav.ts` and the command menu are built from that table, filtered by `can()`. A path opened without the permission renders the "no permission" page that names the least role holding it.

Banners (`shell/Banners.tsx`) poll every 30 seconds: `GET /odin/v1/install` (an upgrade), `GET /odin/v1/alerts?state=open&limit=20` (a critical alert; `huginn.meter.rebuilding`; `saga.evals.budget`). A product is "down" for the shell when its last request failed by the network or with `502`, `503` or `504`; the banner clears on its next success.

The command menu searches the pages by label, and an id pasted into it opens the right page by its prefix (`usr_`, `key_`, `nam_`, `cal_`, `prv_`, `mdl_`, `grp_`, `cli_`, `whk_`); any other text of 8 characters or more is tried as a trace id.

### 4.5 Words

Every word is in `locales/en.json`, keyed `page.<page>.<thing>`, `nav.<item>`, `errors.<code>`, `alerts.<key>`, `common.<word>`. A lint rule refuses a string literal as the child of an element in `apps/console/src/pages`.

## 5. A page

Every page is one component that: reads its filters from the address; calls hooks; renders `PageHeader` (title, one line of what this is, the primary action if the member may use it), then the content; and handles the four states of `60-yggdrasil.md` section 8 through a shared `<PageState query={...}>` wrapper. A write is a dialog or a drawer with a form (`react-hook-form` and a `zod` schema built to match the route's request type); on success it closes, shows a toast and the list updates; on failure the error is shown in the form, by field when `details.field` names one.

The test of a page (`<Page>.test.tsx`), against msw: loading; empty; an error with its code shown; the list with fixture rows; each write, asserting the request that was sent; and once per role, that controls the role may not use are absent.

## 6. The pages and their routes

For each page: the routes it calls. Columns and fields are the fields of the answer named in the product's build file, in the order written here.

### 6.1 Home

| Page | Calls | Shows |
|---|---|---|
| Overview | `GET /saga/v1/overview`, `GET /odin/v1/alerts?state=open`, `GET /odin/v1/events?limit=10`, `GET /huginn/v1/ceilings/state` | four `Stat` with `Sparkline` (calls, cost, error rate, p95), a range picker (1 h, 24 h, 7 d, 30 d); a `LineChart` of calls and cost; open alerts; the newest events; the ceilings above 70 percent as bars |
| First call | `GET /huginn/v1/admin/names`, `POST /heimdall/v1/keys` | three steps with code in curl, Python and TypeScript; the key made here is shown with `SecretOnce` and placed into the code on the page (in memory only) |
| Alerts | `GET /odin/v1/alerts`, `POST .../acknowledge` | a table: severity, the words of `alerts.<key>`, first and last time, count, state |

### 6.2 Access

| Page | Calls | Table columns; actions |
|---|---|---|
| Users | `GET /heimdall/v1/users`, `POST`, `PATCH`, `DELETE`; one user also `GET .../sessions`, `.../keys`, `GET /heimdall/v1/groups` | name, address, status, role, groups, last sign-in, made. Filters: `q`, status, group, role. One user: tabs Profile (attributes as `KeyValueInput`), Sessions, Keys, and links to Usage (`/usage?user=`), Traces (`/traces?user=`), Space (`/spaces/{id}`). Suspend and delete are `ConfirmDialog` with the address typed |
| Groups | `GET`, `POST`, `PATCH`, `DELETE /heimdall/v1/groups`; `GET /heimdall/v1/users?group=`; `GET /huginn/v1/ceilings`, `GET /huginn/v1/admin/names`, `GET /muninn/v1/admin/shared` for "used by" | name, members |
| Members | `GET /heimdall/v1/members`, `PUT`, `DELETE`; `GET`, `POST`, `DELETE /heimdall/v1/invites`; `POST .../transfer-owner` | name, address, role, added by. Tab Invitations. The role select offers only roles the member may give |
| Keys | `GET`, `POST`, `DELETE /heimdall/v1/keys` | name, hint, scopes (count, list on hover), last used, expires, made by. Making: scopes as a checklist grouped by product, each with a line from `en.json` (`scopes.<name>`); then `SecretOnce` |
| Clients | `GET`, `POST`, `PATCH`, `DELETE /heimdall/v1/clients`, `POST .../secret` | name, kind, redirect addresses, first-party. A tool client is shown read only, marked "set by the deployment" |
| Sign-in | `GET /odin/v1/settings?product=heimdall`, `PUT`; `GET`, `POST`, `PATCH`, `DELETE /heimdall/v1/providers`, `POST .../test` | the ways as switches (the last one cannot be switched off: the control is disabled with a line that says why); registration policy; providers as cards with "test"; token attributes as `TagInput` |

### 6.3 Models

| Page | Calls | Notes |
|---|---|---|
| Providers | `GET /huginn/v1/admin/drivers`, `GET`, `POST`, `PATCH`, `DELETE .../providers`, `POST .../providers/{id}/test`, `POST .../providers/{id}/models`, `GET .../health` | "Add" is a wizard: choose a driver, fill the fields the driver describes (`SecretInput` for the secret), test, then tick known models to add. One provider: its fields, its routes with health, limits and budget |
| Models | `GET`, `POST`, `PATCH`, `DELETE .../models`, `.../routes`, `.../prices` | one model: `PolicyEditor` over its routes; prices as a table per route with "new price from a date" |
| Names | `.../names`; `POST .../rules/try` is not used here; "what would happen" calls `GET .../health` and orders the candidates in the browser with the same rules as `31-huginn-build.md` section 6.1, marked "estimate" | one name: the chain in `PolicyEditor`, visibility (all, or groups), the cache (switch, life, scope), the guards that apply |
| Rules | `GET`, `POST`, `PATCH`, `DELETE .../rules`, `POST .../rules/order`, `POST .../rules/try` | a sortable list (drag, and move up and down by the keyboard); `RuleBuilder` in a drawer; "try" as a form whose answer marks the rule that matched and, for the others, the condition that failed |
| Guards | `.../guards`, `POST .../guards/order`, `POST .../guards/{id}/try` | the form changes with `kind` and `stage`; "try" shows the finds and the masked text |
| Ceilings | `GET`, `POST`, `PATCH`, `DELETE /huginn/v1/ceilings`, `/limits`, `GET /huginn/v1/ceilings/state` | two tabs. A ceiling: subject (installation, a group, a user, a key, the two defaults), window, `MoneyInput`, warn percent; a bar of settled and held |
| Usage | `GET /huginn/v1/usage`, `GET /huginn/v1/usage/calls` | `FilterBar`; "group by" up to three; a `StackedBar` over time and a table of sums; a tab Calls whose rows link to the trace; export of the shown sums as CSV made in the browser; a line when `behind_seconds` is above 60 |
| Health | `GET /huginn/v1/admin/health` | refreshed every 5 seconds: route, model, provider, state, failures, times |

### 6.4 Traces and Quality

| Page | Calls |
|---|---|
| Live | `GET /saga/v1/live` read with `fetch` and a stream reader (the token is a header, so `EventSource` is not used); the newest 500 spans in a virtual list; pause; the filter bar |
| Traces | `GET /saga/v1/traces`, `GET`, `POST`, `DELETE /saga/v1/views`; a search box that calls `GET /saga/v1/search` (hidden without `saga.content.read`) |
| One trace | `GET /saga/v1/traces/{id}`; media through a ticket: `POST /saga/v1/media/{sha256}/ticket` answers an address good for 5 minutes, which is given to the image, audio or video element as it is, so that the browser's own player seeks by ranges (`41-saga-build.md` section 5); `POST /saga/v1/scores`; `POST`, `DELETE .../share`; "add to a dataset" `POST /saga/v1/datasets/{id}/items/from-traces` with a filter of that span |
| Sessions | `GET /saga/v1/sessions`, `.../{id}`: the traces of a session as one conversation |
| Scores and review | `GET`, `POST`, `PATCH`, `DELETE /saga/v1/score-configs`, `/review-queues`; `POST .../next`, `.../done`, `.../skip`. Review: keys `1` to `9` choose a category, `Enter` is done and next, `s` skips |
| Datasets | `/saga/v1/datasets`, items, `from-traces`, `export` |
| Experiments | `/saga/v1/experiments`, `stop`, `continue`, `compare`; progress polled every 3 seconds while running |
| Judges | `/saga/v1/judges`, `try` |
| Prompts | `/saga/v1/admin/prompts`: versions in a list, the body in `CodeEditor` with the variables found shown beside it, labels as badges that can be moved, compare two versions with `Diff` |
| Playground | `GET /huginn/v1/models`; `POST /huginn/v1/chat/completions` with the member's token, a stream, and for a chosen model or provider the headers `odin-model`, `odin-provider`; `GET /saga/v1/prompts/{name}`; the link to the trace from the header `odin-call-id` |
| Capture | `GET`, `PUT /odin/v1/settings` for `saga.*`; `/saga/v1/masks`, `masks/try`; `/saga/v1/alert-rules` |

A member without `saga.content.read`: the page of a trace renders no Conversation or Raw tab and never calls a media route (asserted by a test that fails on any such request).

### 6.5 Data

| Page | Calls |
|---|---|
| Spaces | `GET /muninn/v1/admin/spaces` |
| One user's space | first `GET /muninn/v1/spaces/{user}` (numbers) and `GET /odin/v1/settings/muninn.members.access`. The banner "this opening is recorded and the user will see it" and a button "open" come before any content route. In `consent`: the form `POST .../access/requests`, and the state of the member's request. After "open": `GET .../files`, `GET .../files/{file}` read only |
| Shared spaces | `/muninn/v1/admin/shared`; the file routes with the space's id; notes in `CodeEditor` (Markdown) with a preview; a table file with `GET .../sql/schema` and a grid from `POST .../sql/query`, a query box, changes through `POST .../sql/exec`; a collection with a test query |
| Templates | `/muninn/v1/admin/templates` and the routes of `80-migrations.md` section 7 |
| Safe | task D.10 (`71-draupnir-build.md`) |
| Settings | `GET`, `PUT /odin/v1/settings` for `muninn.*` |

### 6.6 Platform

| Page | Calls |
|---|---|
| Settings | `GET /odin/v1/settings?product=`, `PUT`, `DELETE`. One `SettingField` per setting: `bool` a `Switch`; `number` a `NumberInput` with the limits; `text` with `allowed` a `Select`, else an `Input` checked by `format`; `list` a `TagInput`; `map` a `KeyValueInput`; `secret` a `SecretInput` that shows "set" or "not set". The label and help of a setting are `settings.<name>.label` and `.help` in `en.json`; a name without words shows the name itself. A locked setting is disabled with "set by the deployment"; a changed one shows "default: ..." and "reset" |
| Resources | `GET /odin/v1/resources`, `POST .../test`, `PUT` |
| Events | `GET /odin/v1/events`; a row opens a drawer with `JsonView` |
| Webhooks | `/odin/v1/webhooks`, `.../deliveries`, `.../test`, `.../secret` (`SecretOnce`) |
| Mail | the resource `mail`; a preview of each template rendered in the browser from `mail/` with sample data; "send a test" is the resource's test |
| Brand | the three settings `odin.brand.*`, with a preview pane that applies `applyBrand` to a sample of console and portal components |
| Portal | the settings `odin.portal.*` |

### 6.7 The installer

Shown when `GET /odin/v1/install` answers `fresh` or `setup`. In `fresh`: one page with the setup code, the address, the name and a password, which calls `POST /heimdall/v1/install/first-owner`, then starts sign-in. In `setup`, signed in as the owner: `Steps` from the answer's `steps`, one page each, in the order of `20-odin.md` section 6.2, calling the routes of `21-odin-build.md` sections 5 and 6. "Finish" calls `POST /odin/v1/install/finish`; a refusal lists the missing steps as links.

## 7. Mail templates

Each mail is `<name>.html` and `<name>.txt` with `{{variable}}` only. The HTML is one table-based layout, at most 600 px wide, with inline styles (mail programs ignore style sheets), the logo when `brand_logo_url` is set, a button in `brand_color` for `link`, and the same content as the text file. `mail/sample.json` holds sample data per mail for the tests and the console's preview.

## 8. The container (`serve/main.go`)

A Go program on the standard library with two listeners:

| Listener | Serves |
|---|---|
| `:8080` (public, behind the entry) | the built files under `/console/`. A path with a file answers it; a file under `assets/` gets `Cache-Control: public, max-age=31536000, immutable`; any other path under `/console/` answers `index.html` with `Cache-Control: no-store`. The headers of `60-yggdrasil.md` section 4.1 on every answer. The content policy's image source adds the origin of `odin.brand.logo_url`, read from `GET /odin/v1/brand` every 60 seconds |
| `:8081` (inside the cluster only) | `/healthz`, `/readyz`, and `/_mail/<mail>?lang=`, answering `{"subject","html","text"}` with an `ETag`. The subject is the first line of the text file, after `Subject: ` |

The same program, with its folder of files and its base path given by flags, is the container of Draupnir.

## 9. Tasks

Each card follows `01-engineering.md` section 9, with `npm run check` and `npm test` in place of the Go targets. A page task's files are the page components of the sections under "Read", their tests, their hooks, their words in `en.json` and their fixtures.

### Y.1 The workspace, the build, the checks
- **Files:** section 1, without components and pages.
- **Tests:** `check-tokens` fails on a fixture with `#fff` and one with `12px`; `check-licences` fails on a fixture dependency under GPL; `gen:api` produces types from a sample description.

### Y.2 Tokens, themes, the brand colour, fonts
- **Read:** section 2.
- **Tests:** `contrast()` against known pairs; for 200 seeded random colours and both themes, `primary-text` on `primary` and `primary-on-surface` on `background` are at least 4.5; an invalid colour falls back; both themes render a sample; no font is requested from another origin.

### Y.3 Components: actions, forms, layout, feedback
- **Read:** `60-yggdrasil.md` section 5.2; this file section 3.
- **Tests:** per component, every story rendered with axe, and the keyboard: `Button` (Enter, Space, loading blocks a second press), `Menu`, `Dialog` (focus held inside, Escape, focus returns), `ConfirmDialog` (the action stays disabled until the name is typed), `Select`, `Combobox`, `MultiSelect`, `DatePicker`, `SecretInput` (never renders a saved value), `SecretOnce`, `MoneyInput` (dollars in, credits out, exactly), `TagInput`, `KeyValueInput`, `Tabs`, `Toast`, `ErrorState` (shows the code and the request id), `Steps`.

### Y.4 Components: DataTable, FilterBar, SavedViews, charts
- **Tests:** `DataTable` renders 10,000 rows with fewer than 100 row elements in the page; sort, chosen columns remembered, load more, each state; `useUrlFilters` round trip for each kind, with back and forward; `SavedViews`; each chart renders with fixture series and names its series to a screen reader through a table alternative.

### Y.5 The API client, the generated types, sign-in
- **Read:** section 4.1, 4.2.
- **Tests:** `TenCallsOneRenewal`; `401ThenRetryOnce`; `Second401SignsOut`; `ErrorShape`; `IdempotencyKeyOnWrites_SameOnRetry`; `NoRole_ShowsNotMember`; `RefreshTokenOnlyInSessionStorage_AccessTokenNever`; `SignOut_RevokesAndClears`.

### Y.6 The shell, the command menu, the states
- **Read:** section 4.3, 4.4; `60-yggdrasil.md` sections 6, 8.
- **Tests:** per role, the navigation equals the expected list; a page by address without the permission names the role; the command menu opens a page and an id; each banner; `check-permissions` against the specifications.

### Y.7 The installer
- **Needs:** Y.3, Y.5; O.5, H.9 for the end-to-end run.
- **Tests:** each step against msw; a locked step cannot be changed; finish lists missing steps; `e2e/install.spec.ts` against the stack.

### Y.8 Access pages
- **Read:** section 6.2. **Tests:** as section 5, for each page and role; the last sign-in way cannot be switched off; a tool client is read only; a key's secret is shown once and is in no later request or state.

### Y.9 Models pages, PolicyEditor, RuleBuilder
- **Read:** section 6.3 (Providers to Guards). **Tests:** `PolicyEditor`: weights always sum to 100 under 1,000 random slider moves; drag and keyboard reorder; each policy shows its fields. `RuleBuilder`: every field and operator; the value equals the JSON of `30-huginn.md` section 8 for a table of cases; an operator the field does not allow cannot be chosen. The pages as section 5.

### Y.10 Usage, ceilings, health
- **Tests:** sums equal the fixture rows; the CSV equals the table; the bar of a ceiling; health refreshes.

### Y.11 The page of a trace
- **Read:** section 3 (the trace components), 6.4; `60-yggdrasil.md` section 7.4.
- **Tests:** a fixture of 5,000 spans opens with fewer than 200 row elements and moves by the keyboard; the time line's bars match the fixture's times; `Conversation` for each door, with a tool call, a picture and a stream; unknown content falls back to JSON; without `saga.content.read`, no content field is read and no media route is called; add a score; share shows the link once.

### Y.12 Live, traces, sessions, scores, review
- **Tests:** the live list from a fake stream, pause, the cap of 500; filters in the address; a saved view restores; review by the keyboard.

### Y.13 Datasets, experiments, judges, prompts, capture
- **Tests:** as section 5 per page; the prompt editor finds variables; a label moves; experiment progress polls and stops.

### Y.14 The playground
- **Tests:** three columns stream at once from fake streams; each shows cost, time and the trace link; the wish headers are sent only when a model or provider is chosen; a member without `huginn.route.override` does not see the page.

### Y.15 Data pages and the file browser
- **Read:** section 6.5. **Tests:** on a user's space no content route is called before "open" (the test fails on any); each access mode; the shared space editor: a note saves with `odin-base`, a conflict shows both versions; the table grid; a template's versions.

### Y.16 Platform pages; generated settings
- **Read:** section 6.6. **Tests:** a setting of every type gets its field and saves the right JSON with `if_version`; a locked one is disabled; reset; a stale version shows the conflict and reloads; resources test and save; webhooks; the brand preview.

### Y.17 Mail templates
- **Tests:** each template renders with `sample.json` in HTML and text; each contains its required variables (`20-odin.md` section 10.2); no script and no outside address in any.

### Y.18 The container
- **Read:** section 8. **Tests (Go):** the headers on every kind of answer; an unknown path answers `index.html` uncached; a hashed file is cached; `/_mail/` is not on the public listener; `ETag` and `If-None-Match`; the Playwright test that fails on a request to any other origin.

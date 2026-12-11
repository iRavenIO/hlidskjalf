# Odin specification, 60: Yggdrasil

Yggdrasil is the console: the web application in which the members of an installation set up and watch every product. This file also defines the **design system** that Yggdrasil and Draupnir share.

It rests on `00-foundations.md` and on the specifications of the five products, whose routes it calls. Decided with the owner on 2026-12-11; section 14 lists what the designer chose alone and the owner may change.

## 1. Goal and limits

Yggdrasil does:

- give members one place for every product, with one look;
- call the same public routes any program calls. It has no routes of its own and no server logic;
- show a member only what their role allows. The server enforces the same rule again;
- carry the installation's name, logo and colour.

Yggdrasil does not:

- hold a secret. It is a public client;
- keep data. Everything it shows comes from a product at that moment;
- draw free dashboards (Grafana does, `40-saga.md` section 13);
- serve users of the customer's applications. That is Draupnir.

The interface is in English. The design system keeps every word out of its components, because Draupnir is translated (`70-draupnir.md`). It supports languages written left to right; right-to-left languages are not supported in version 1.

## 2. The repository

`yggdrasil` holds three things:

| Folder | Is | Used by |
|---|---|---|
| `packages/ui` | the design system: tokens, components, the page that shows them | the console and Draupnir |
| `apps/console` | the console | |
| `mail/` | the mail templates `yggdrasil/*` (`20-odin.md` section 10) | Odin's mail service |

One npm workspace. `packages/ui` is published as an npm package so that Draupnir, and a customer who rewrites Draupnir, can use it.

## 3. The stack

Every library is open source under a licence that fits Apache 2.0. Versions and licences were read from the npm registry on 2026-12-11.

| Need | Library | Version | Licence |
|---|---|---|---|
| Language | TypeScript, `strict` | 7 | Apache-2.0 |
| Build | Vite, a static build to hashed files | 8 | MIT |
| View | React | 19 | MIT |
| Routing | react-router, library mode, nothing runs on a server | 8 | MIT |
| Server state | @tanstack/react-query | 5 | MIT |
| Behaviour of components (menus, dialogs, tabs, popovers, focus, keyboard) | Radix (`radix-ui`) | 1 | MIT |
| Ready components | shadcn/ui: its components are copied into `packages/ui` and restyled with our tokens, so they are our code and follow no one's releases | | MIT |
| Styles | Tailwind CSS, with the tokens as CSS variables; logical properties only (`ms-`, `me-`, `ps-`, `pe-`, `start`, `end`) | 4 | MIT |
| Tables | @tanstack/react-table with @tanstack/react-virtual for long lists | 9, 3 | MIT |
| Forms and checks | react-hook-form with zod | 7, 4 | MIT |
| Charts | Recharts | 3 | MIT |
| Editors (prompts, JSON, SQL, Markdown, mail templates) | CodeMirror 6 | 6 | MIT |
| Command menu | cmdk | 1 | MIT |
| Notices | sonner | 2 | MIT |
| Icons | lucide-react | 1 | ISC |
| Sign-in | oidc-client-ts | 3 | Apache-2.0 |
| Words and translation | i18next with react-i18next | 27, 18 | MIT |
| Dates | date-fns, and the browser's `Intl` for numbers and money | 4 | MIT |
| Fonts | Inter (text; Latin, Greek and Cyrillic), JetBrains Mono (code), as files in the package | | OFL-1.1 |
| Types of the API | openapi-typescript, from each product's description (section 4.3) | 7 | MIT |
| Tests | Vitest, Testing Library, msw for fake answers, Playwright, axe | | MIT, Apache-2.0 |
| The page of components | Storybook | 11 | MIT |

Adding a library needs a line in `docs/decisions/` of the repository with its licence. A library under a copyleft licence is not added.

Made by ourselves, because nothing ready fits: the tree and time line of a trace, the view of a conversation, the editor of policies and weights, the editor of rules.

## 4. How it runs

### 4.1 Serving

A small container serves the built files at `/console/` and nothing else. Every path under `/console/` that is not a file answers `index.html`. Files with a hash in their name are cached for a year; `index.html` is never cached.

Headers on every answer: a content security policy that allows scripts, styles, fonts and images only from the installation's own origin (plus the logo's address of `odin.brand.logo_url`), no inline script, `frame-ancestors 'none'`, frames only from its own origin (the preview of the safe, `71-draupnir-build.md` section 6); `X-Content-Type-Options: nosniff`; `Referrer-Policy: same-origin`.

The console makes no request to any other origin. No analytics, no fonts or scripts from outside.

### 4.2 Signing in

The console is the first-party public client `yggdrasil` of Heimdall (`10-heimdall.md`).

1. With no session, the console sends the browser to `/heimdall/authorize` with the code flow and PKCE. The sign-in pages are Draupnir's.
2. It exchanges the code at `/heimdall/token`.
3. The access token lives in memory only. The refresh token lives in the tab's `sessionStorage`, so that a reload does not sign the member out; closing the tab ends it there. A refresh token is used once (Heimdall rotates it).
4. A token whose `role` is empty is a user, not a member: the console shows one page, "This account is not a member of the console", with a link to the portal.
5. Sign out revokes the session at `/heimdall/revoke` and clears the tab.
6. A `401` from any product leads to one renewal and one retry; a second `401` leads to sign-in.

What a member may see is worked out from the token's `role`, with the tables of permissions of the product specifications, kept as one file `apps/console/src/permissions.ts`. A test compares that file with the tables of the specifications.

### 4.3 The API

- The base address is the page's own origin. There is nothing to configure.
- Each product's repository holds a description of its routes, `openapi.yaml`, at its root, kept true by a test of that product. The console generates its types from them. A route that is not in a description is not called.
- One client, `apps/console/src/api/`, adds the token, the `Idempotency-Key` on writes, reads errors in the one shape of `00-foundations.md` section 7, and pages lists with `cursor` and `limit`.
- Before sign-in the console reads two public routes: `GET /odin/v1/install` (the state) and `GET /odin/v1/brand` (name, logo, colour).

### 4.4 While the installation is not installed

`GET /odin/v1/install` answers `fresh` or `setup`: the console shows only the installer (section 7.7).

## 5. The design system

### 5.1 Tokens

One source, `packages/ui/tokens.css`, as CSS variables, in two themes (light and dark; the member chooses, the default follows the system).

| Group | Tokens |
|---|---|
| Colour, by role, never by name | `background`, `surface`, `surface-raised`, `border`, `text`, `text-muted`, `primary`, `primary-text`, `success`, `warning`, `danger`, `info`, and a scale of eight colours for charts |
| Brand | `primary` is derived from `odin.brand.color`: the system computes its hover, pressed and subtle shades, and darkens or lightens it until text on it has a contrast of at least 4.5 to 1 |
| Space | a scale of 4: 4, 8, 12, 16, 24, 32, 48, 64 |
| Type | sizes 12, 13, 14, 16, 20, 24, 32; weights 400, 500, 600; a line height for each size |
| Radius | 4, 6, 10, full |
| Shadow | three levels |
| Motion | 120 ms and 200 ms; none when the system asks for reduced motion |
| Density | `comfortable` and `compact`; the console uses `compact`, the portal `comfortable` |

No component holds a colour, a size or a space of its own. A check in the build refuses a raw colour or a pixel value outside `tokens.css`.

### 5.2 Components

| Group | Components |
|---|---|
| Actions | Button (primary, secondary, quiet, danger; with a loading state), IconButton, Link, Menu, CommandMenu |
| Forms | Field (label, help, error), Input, Textarea, Select, Combobox, MultiSelect, Checkbox, Radio, Switch, Slider, DatePicker, DateRangePicker, NumberInput, MoneyInput (credits shown as dollars), SecretInput (never shows what was saved), TagInput, KeyValueInput, CodeEditor, FileDrop |
| Layout | AppShell, Sidebar, TopBar, PageHeader, Tabs, Section, Card, Split, Stack, Divider, Breadcrumbs |
| Data | DataTable (sorting, filters, chosen columns, paging by cursor, rows by the thousand), FilterBar, SavedViews, DescriptionList, Stat, Badge, StatusDot, Tag, Avatar, Timestamp (relative, with the exact time on hover), Id (shortened, with a copy button), JsonView, Diff, EmptyState, Skeleton |
| Charts | LineChart, BarChart, StackedBar, Sparkline, Donut; one tooltip and one legend |
| Feedback | Toast, Banner, Dialog, ConfirmDialog (for a dangerous action the member types the thing's name), Drawer, Tooltip, Popover, Progress, ErrorState (shows the error's code and the request id) |
| Special | SecretOnce (a secret shown one time, with a copy button and a warning), PolicyEditor, RuleBuilder, TraceTree, TraceTimeline, Conversation, MediaView, Steps (the installer) |

Every component:

- works with the keyboard alone and names itself to a screen reader; meets WCAG 2.2 AA;
- is right in both themes, and with long words (a German label must not break it);
- has loading, empty, error and disabled states where they apply;
- has a story in Storybook for each state, and a test that runs axe on it.

### 5.3 Rules of the interface

1. A page answers three questions at the top: where am I, what is this, what can I do here.
2. Lists are tables with filters; a row opens a page or a drawer. A filter is part of the address, so that a view can be shared as a link.
3. A write shows its result at once and says what happened; a failure says why, in words, with the code beside it.
4. A dangerous action (delete, revoke, a change that stops calls) asks once more and names what will be lost.
5. A secret is shown once. A saved secret is never shown again, only replaced.
6. Money is shown in dollars with the credits on hover. Times are in the member's time zone with UTC on hover.
7. Every id can be copied. Every thing links to its related things: a call to its trace, a trace to its user, a user to their usage.
8. The command menu (Ctrl or Cmd with K) reaches every page, and finds a user, a key, a name or a trace by id.
9. Nothing is shown that the member may not use.
10. Words: short, plain, the same word for the same thing on every page. The words are in one file per language.

## 6. The shell

- **Sidebar**, grouped by product: Home; Access (Heimdall); Models (Huginn); Traces and Quality (Saga); Data (Muninn); Platform (Odin). A product that is down shows a banner on its pages (section 8).
- **Top bar**: the installation's logo and name, the command menu, the bell of open alerts, the theme, the member's menu (my account in the portal, sign out).
- **Banners** under the top bar for states of the whole installation: an upgrade in progress with its finishing work (`80-migrations.md` section 3), an open critical alert, counters being rebuilt (`huginn.meter.rebuilding`), an unset evaluation key.

## 7. The pages

Paths are under `/console`. "Reads" names the permission that shows the page.

### 7.1 Home

| Page | Path | Shows |
|---|---|---|
| Overview | `/` | calls, cost, error rate and latency over a chosen time (`GET /saga/v1/overview`); open alerts; the newest events; ceilings near their limit |
| First call | `/start` | steps with code to copy, in curl, Python and TypeScript: make a key, call a name, see the trace |
| Alerts | `/alerts` | `odin.alerts.read`; open and past alerts, acknowledge |

### 7.2 Access (Heimdall)

| Page | Path | Reads | Does |
|---|---|---|---|
| Users | `/users`, `/users/{id}` | `heimdall.users.read` | search and filter; one user: profile, attributes, groups, sessions, keys, and tabs that link to that user's usage, traces and space; suspend, delete |
| Groups | `/groups`, `/groups/{id}` | `heimdall.users.read` | members of a group; where the group is used (ceilings, names, shared spaces) |
| Members | `/members` | `heimdall.members.read` | invite, change a role, remove |
| Keys | `/keys`, `/keys/{id}` | `heimdall.keys.read` | make (scopes as a checklist grouped by product, with what each allows), revoke; last use |
| Clients | `/clients`, `/clients/{id}` | `heimdall.config.read` | applications that sign users in: redirect addresses, kind, secret |
| Sign-in | `/signin` | `heimdall.config.read` | which ways are on; outside providers with a "test" button; registration rules; attributes and which go into the token |

### 7.3 Models (Huginn)

| Page | Path | Reads | Does |
|---|---|---|---|
| Providers | `/providers`, `/providers/{id}` | `huginn.catalog.read` | add from a list of drivers; the secret; limits and budget; a "test" button; the routes it serves; its health |
| Models | `/models`, `/models/{id}` | `huginn.catalog.read` | a model, its routes, its prices, its policy over providers (PolicyEditor) |
| Names | `/names`, `/names/{id}` | `huginn.catalog.read` | a name, its chain of models, its policy, who sees it, its cache, its guards; "what would happen": the candidates in order for a described call |
| Rules | `/rules` | `huginn.catalog.read` | the ordered list, drag to reorder; RuleBuilder; "try" with a described call |
| Guards | `/guards`, `/guards/{id}` | `huginn.catalog.read` | pattern and model guards; "try" on a text |
| Ceilings | `/ceilings` | `huginn.ceilings.read` | ceilings and rate limits by subject, with how full each is |
| Usage | `/usage` | `huginn.usage.read` | sums by day, user, group, key, name, model, provider, tag; the calls themselves; export |
| Health | `/health` | `huginn.catalog.read` | every route: state of its breaker, failures, speed |

**PolicyEditor.** One component for both levels. It lists the candidates (models of a name, or providers of a model), lets the member choose one of the five policies, and shows the fields that policy uses: order by drag for `priority`; weights for `split`, as sliders that always sum to 100; the present cost, speed and failure share of each candidate for `cheapest`, `fastest` and `stable`, so that the member sees what the policy would choose now. Retries are a number beside it.

**RuleBuilder.** A rule is a sentence of rows: a field from a list, an operator the field allows, a value with the right input; then what to do. No free text of conditions.

### 7.4 Traces and Quality (Saga)

| Page | Path | Reads |
|---|---|---|
| Live | `/live` | `saga.traces.read` |
| Traces | `/traces`, `/traces/{id}` | `saga.traces.read`; content needs `saga.content.read` |
| Sessions | `/sessions`, `/sessions/{id}` | `saga.traces.read` |
| Scores and review | `/scores`, `/review`, `/review/{queue}` | `saga.traces.read` |
| Datasets | `/datasets`, `/datasets/{id}` | `saga.traces.read` |
| Experiments | `/experiments`, `/experiments/{id}`, compare | `saga.traces.read` |
| Judges | `/judges` | `saga.traces.read` |
| Prompts | `/prompts`, `/prompts/{name}` | `saga.traces.read` |
| Playground | `/playground` | `saga.traces.read` and `huginn.route.override` |
| Dashboards | a link to Grafana, shown when `saga.grafana.enabled` | |
| Capture | `/capture` | `saga.config.read`: the level, masks, retention, alert rules, the evaluation key |

**The page of one trace** (`40-saga.md` section 8.2) is the page that matters most:

- Left, **TraceTree**: the spans as a tree with kind, name, duration and cost; a failed span is marked; the keyboard moves through it.
- Beside it, **TraceTimeline**: the same spans as bars on one time axis, so that waiting and parallel work are seen.
- Right, the chosen span, in tabs: **Conversation** (roles, tool calls and results, pictures shown, sound and film played in place; a switch to raw JSON); **Route** (the name asked, the rule, the policy, each try with its result, the guards, the cache); **Numbers** (tokens by kind, cost, times); **Scores** (with a form to add one); **Raw**.
- On top: the trace's sums, its user and session as links, and the actions "open in the playground", "add to a dataset", "share", "copy id".
- A member without `saga.content.read` sees the same page without the Conversation and Raw tabs, and a line that says why.
- A trace of thousands of spans stays usable: the tree is virtual and its branches are closed at first.

**Playground.** Messages on the left, settings on the right: a name, or a model and a provider; the settings of the call; a prompt version to load. Up to three columns side by side for comparison. Each answer shows its cost, time and a link to its trace. It calls Huginn's doors with the member's own token.

**Review.** One item at a time: the conversation, the scores to give, "next" by the keyboard.

### 7.5 Data (Muninn)

| Page | Path | Reads | Does |
|---|---|---|---|
| Spaces | `/spaces` | `muninn.spaces.read` | users' spaces by size and last change; numbers only |
| One user's space | `/spaces/{user}` | `muninn.content.read`, under the installation's access mode | a file browser, read only; a banner says that this opening is recorded and the user will see it; in the mode `consent` a form to ask, and the state of the request |
| Shared spaces | `/shared`, `/shared/{id}` | `muninn.shared.read` | a file browser with editing: notes in the editor with a preview, tables as a grid with a query box, collections with a test query; who reads and writes |
| Templates | `/templates`, `/templates/{id}` | `muninn.spaces.read` | what a new space starts with; the versions of a template and their steps; how many spaces reached the active version; the progress of a waiting version; spaces whose migration failed; "bring everyone up to date" (`80-migrations.md` section 7) |
| Safe | `/safe-design` | `muninn.spaces.read` | the sections users see in the portal, with a preview (`70-draupnir.md` section 6.4) |
| Settings | `/data-settings` | `odin.settings.read` | the access mode, the embedding name and key, limits |

### 7.6 Platform (Odin)

| Page | Path | Reads | Does |
|---|---|---|---|
| Settings | `/settings`, `/settings/{product}` | `odin.settings.read` | every setting a product declared, as a form made from its type and limits; a locked setting says "set by the deployment"; a changed one shows its default |
| Resources | `/resources` | `odin.settings.read` | the stores, the key service, mail: state, test, change |
| Events | `/events` | `odin.events.read` | the record of who did what; filters; one event as JSON |
| Webhooks | `/webhooks`, `/webhooks/{id}` | `odin.webhooks.read` | addresses, the events each gets, deliveries with their answers, test, a new secret |
| Mail | `/mail` | `odin.settings.read` | the templates with a preview on sample data, a test message |
| Brand | `/brand` | `odin.settings.read` | name, logo, colour, with a live preview of the console and the portal |
| Portal | `/portal` | `odin.settings.read` | the portal's languages, parts, texts and links (`70-draupnir.md` section 4), with a preview |

The settings page is generated: a product that declares a new setting gets its field without a change to the console.

### 7.7 The installer

Shown alone while the installation is not installed. One step a page, with **Steps** on the side, following `20-odin.md` section 6.2: the setup code and the owner; the base address; the key service; the object store; the trace store and what is kept; mail; the brand; a first provider; done. Each resource step has a "test" button and shows the result in words. A step set by the deployment is shown as done and cannot be changed. The last page links to "First call".

### 7.8 My account

A link to the portal's account pages (`70-draupnir.md`). The console has none of its own.

## 8. States every page has

| State | Shows |
|---|---|
| Loading | a skeleton of the page's shape, never a blank page |
| Empty | what this is, and the one action that fills it |
| Error | the words of the error, its code, the request id, "try again" |
| No permission | not reachable from the navigation; by address, a page that says which role is needed |
| A product is off or down | a banner on that product's pages; the rest of the console works |

## 9. Mail templates

`mail/` holds `invite_member`, `alert` and `test`, each as an HTML file and a text file with variables only, as `20-odin.md` section 10 defines. They use the brand's name, logo and colour. They are fixed by default; an installation may replace them.

## 10. Tests owed

1. Every component: its states, the keyboard, axe, both themes.
2. Every page: against fake answers (msw) made from the products' descriptions: loading, empty, error, and each role.
3. `permissions.ts` against the tables of the specifications.
4. End to end (Playwright) against the development stack: install, sign in, add a provider, make a key, make a call, open its trace.
5. No request leaves the origin: a test fails on any other host.
6. The size of the first load is under 300 KB compressed; pages are loaded when opened.

## 11. Limits and failure

| If | Then |
|---|---|
| Heimdall is down | no sign-in; a signed-in member works until the access token ends |
| One product is down | its pages show the banner; the others work |
| The token's role changed | the next renewal carries the new role; the navigation follows |
| The browser is old | the console needs a browser of the last two years; an older one gets a plain page that says so |

## 12. Tasks

All in the repository `yggdrasil`. Each task's full card is in `61-yggdrasil-build.md` section 9; this table is the summary.

| # | Task | Read | Done when |
|---|---|---|---|
| Y.1 | The workspace, the build, the checks (types, lint, the token check, the licence check) | 2, 3 | a raw colour fails the build; a copyleft dependency fails the build |
| Y.2 | Tokens, themes, the brand colour, fonts | 5.1 | every brand colour of a test set gives text with contrast of at least 4.5 to 1; both themes render |
| Y.3 | Components: actions, forms, layout, feedback | 5.2 | the tests of section 10 point 1 pass for each |
| Y.4 | Components: DataTable, FilterBar, SavedViews, charts | 5.2 | 10,000 rows scroll smoothly; a filter is in the address and restores from it |
| Y.5 | The API client, the generated types, sign-in | 4.2, 4.3 | a renewal happens once for many calls at the same time; a user without a role sees the one page |
| Y.6 | The shell, the command menu, the states | 6, 8 | each role sees its navigation and no more |
| Y.7 | The installer | 7.7 | the end-to-end install passes; a step set by the deployment cannot be changed |
| Y.8 | Access pages | 7.2 | each page against fake answers, for each role |
| Y.9 | Models pages, PolicyEditor, RuleBuilder | 7.3 | weights always sum to 100; a rule built in the form equals the JSON of `30-huginn.md` section 8 |
| Y.10 | Usage, ceilings, health | 7.3 | sums equal the fake rows |
| Y.11 | TraceTree, TraceTimeline, Conversation, MediaView, the page of a trace | 7.4 | a trace of 5,000 spans opens and scrolls; without `saga.content.read` no content is requested at all |
| Y.12 | Live, traces, sessions, scores, review | 7.4 | |
| Y.13 | Datasets, experiments, judges, prompts, capture | 7.4 | |
| Y.14 | The playground | 7.4 | three columns stream at once; each links to its trace |
| Y.15 | Data pages and the file browser | 7.5 | the banner of a recorded opening is shown before any content is requested |
| Y.16 | Platform pages; generated settings | 7.6 | a setting of every type gets the right field; a locked one cannot be edited |
| Y.17 | Mail templates | 9 | each renders with sample data in HTML and text |
| Y.18 | The container and its headers | 4.1 | the headers are present; the test of section 10 point 5 passes |

Stop and ask the owner if a page needs a route no product offers, or a library outside section 3.

## 13. What this file asks of other specifications

- Each product keeps an `openapi.yaml` at the root of its repository, checked by a test (section 4.3).
- Odin answers `GET /odin/v1/brand` without a credential: the name, the logo's address and the colour (`20-odin.md`).

## 14. Chosen by the designer, open to the owner

1. The libraries of section 3. shadcn/ui's components are copied in and restyled, so the look is ours.
2. The console keeps the refresh token in the tab's `sessionStorage`, protected by a strict content security policy. The other way is a small server part that keeps tokens in a cookie; it would give the console a back end of its own.
3. The console is `compact` and the portal `comfortable`, from the same tokens.
4. The brand is a name, a logo and one colour; everything else of the look is fixed.
5. The settings pages are generated from what products declare.
6. The fonts Inter and JetBrains Mono.
7. Light and dark themes both, from the start.
8. The console has no account pages of its own.

## 15. Later

- A translated console.
- Right-to-left languages. The styles use logical properties from the start, so that this stays a matter of testing and fonts.
- Dashboards inside the console.
- A second confirmation of identity before dangerous actions.
- Views a member arranges for themselves on the overview.

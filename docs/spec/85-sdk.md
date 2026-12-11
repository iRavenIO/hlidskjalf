# Odin specification, 85: Client libraries

The libraries a customer's program uses to talk to an installation: TypeScript first, then Python, then Swift.

They rest on the routes of the five products and on each product's `openapi.yaml` (`00-foundations.md` section 7). Decided with the owner on 2026-12-11; section 9 lists what the designer chose alone and the owner may change.

## 1. Goal and limits

A library does:

- sign a user in and keep the tokens fresh, where the language runs on a user's device;
- report traces with one line around a piece of work, and join model calls to them;
- fetch prompts;
- read and write a user's space, tables, collections and memory;
- manage users, keys and ceilings from the customer's server;
- give every error as a typed value with the code of `90-errors.md`.

A library does not:

- wrap the model calls. Huginn speaks the formats of OpenAI and Anthropic, so a program uses those vendors' own libraries pointed at the installation. The library only supplies the address, the credential and the trace headers for them (section 4.2);
- hold logic the server does not have. Every rule is the server's;
- send anything to any address but the installation's.

## 2. Repositories and names

| Language | Repository | Package | Runs |
|---|---|---|---|
| TypeScript | `odin-js` | `@odin/client` (the name on npm is the owner's to choose at release) | browsers, Node 20 and later, Deno, Bun, edge runtimes |
| Python | `odin-python` | `odin-client` | Python 3.10 and later; every call has a blocking and an `async` form |
| Swift | `odin-swift` | `Odin` (Swift Package Manager) | iOS 17, macOS 14 and later |

All Apache 2.0. Each follows the installation's release numbers in its major and minor: a library 0.2.x speaks to an installation 0.2 and 0.3 (`80-migrations.md` section 1: one step apart).

## 3. Two layers

1. **Generated.** One typed function per route, made from the products' `openapi.yaml` files. Nobody edits it. A check in the library's build fails when the generated code is older than the descriptions of the release it targets.
2. **Written by hand.** The part a programmer meets: the client object, sign-in, tracing, the helpers of section 4. It calls only the generated layer.

The generated layer is public too, under `raw`, so that a route with no helper yet is still reachable.

## 4. The surface

The same in every language, in that language's own style. Shown here in TypeScript.

### 4.1 The client

```ts
const odin = new Odin({ baseUrl: "https://odin.example.com", key: process.env.ODIN_KEY })   // a server
const odin = new Odin({ baseUrl, clientId: "my-app" })                                       // a user's device
const asUser = odin.forUser("usr_...")       // a server acting for a user (the key needs act_for_user)
```

- A key is accepted only where a secret can be kept. In a browser the TypeScript library refuses a key and says why; on iOS the Swift library has no key option at all.
- Every write carries an `Idempotency-Key` the library makes; a write is retried on a network failure and on 502, 503 and 504, up to three times with growing waits. A read is retried the same way. Nothing else is retried.
- `429` is waited out for `Retry-After` when that is at most 10 seconds, else given to the caller.
- Lists are iterators that follow `cursor`.
- Errors: one type, `OdinError`, with `code`, `status`, `message`, `requestId`, `details`.

### 4.2 Models

```ts
const openai = new OpenAI(odin.huginn.openai())         // { baseURL, apiKey or a token fetcher, defaultHeaders }
const anthropic = new Anthropic(odin.huginn.anthropic())
odin.huginn.headers({ tags: { feature: "summarize" }, noCache: true })   // for one call
await odin.huginn.usage.me()
```

`openai()` and `anthropic()` return the options those libraries take. Inside a traced block (section 4.4) the returned options carry the trace headers by themselves, so a model call made there appears under the right span.

### 4.3 Signing in (devices)

| | TypeScript (browser) | Swift |
|---|---|---|
| Flow | the code flow with PKCE through Heimdall's pages | the same, in the system's web sign-in sheet; or Heimdall's direct API for an app with its own screens |
| Tokens kept | access token in memory, refresh token in `sessionStorage` | the Keychain, readable only while the device is unlocked, never synced |
| Passkeys | the browser's own, on the sign-in pages | the system's passkey sheet, through the direct API |
| Renewal | one renewal at a time, however many calls wait | the same |

`odin.auth.signIn()`, `signOut()`, `user` (id, name, groups, attributes from the token), `onChange(...)`. Python has no device sign-in; it has `odin.auth.verify(token)` for a server that receives a user's token and must check it (signature, issuer, audience, expiry, with the published keys cached).

### 4.4 Traces

```ts
await odin.trace("answer-question", { session, user, tags }, async (t) => {
  const docs = await t.span("retrieve", { kind: "retrieval", input: q }, () => search(q))
  const r = await openai.chat.completions.create({ model: "chat", messages })   // joined by itself
  t.score("helpful", 1)
  return r
})
```

- A span's time, result and failure are recorded by the block. Context travels with the language's own means (`AsyncLocalStorage`, `contextvars`, task-local values), so nested and parallel work lands under the right parent.
- Spans are sent in batches in the background (every 2 seconds or 50 spans), never on the caller's path. `odin.flush()` waits for them; the library flushes at process exit where the runtime allows. If Saga cannot be reached the spans are dropped after a bounded queue and counted; the program is never slowed or failed.
- Content is sent only if the caller passes `input` and `output`; `odin.trace(..., { capture: "facts" })` sends none.
- Python also has decorators (`@odin.traced`). Each library documents how to use it with the vendor libraries' streaming.
- A program that already uses OpenTelemetry needs none of this: it points its exporter at `odin.saga.otlp()`.

### 4.5 Prompts

```ts
const p = await odin.prompts.get("support-answer", { label: "production" })
const messages = p.render({ customer_name, question })   // fails if a variable is missing
```

A prompt is kept for 60 seconds. The version used is attached to the next model call of the block as the `odin-prompt` header.

### 4.6 Data and memory

```ts
const space = odin.space()                         // the signed-in user's, or asUser.space()
await space.files.write("notes/today.md", text, { base })      // base: the version it was read at
await space.files.update("notes/today.md", (old) => old + line) // read, change, write; tried again on a conflict
await space.table("health/records.db").query("select * from meds where active = ?", [1])
await space.table("health/records.db").exec(base, [{ sql, params }])
await space.collection("docs").upsert(items); await space.collection("docs").query({ text, k: 5 })
await space.search("favourite food")
await space.memory.remember("Prefers short answers", { kind: "preference" })
await space.memory.recall("how should I answer?", { k: 5 })
await space.memory.forget(id)
for await (const change of space.changes({ after })) { ... }    // keep a local copy in step
```

- `update` is the helper for the compare-and-swap: on `version_conflict` it reads the newest version and runs the function again, up to five times.
- Large files are streamed, never held whole in memory.
- The Swift library adds a local mirror: a folder on the device kept in step with a part of the space through `changes`, readable offline, with writes queued and sent when online; a queued write that meets a conflict is given to the app to resolve.

### 4.7 Management (servers only)

`odin.admin.users`, `.groups`, `.keys` (Heimdall); `odin.admin.ceilings`, `.usage` (Huginn); `odin.admin.settings` (Odin). Thin, typed, over the generated layer. Not in the Swift library.

## 5. What each library must not do

- Log a credential, a token or any content, at any log level.
- Read an environment variable other than the ones it documents (`ODIN_BASE_URL`, `ODIN_KEY`).
- Bring a dependency that is not needed at run time. TypeScript: none beyond the platform's `fetch`. Python: `httpx` only. Swift: none.
- Call home, collect usage, or check for updates.

## 6. Documentation

Each repository holds a README that gets a programmer to a first traced model call in five minutes, a page per part of section 4, and runnable examples that the build runs against the development stack. The console's page "First call" (`60-yggdrasil.md` section 7.1) shows the same first steps.

## 7. Tests owed

1. The generated layer against the descriptions: every route has a function; the build check of section 3.
2. The hand-written layer against a fake server made from the descriptions.
3. Against the development stack, per library: a key call; a user sign-in (browser: Playwright; Swift: a UI test with a virtual authenticator); a trace with nested and parallel spans and a model call joined to it; a prompt; a file written from two clients with a conflict resolved; a table; a collection; the memory verbs.
4. No credential and no content in any log line, checked by capturing the logs of test 3.
5. A stopped Saga and a stopped queue do not slow or fail the traced program.
6. The same scenario file drives test 3 in all three languages, so that they cannot drift apart.

## 8. Tasks

Each task's full card is in `86-sdk-build.md`.

| # | Task | Where | Done when |
|---|---|---|---|
| K.1 | The generator setup and the build check | each | a changed description without regenerated code fails the build |
| K.2 | The client, retries, errors, lists | `odin-js` | test 2 |
| K.3 | Browser sign-in | `odin-js` | test 3, sign-in |
| K.4 | Traces and the options for the vendor libraries | `odin-js` | test 3, trace; test 5 |
| K.5 | Prompts, data, memory, management | `odin-js` | test 3, the rest; test 4 |
| K.6 | The console and the portal use `odin-js` for their API client | `yggdrasil`, `draupnir` | their own tests pass on it |
| K.7 to K.10 | The same four for Python, with blocking and `async` forms and token checking | `odin-python` | the same tests |
| K.11 to K.13 | Swift: the client and sign-in with the Keychain and passkeys; traces; data and memory | `odin-swift` | the same tests |
| K.14 | Swift: the local mirror | `odin-swift` | edits made offline arrive after reconnecting; a conflict reaches the app |
| K.15 | The shared scenario file and its runner | `hlidskjalf` | test 6 |

Order: K.1 to K.6, then Python, then Swift.

## 9. Chosen by the designer, open to the owner

1. The libraries do not wrap model calls; they configure the vendors' libraries.
2. One generated layer and one hand-written layer, with the generated one public as `raw`.
3. The console and the portal are built on the TypeScript library, so that it is tested by our own use.
4. A key is refused in a browser and absent on iOS.
5. The Swift library alone has a local mirror for offline use.
6. The package names.
7. Kotlin and Go come later; until then the descriptions let anyone generate a client.

## 10. Later

- Kotlin, Go.
- A command-line tool.
- A server that offers the installation's routes to agents by the Model Context Protocol.

# Odin specification, 86: The client libraries, the build file

`85-sdk.md` says what the libraries offer. This file says how each is laid out, how the generated layer is made, how the shared scenarios work, and gives the tasks as cards.

Read `85-sdk.md` first. Where files differ, stop and ask. None of the three repositories exists until the owner says so (`99-build-plan.md` section 3, question 5).

## 1. Layout

```
odin-js/                      odin-python/                       odin-swift/
  api/*.yaml, api/SOURCES       api/*.yaml, api/SOURCES            api/*.yaml, api/SOURCES
  src/raw/      generated       src/odin/raw/     generated        Sources/Odin/Raw/      generated
  src/client.ts                 src/odin/client.py                 Sources/Odin/Client.swift
  src/http.ts   retries, errors src/odin/_http.py                  Sources/Odin/HTTP.swift
  src/auth/                     src/odin/auth.py  (verify only)    Sources/Odin/Auth/
  src/huginn.ts                 src/odin/huginn.py                 Sources/Odin/Huginn.swift
  src/trace/                    src/odin/trace/                    Sources/Odin/Trace/
  src/prompts.ts                src/odin/prompts.py                Sources/Odin/Prompts.swift
  src/space/                    src/odin/space/                    Sources/Odin/Space/, Mirror/
  src/admin.ts                  src/odin/admin.py                  (none)
  test/, examples/, scenarios/  tests/, examples/, scenarios/      Tests/, Examples/, Scenarios/
```

`api/` holds copies of the five products' `openapi.yaml`, and `api/SOURCES` the release and commit of each.

## 2. The generated layer

| Library | Made with | Run-time dependency |
|---|---|---|
| TypeScript | `openapi-typescript` for the types, and `scripts/gen.mjs`, which writes one function per operation over the library's own `http.ts` | none |
| Python | a script of the repository, `scripts/gen.py`, which reads the descriptions and writes typed dictionaries (`TypedDict`) and one function per operation, each in a blocking and an `async` form, over `_http.py` | `httpx` |
| Swift | a script of the repository, `Scripts/gen.swift`, which writes `Codable` types and one `async` function per operation over `HTTP.swift` | none |

The generators are small because the descriptions follow one house style (`00-foundations.md` section 7): JSON bodies, one error shape, `cursor` and `limit`. A generator supports exactly what the descriptions use and fails loudly on anything else. If writing one turns out to need more than about 600 lines, stop and ask the owner whether to take a ready generator and its run-time dependency instead.

**The build check**: `gen --check` regenerates into a temporary folder and fails on any difference from `raw/`. A function's name is the operation's `operationId`; a description without one on any operation fails the generator, and the product's own `openapi` test requires it.

## 3. The hand-written layer, points that must not be guessed

- **Retries** (`http`): at most 3 tries after the first, waits of 0.5, 1 and 2 seconds with up to 25 percent random added; on a network failure, `502`, `503`, `504`; on `429` only when `Retry-After` is at most 10 seconds. The same `Idempotency-Key` on every try of one write. A body that is a stream is not retried.
- **A key in a browser**: the TypeScript client throws at construction when `key` is set and `typeof window !== 'undefined'` and the option `dangerouslyAllowBrowserKey` is not set; the message says why.
- **Renewal**: one promise or task at a time, as `61-yggdrasil-build.md` section 4.1.
- **Trace context**: Node, Deno, Bun: `AsyncLocalStorage`; a browser has no such means, so there `t.span` passes the context to its callback and nested calls must use that argument; this is said in the page of traces. Python: `contextvars`. Swift: `@TaskLocal`.
- **The trace queue**: at most 2,000 spans waiting; a batch every 2 seconds or 50 spans to `POST /saga/v1/spans`; a failed batch is tried twice more, then dropped and counted in `odin.stats().spansDropped`; the sender never throws into the program.
- **`openai()` and `anthropic()`**: return `{ baseURL, apiKey, defaultHeaders, fetch }`. `fetch` is a wrapper that, at the time of each request, adds the present trace headers (`odin-trace-id`, `odin-parent-id`, `odin-session-id`, `odin-prompt`) and, for a device, a fresh token. The exact option names of each vendor library are taken from that library's documentation on the day of the build; if a vendor library offers no way to pass a `fetch` or headers per request, stop and ask.
- **`files.update`**: read with the version, run the function, write with `base`; on `version_conflict` again, at most 5 times, then the error.
- **`changes`**: calls `GET .../changes?after=&wait=30` in a loop; a network failure waits 1 second doubling to 30; the iterator ends when the caller stops it.
- **Python `auth.verify`**: fetches `/heimdall/.well-known/jwks.json` (kept 5 minutes, fetched again once on an unknown `kid`), checks `ES256`, `iss`, `aud`, `exp` with 60 seconds of leeway. The signature check uses the `cryptography` package, which is then an optional dependency (`pip install odin-client[verify]`).
- **The Swift mirror**: a folder in the app's container, with `Data` protection "complete until first user authentication"; a small JSON file per mirrored path with its version; a queue of writes kept on disk; on reconnect, each queued write is sent with its `base`, and a `version_conflict` calls the app's handler with both versions.

## 4. The shared scenarios

`scenarios/*.yaml` is the same set of files in the three repositories, copied from the workspace's `e2e/sdk/` (a check compares their hashes with `SOURCES`). A scenario is a list of steps in a small vocabulary:

```yaml
name: file-conflict
steps:
  - as: user_a
    do: space.files.write
    with: { path: notes/a.md, text: one, base: 0 }
    save: v1
  - as: user_a_second_client
    do: space.files.write
    with: { path: notes/a.md, text: two, base: 0 }
    expect_error: version_conflict
  - as: user_a_second_client
    do: space.files.update
    with: { path: notes/a.md, append: " two" }
  - as: user_a
    do: space.files.read
    with: { path: notes/a.md }
    expect: { text: "one two" }
```

Each library has a runner of about 200 lines that maps `do` to its own call. A `do` a runner does not know fails the run, so a new scenario forces all three to implement it. The scenarios: `key-call`, `user-sign-in` (the token is given by the harness; the sign-in itself is the per-library UI test), `trace-nested-parallel`, `trace-model-call-joined`, `prompt-render`, `file-conflict`, `table`, `collection`, `memory`, `saga-down-not-slower`.

## 5. Tasks

Each card follows `01-engineering.md` section 9 in the language's own tools.

### K.1 The generator and the build check (each library)
- **Tests:** every operation of every description has a function; `gen --check` fails after a description changes; an operation without `operationId` fails; an unsupported construct fails with its place named.

### K.2 The client, retries, errors, lists (`odin-js`)
- **Tests against a fake server:** `Retry_NetworkAnd5xx_ThreeTimes_SameIdempotencyKey`; `NoRetry_On4xx`; `429_WaitsShortRetryAfter_GivesLong`; `Error_Shape`; `List_FollowsCursor`; `Key_RefusedInBrowser`; `ForUser_SendsOdinUser`; `NoEnvBeyondDocumented`.

### K.3 Browser sign-in (`odin-js`)
- **Tests:** the code flow with PKCE against the stack (Playwright); `OneRenewalForManyCalls`; `RefreshTokenOnlyInSessionStorage`; `SignOut_Revokes`; `OnChange_Fires`.

### K.4 Traces and the vendor options (`odin-js`)
- **Tests:** `Span_RecordsTimeResultFailure`; `Nested_And_Parallel_RightParents`; `Batch_Every2sOr50`; `Queue_Bounded_DropsAndCounts`; `SagaStopped_ProgramNotSlower` (a traced loop takes within 5 percent of the untraced one); `Flush_Waits`; `ModelCall_CarriesTraceHeaders`; `CaptureFacts_SendsNoContent`; `NoContentInLogs`.

### K.5 Prompts, data, memory, management (`odin-js`)
- **Tests:** `Prompt_Render_MissingVariableFails`; `Prompt_Kept60s`; `Prompt_HeaderOnNextCall`; `Update_RetriesOnConflict_FiveTimes`; `LargeFile_Streamed` (memory stays flat for a 200 MB file); `Changes_ReconnectsAndContinues`; the scenarios of section 4.

### K.6 The console and the portal use `odin-js`
- In `yggdrasil` and `draupnir`: `src/api/client.ts` and `src/auth/` become thin wrappers over `@odin/client`; their own tests pass unchanged. Done only after the package's name is settled with the owner; until then the two apps keep their own client.

### K.7 to K.10 Python
- The cards K.1, K.2, K.4, K.5 again, each test in a blocking and an `async` form; plus `Verify_GoodToken`, `Verify_WrongIssuerAudienceExpiry`, `Verify_UnknownKidFetchesOnce`, `Traced_Decorator`.

### K.11 to K.13 Swift
- K.11: the client and sign-in. **Tests:** as K.2; tokens in the Keychain with the class "when unlocked, this device only"; the web sign-in sheet and the direct API with a passkey in a UI test with a virtual authenticator; no key option exists (a compile-time fact, shown by the public interface).
- K.12: traces, as K.4 with `@TaskLocal`.
- K.13: data and memory, as K.5.

### K.14 Swift: the local mirror
- **Tests:** `OfflineEdits_ArriveAfterReconnect`; `Conflict_ReachesTheApp_WithBothVersions`; `Queue_SurvivesRestart`; `Mirror_FilesProtected`.

### K.15 The shared scenarios and their runners
- **Files (workspace):** `e2e/sdk/*.yaml`, `e2e/sdk/run.sh` (runs the three runners against the stack and writes `docs/runs/sdk-scenarios.txt`).
- **Done when:** every scenario passes in every library that exists; a library that does not exist yet is listed as not run.

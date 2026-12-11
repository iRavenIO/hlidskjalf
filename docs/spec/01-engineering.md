# Odin specification, 01: Engineering

How the code of every product is laid out and written: the tools, the libraries, the shared packages with their exact functions, and the conventions that `00-foundations.md` states as rules and this file turns into code.

It is binding like the foundations. A builder who follows this file and a product's specification should not have to choose a library, a folder, a name or a pattern. If something still needs choosing, stop and ask.

Versions were read from the Go module proxy on 2026-12-11.

## 1. Tools

| Tool | Version | Use |
|---|---|---|
| Go | 1.27 | every service |
| `gofmt`, `go vet`, `staticcheck` | with the Go release | must pass before a commit |
| `make` | any | the one entry to build and test (section 3) |
| Node | 22 | the front ends and the TypeScript library only |

Go modules are named `github.com/iRavenIO/<repository>`: `github.com/iRavenIO/odin`, `.../heimdall`, `.../huginn`, `.../saga`, `.../muninn`.

## 2. Libraries

A product uses the libraries of this table and the shared packages of section 5, and nothing else, unless its own specification names one more. Each is under a licence that fits Apache 2.0.

| Need | Library | Version | Note |
|---|---|---|---|
| HTTP server and routing | the standard library, `net/http` with method and wildcard patterns (`mux.HandleFunc("GET /heimdall/v1/users/{id}", ...)`) | | no router library |
| JSON | `encoding/json` with `DisallowUnknownFields` | | through `httpx.Decode` only |
| Logs | `log/slog`, JSON handler | | through `logx` only |
| rqlite | none: the shared package `rq` speaks its HTTP interface | | |
| Cache | `github.com/redis/go-redis/v9` | 9.24 | works with Valkey and Redis; through `cache` only |
| Queue | `github.com/nats-io/nats.go` and its `jetstream` package | 1.56 | through `queue` only |
| ClickHouse | `github.com/ClickHouse/clickhouse-go/v2`, native protocol | 2.52 | through `ch` only |
| Object store | `github.com/minio/minio-go/v7` | 7.4 | through `blob` only |
| Key service | none: `sealer` speaks the transit HTTP interface | | |
| Tokens | `github.com/golang-jwt/jwt/v5` | 5.4 | ES256 only; through `credential` and, in Heimdall, its signer |
| Ids | `github.com/oklog/ulid/v2` | 2.1 | through `ids` only |
| Passwords, key derivation | `golang.org/x/crypto` (`argon2`, `hkdf`) | 0.61 | |
| Text normalisation | `golang.org/x/text/unicode/norm` | 0.45 | |
| Route description check | `github.com/getkin/kin-openapi` | 0.154 | tests only |
| Test helpers | `github.com/stretchr/testify/require` | 1.12 | tests only |

No dependency injection framework, no ORM, no code generation for the server side, no web framework. SQL is written by hand in one package per product.

## 3. The layout of a product's repository

```
<product>/
  cmd/<product>/main.go        the one program; chooses the service by its first argument
  internal/
    app/                       start-up shared by every service of the product (section 6)
    <service>/                 one folder per service: routes.go, handlers, their tests
    store/                     every SQL statement of the product, one file per table
    domain/                    types and rules that do not touch a store or HTTP
    ...                        other folders the product's specification names
  migrations/                  0001_<name>.sql ... for rqlite
  migrations/clickhouse/       0001_<name>.sql ... if the product uses ClickHouse
  openapi.yaml                 every route the product serves
  settings.go                  the product's declared settings (section 5.8)
  Makefile
  LICENSE, README.md, AGENTS.md
```

`make` targets, the same in every repository:

| Target | Does |
|---|---|
| `make build` | `go build ./...` and the program into `bin/` |
| `make check` | `gofmt -l` (must print nothing), `go vet ./...`, `staticcheck ./...` |
| `make test` | `go test ./...`: unit tests, no network, no stack. Under a minute |
| `make itest` | `go test -tags=integration ./...`: needs the development stack (section 8) |
| `make openapi` | the test that compares routes and `openapi.yaml` |

A task's "Done when" is always: `make check`, `make test` and the `make itest` tests the task names all pass, and those tests exist.

## 4. Conventions of code

1. **A handler** has the form `func (h *Handlers) Name(w http.ResponseWriter, r *http.Request) error`. It returns an error; it never writes an error body itself. `httpx.Handle` turns the error into the answer.
2. **One permission per route**, declared where the route is registered (section 5.4). A handler contains no check of role or scope.
3. **Errors** are values of `*errs.Error`. Any other error that reaches `httpx.Handle` becomes `500 internal_error`, and its text goes to the log, never to the caller.
4. **SQL** lives only in `internal/store`. Every statement uses parameters; none is built by joining strings with a caller's value. Every statement names `tenant_id`.
5. **Context:** every function that does I/O takes `ctx context.Context` first. Time-outs come from the caller's context; the defaults are in section 5.
6. **Time** is read through a `Clock` interface (`Now() time.Time`) given to whatever needs it, so that tests set it. No `time.Now()` outside `main` and `logx`.
7. **Randomness** is `crypto/rand` only.
8. **No global state** except the logger. Everything a handler needs is a field of `Handlers`.
9. **No goroutine without an owner:** background work is started in `app.Run` with the service's context and stops when it is cancelled.
10. **Comments** say why, not what. Exported names have a comment. No comment names a tool or a person.
11. **Tests** sit beside the code as `_test.go`. A test's name says the rule it checks: `TestReserve_RefusesAboveLimit`. Integration tests carry `//go:build integration`.
12. **Never logged, never in an error's message:** a secret, a token, a key, a password, an email address, a display name, a body, or any content of a user's data. `logx` accepts only the attribute names of section 5.9.

## 5. The shared packages

All in `github.com/iRavenIO/odin/pkg/`. A product imports them and never copies them. Changing one needs every product's tests to pass.

### 5.1 `ids`

```go
func New(prefix string) string            // "usr_" + 26 lower-case Crockford characters, time-ordered
func Valid(id, prefix string) bool
func Time(id string) (time.Time, error)   // the moment inside the id
func Prefix(id string) string
```

Prefixes are constants declared by each product in its `domain` package.

### 5.2 `errs`

```go
type Error struct { Code string; Status int; Message string; Details map[string]any }
func (e *Error) Error() string
func New(code string, details ...map[string]any) *Error   // looks the code up; panics on an unknown code
func Is(err error, code string) bool
func Register(code string, status int, message string)    // called at start by each product for its own codes
```

The codes every product shares (`90-errors.md` section 1) are registered by the package itself. `Message` is the fixed plain sentence of the code; it never holds a value from the request.

### 5.3 `httpx`

```go
type HandlerFunc func(w http.ResponseWriter, r *http.Request) error
func Handle(h HandlerFunc) http.Handler                 // writes the error form of the foundations, section 7
func Decode(r *http.Request, v any, maxBytes int64) error   // 400 invalid_request on unknown field, wrong type, too large
func JSON(w http.ResponseWriter, status int, v any) error
func NoContent(w http.ResponseWriter) error

type Page struct { Cursor string; Limit int }
func ReadPage(r *http.Request) (Page, error)            // default 50, most 200
func EncodeCursor(v any) string                         // base64url of JSON; opaque to the caller
func DecodeCursor(s string, v any) error                // 400 invalid_request when it does not parse

func RequestID(r *http.Request) string
func Chain(h http.Handler, m ...func(http.Handler) http.Handler) http.Handler
```

Middleware, applied by `app` in this order to every public route: `Recover` (a panic becomes `500 internal_error`), `RequestID` (reads or makes `rqs_...`, sets the answer's header `odin-request-id`), `Log` (one line per request), `Installed` (the check of the foundations, section 6.5), `Credential` (section 5.4), `RateLimit`, `Idempotency`.

**A cursor** holds the sort key of the last row returned, never an offset. A list query is `WHERE (sort_key, id) < (?, ?) ORDER BY sort_key DESC, id DESC LIMIT ?` with `limit + 1` rows asked, so that `next_cursor` is known without a count.

**Idempotency.** For a request with the header `Idempotency-Key` (1 to 128 visible ASCII characters) on a route registered with `Idempotent()`:

1. The cache key is `<product>:idem:<caller>:<SHA-256 of the header>`, where `<caller>` is the user's id, the key's id, or the address for an anonymous caller.
2. `SET key {"state":"running","body_hash":...} NX EX 86400`. If it was set, the handler runs.
3. If it existed with the same `body_hash` and `state` `done`, the stored status, headers and body are answered. With `state` `running`, the answer is `409 idempotency_conflict` with `details.reason = "in_progress"`. With another `body_hash`, `409 idempotency_conflict`.
4. After the handler: an answer with a status below 500 and not 429 replaces the entry (at most 64 KB of body is kept; a larger answer is kept as its status and `Location` only); any other answer deletes the entry.

**Rate limits** are fixed windows of one minute in the cache: `INCR <product>:rate:<scope>:<subject>:<minute>` with a life of two minutes. A route is registered with its scope and its limit; the defaults are 600 a minute per user or key and 60 a minute per address for anonymous routes. A product's specification overrides them where it says so.

### 5.4 `credential` and `authz`

```go
type Caller struct {
    Tenant, Kind, User, Role, Client, Session, Key, RequestID string   // Kind: anonymous, user, key, internal
    Groups, Scopes []string
    Attrs map[string]string
}
func From(ctx context.Context) Caller

type Verifier struct{ ... }
func NewVerifier(cfg Config, c cache.Client, clock Clock) *Verifier
func (v *Verifier) Middleware(next http.Handler) http.Handler   // fills Caller; never refuses by itself
```

`Middleware` reads `Authorization: Bearer <value>`. A value that starts with `odk_` is checked as a key (foundations 6.2), anything else as a token (6.1). With no header the caller is `anonymous`. A credential that is present and wrong is refused at once with `401 invalid_token` or `401 invalid_key`.

```go
// authz
type Rule struct { Permission string; AllowUser bool; AllowAnonymous bool; Internal bool }
func Require(rule Rule) func(http.Handler) http.Handler
func RegisterRole(role string, permissions ...string)      // each product registers its table at start
```

How `Require` decides, in this order:

1. `Internal`: only a caller of kind `internal`. Otherwise `404 not_found`.
2. `AllowAnonymous`: anyone.
3. A caller of kind `anonymous`: `401 missing_credentials`.
4. `AllowUser` (a route a user calls for their own account or data): any caller with a `User`.
5. `Permission`: a user whose `Role` holds it; or a key whose `Scopes` contain it. A key acting for a user (`odin-user`) passes if the key holds the permission, or `AllowUser` is set and the key holds the scope the product's specification names for acting as a user.
6. Otherwise `403 forbidden`.

A route is registered once, in the service's `routes.go`:

```go
r.Handle("GET /heimdall/v1/users/{id}", h.GetUser, authz.Rule{Permission: "heimdall.users.read"})
r.Handle("POST /heimdall/v1/users", h.CreateUser, authz.Rule{Permission: "heimdall.users.create"}, httpx.Idempotent())
```

The same `routes.go` is what the `openapi` test walks.

### 5.5 `rq`

The rqlite client. It speaks only to the HTTP interface, with the address of `ODIN_<PRODUCT>_DB_URL` (a comma-separated list of nodes; the client follows redirects to the leader and tries the next node on failure).

```go
type Stmt struct { SQL string; Args []any }
type DB struct{ ... }
func Open(urls string) (*DB, error)
func (d *DB) Exec(ctx context.Context, stmts ...Stmt) ([]Result, error)        // one transaction, all or nothing
func (d *DB) Query(ctx context.Context, level Level, s Stmt) (*Rows, error)
func (d *DB) QueryOne(ctx context.Context, level Level, s Stmt, dest ...any) error   // errs "not_found" when no row
const ( Weak Level = iota; None; Strong )
```

Rules a product follows:

1. **Reads.** `None` for lists and pages of the panel (may be a few milliseconds behind). `Weak` when the answer decides a write (a uniqueness check, a state transition). `Strong` never, except in the migration runner.
2. **Writes are safe to send twice.** The id is made before the first attempt. A create is `INSERT ... ON CONFLICT(id) DO NOTHING`; the service then reads the row and compares: the same content is success, other content is `409`. An update carries the condition that makes it true only once (`WHERE id = ? AND version = ?`, or `WHERE status = 'pending'`), and "no row changed" is read back to tell a repeat from a conflict. A delete of a missing row is success.
3. `Exec` retries by itself on a network failure and on "no leader", three times with waits of 100, 300 and 900 ms, because of rule 2.
4. Several statements that must hold together are one `Exec`. There are no interactive transactions.
5. A table's primary key is `id TEXT PRIMARY KEY` unless its specification says otherwise. Every table has `tenant_id TEXT NOT NULL`, `created_at INTEGER NOT NULL`, `updated_at INTEGER NOT NULL`. Booleans are `INTEGER` 0 or 1. JSON is `TEXT`. Tables are made `STRICT`.
6. Time-outs: 2 seconds for a read, 5 for a write.

### 5.6 `migrate`

```go
func RQLite(ctx context.Context, db *rq.DB, product string, files fs.FS) (applied []int, err error)
func ClickHouse(ctx context.Context, conn ch.Conn, database string, files fs.FS) (applied []int, err error)
```

- Files are embedded in the program (`//go:embed migrations/*.sql`), named `NNNN_<name>.sql` with no gap in the numbers.
- rqlite: the table `<product>_schema_migration (number INTEGER PRIMARY KEY, name TEXT, applied_at INTEGER)`. Each file and the insert of its number are one `Exec`.
- ClickHouse: the table `<database>.schema_migration`. A file holds statements separated by a line `-- +next`; each must be safe to send twice.
- Run by `<product> migrate`, a subcommand every program has. No service runs migrations at start. A service refuses to become ready while the recorded number is below the one it was built with.

### 5.7 `cache`, `queue`, `ch`, `blob`, `sealer`

Thin packages that open the connection from the boot settings, set time-outs and hide the library.

```go
// cache: go-redis's UniversalClient, opened from ODIN_CACHE_URL
func Open(url string) (Client, error)
func Key(product string, parts ...string) string          // "huginn:cell:usr_...:2026-12-11"
func Slot(tag string, rest ...string) string               // "huginn:{usr_...}:cell:..." for keys a script touches together
```

A script (`EVAL`) is kept as a `.lua` file beside the code that calls it, loaded once with `SCRIPT LOAD`, and touches only keys built with one `Slot` tag.

```go
// queue
func Open(url string) (*Conn, error)
func (c *Conn) Publish(ctx context.Context, subject string, actor Actor, data any) error   // builds the envelope; the message id is the NATS dedupe id
func (c *Conn) Consume(ctx context.Context, stream, consumer string, subjects []string, h func(ctx context.Context, m Message) error) error
```

Streams, made by `<product> migrate` if absent:

| Stream | Subjects | Kept | Copies |
|---|---|---|---|
| `EVENTS` | `odin.heimdall.>`, `odin.odin.>`, `odin.huginn.>`, `odin.saga.>`, `odin.muninn.>` | 14 days | 3 |
| `MAIL` | `odin.cmd.mail.>` | 1 hour | 3 |
| `TRACE` | `odin.cmd.saga.>` | 24 hours | 3 |
| `WEBHOOK` | `odin.cmd.odin.webhook` | 5 days | 3 |

A consumer is durable and named `<product>-<service>-<purpose>`. A handler that returns an error is tried again after 1, 5, 30 and 120 seconds, then every 10 minutes; after 24 hours the message is dropped, counted, and the alert `<product>.consumer.stuck` is raised. A handler must be safe for a repeated message (foundations, section 9): it either does an idempotent write, or records the message's id with `SET <product>:seen:<consumer>:<id> 1 NX EX 172800` and skips a seen one.

```go
// sealer
func Open(addr, role string) (*Sealer, error)
func (s *Sealer) Seal(ctx context.Context, key string, plaintext []byte, aad string) (string, error)
func (s *Sealer) Open(ctx context.Context, key string, sealed string, aad string) ([]byte, error)
```

`aad` is passed to the key service as the transit `context` where the key is derived, and is otherwise bound by sealing `len(aad) || aad || plaintext` and checking it on opening. Every use states an `aad` that names the table, the row and the column, for example `heimdall/provider/<id>/secret`, so that a sealed value copied to another row does not open. Time-out 2 seconds; a failure is `503 key_service_unavailable`.

`ch` opens a connection pool to the product's database and offers `Insert(ctx, table, rows)` that sends rows in one batch; a service batches for at most one second or 1,000 rows. `blob` offers `Put`, `PutIfAbsent`, `Get`, `GetRange`, `Delete`, `List(prefix, after)`, `Presign(method, key, life)`, always under `<tenant>/<product>/`.

### 5.8 `settings`

```go
type Def struct { Name, Type string; Default any; Min, Max *float64; Allowed []string; WriteRole string }
func Declare(product string, defs []Def, constraints ...Constraint) *Set
func (s *Set) Start(ctx context.Context, c cache.Client, q *queue.Conn) error   // reads the entry, follows changes, re-reads every 60 s
func (s *Set) Bool(name string) bool
func (s *Set) Int(name string) int64
func (s *Set) Text(name string) string
func (s *Set) List(name string) []string
func (s *Set) Secret(ctx context.Context, name string) ([]byte, error)          // opened through sealer, held 60 s
func (s *Set) OnChange(name string, f func())
```

A product's `settings.go` holds its `[]Def`, copied from the table of settings in its specification. Reading a name that was not declared panics in tests and returns the zero value in a running service with an error log.

### 5.9 `logx`

`logx.Request(ctx, attrs...)` and `logx.Event(ctx, msg, attrs...)`. An attribute's name must be one of: `request_id`, `service`, `route`, `caller`, `status`, `duration_ms`, `bytes_in`, `bytes_out`, `code`, `id` (any id of the foundations' form), `count`, `error_kind`, `attempt`, `version`. Any other name is refused at compile time by the package's typed helpers (`logx.ID("usr_...")`, `logx.Count(3)`), so that a value of a user cannot be logged by accident. An error's text is logged only as `error_kind`, a short fixed word chosen by the code.

### 5.10 `testkit`

For tests only.

```go
func Clock(t time.Time) *FakeClock
func Token(t *testing.T, claims map[string]any) string          // signed by a test key that testkit's verifier trusts
func Key(t *testing.T, scopes ...string) string                 // writes the published key record into the test cache
func Stack(t *testing.T) *Env                                   // integration: connections to the development stack, each test under its own tenant id and prefixes
// Env.Stop(name) and Env.Start(name) stop and start one part of the stack for a failure test; such tests run alone (no t.Parallel)
func AssertNoSecrets(t *testing.T, logs []byte, secrets ...string)
func CallTwice(t *testing.T, do func() *http.Response)          // asserts both answers are equal and the effect happened once
func FakeProvider(t *testing.T) *Provider                       // an OpenAI-shaped and an Anthropic-shaped model provider with scripted answers, delays and failures
```

`Stack` gives every test a fresh tenant id and uses it in every table, cache key, subject and path, so that tests run side by side on one stack and leave nothing that another test sees.

## 6. How a program starts

`cmd/<product>/main.go` reads the first argument: a service's name, `migrate`, or `version`. `internal/app.Run(ctx, service)` then does, in order:

1. Read the boot settings (section 7). A missing one stops the program with a message that names it.
2. Open rqlite, the cache, the queue, the key service, and what else the product uses.
3. Check the installed release (`80-migrations.md` section 3) and the migration number.
4. Start `settings`.
5. Build the `Handlers` of the service and register its routes.
6. Serve: the public port `ODIN_HTTP_ADDR` (default `:8080`), and the internal port `ODIN_INTERNAL_ADDR` (default `:8081`) with `/healthz`, `/readyz`, `/metrics` and the routes marked `Internal`.
7. On `SIGTERM`: `/readyz` fails at once, new requests are refused after 5 seconds, running ones get 25 seconds, then background work is cancelled.

`/readyz` is true only when steps 2 to 4 are done and the last check of each store, made every 5 seconds, passed.

`/metrics` is the Prometheus text format: a counter of requests by route and status, a histogram of durations by route, and the gauges each product's specification names.

## 7. Boot settings

| Name | Meaning |
|---|---|
| `ODIN_BASE_URL` | the base address |
| `ODIN_TENANT_ID` | the installation's tenant |
| `ODIN_<PRODUCT>_DB_URL` | rqlite nodes |
| `ODIN_CACHE_URL` | the cache; `redis://` or `rediss://`, several nodes separated by commas |
| `ODIN_QUEUE_URL` | NATS |
| `ODIN_KEYSERVICE_URL`, `ODIN_KEYSERVICE_ROLE` | the key service and the role to sign in with |
| `ODIN_KEYSERVICE_TOKEN_FILE` | development only: a file with a token, used instead of the service account |
| `ODIN_HTTP_ADDR`, `ODIN_INTERNAL_ADDR` | ports |
| `ODIN_LOCKED_SETTINGS_FILE` | Odin's config service only: the locked settings (`21-odin-build.md` section 4.3) |
| `ODIN_DRAUPNIR_INTERNAL_URL`, `ODIN_YGGDRASIL_INTERNAL_URL` | Odin's mail service only: where it fetches mail templates |
| `ODIN_TOOL_CLIENTS_FILE` | Heimdall only: the bundled tools that sign in through it (`11-heimdall-build.md` section 12) |
| `MUNINN_WORK_DIR` | Muninn only: a memory-backed folder for decrypted table files and segments (`51-muninn-build.md` section 1) |
| `ODIN_TRUSTED_PROXIES` | how many proxies stand before a service, to find the caller's network address; default 1 |
| `ODIN_LOG_LEVEL` | `info` (default) or `debug`; `debug` still obeys section 4 point 12 |

The trace store, the object store and mail are not boot settings: they are resources kept by Odin's config service (`20-odin.md` section 6.1) and reach a product as settings.

## 8. The development stack and tests

- The stack is the set of programs of `dev/compose.yaml` on the addresses of `docs/design/03-deployment.md`. How it is started on a builder's machine is question 3 of `99-build-plan.md`. A builder never starts or changes it without that answer.
- `make itest` reads the stack's addresses from `dev/stack.env` in the workspace and skips, saying so, when the file is absent. A skipped test is reported as not run, never as passed.
- Unit tests fake the stores with the small in-memory fakes of `testkit` (`testkit.Cache()`, `testkit.Queue()`, `testkit.DB()` which runs the product's migrations on an in-process SQLite). Rules that depend on a store's real behaviour (a script, a conditional write, a queue redelivery) are integration tests.
- The `openapi` test walks the registered routes and fails on: a route without a description, a description without a route, a permission that differs, or an error code a handler can return that the description does not list.

## 9. The form of a task, in full

Every task in a product's task file has these parts. A builder does them in order and reports against them.

| Part | Holds |
|---|---|
| Needs | the tasks that must be done first |
| Read | the sections to read, by file and number |
| Files | the files to make or change |
| Do | numbered steps, each one thing |
| Tests | the tests to write, by name, with what each asserts |
| Done when | the commands that pass |
| Stop if | what goes back to the owner |

A report says, for each of "Tests": written, run, passed; and names anything not exercised.

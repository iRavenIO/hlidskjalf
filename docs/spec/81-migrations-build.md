# Odin specification, 81: Migrations, the build file

`80-migrations.md` gives the rules. This file says exactly what to build for them: the shared package, the upgrade job, the build check, and template versions in Muninn, with the tasks as cards.

Read `80-migrations.md` first. Where files differ, stop and ask.

## 1. The release and the forms (`odin/pkg/version`)

```go
var Release = "0.0.0"                       // set at build: -ldflags "-X .../pkg/version.Release=0.2.1"
type V struct{ Major, Minor, Patch int }
func Parse(s string) (V, error)
func Step(from, to V) int                   // 0 same minor; 1 the next minor, or the first minor of the next major after the last minor of this one; -1 anything else
func CheckStart(installed, upgradingTo string) error
func WriteOld(ctx context.Context) bool     // true while the installed version is the release before this one: write the forms of N-1
```

- `CheckStart` passes when `installed` is this release's minor, or the minor before it, or `upgradingTo` is this release's minor. A fresh installation (no row yet) passes. Otherwise the service logs `version.refused` with both numbers and exits with status 78.
- "The last minor of a major" is listed in the file `pkg/version/majors.go` (a map of major to its last minor), added to by the release that opens a new major.
- `WriteOld` reads `odin:install` through the package `install` (kept 5 seconds). A product calls it wherever it writes a record, a message or an object whose form changed in this release.
- **`forms.txt`**, at the root of every product: one line per stored thing that has a form number, `name number`, for example `cache.huginn.catalogue 1`, `queue.envelope 1`, `object.muninn.commit 1`. A test in each product compares it with the constants in the code.

## 2. The build check (X.1b)

`scripts/check-release.sh <tag>` in every product, run by the build before anything else:

1. Parse the tag `vA.B.C`. If `C` is 0, pass.
2. Find the newest earlier tag `vA.B.*`. Compare, between that tag and the tag being built: the list of files under `migrations/` (names and contents) and `forms.txt`.
3. Any difference: fail with "this release changes a stored form; it must raise the minor number (`80-migrations.md` section 2)".

A migration file, once in a tag, never changes: the same script fails when a file that existed at the earlier tag has other contents, whatever the tag.

## 3. The upgrade job (X.2)

`odin upgrade <step>`, run by the chart: `check`, `backup` and `expand` before the new services start; `wait` and `finish` after. Each step is safe to run again.

| Step | Does |
|---|---|
| `check` | reads `odin_install`. `Step(installed, Release)` is -1: prints which release to install first, exits 2. 0 with no migration pending: prints "nothing to do", and the later steps do nothing. A finish of an earlier upgrade still open (`upgrading_to` set to another release): exits 2 |
| `backup` | asks rqlite for a backup (its backup route), streams it to `<tenant>/odin/backup/<installed>-to-<release>-<time>.sqlite` in the object store, then reads it back and checks: it begins with the SQLite header, and its size equals the page size times the page count written in that header. Keeps the newest 5 backups |
| `expand` | sets `upgrading_to`; publishes `odin.odin.install.state`. The chart then runs `<product> migrate` for every product (rqlite and ClickHouse migrations) |
| `wait` | until every entry `odin:service:*` names this release and at least one copy of every service of every product that declared settings is present; at most 30 minutes, then fails |
| `finish` | sets `odin:install`'s `finishing = <release>`; waits until every product's entry `odin:finish:<product>` says `{"release": <this>, "state": "done"}` (a product with no finishing work writes that at once when it sees `finishing`); then, in one `Exec`, sets `version = release` and empties `upgrading_to` |

A failed step raises `odin.upgrade.failed` with `{"step","reason"}` and exits non-zero.

**A product's finishing work**: registered at start with `version.OnFinish(func(ctx, report func(done, total int)) error)`. The shared package runs it in one copy (a lock), writes `odin:finish:<product>` `{"release","state":"running","done","total"}` every 5 seconds, and `done` at the end. A failure is retried with a wait that doubles to 5 minutes, and raises `odin.upgrade.failed`.

**Each service reports its release**: `SET odin:service:<product>:<service>:<copy id> <release> EX 30` every 10 seconds, from `app.Run`.

`GET /odin/v1/install` for a member adds `"upgrade": {"to","step","services":[{"product","service","copies","on_new"}],"finishing":[{"product","state","done","total"}]}` while `upgrading_to` is set.

## 4. Readers of two forms (X.5)

For every line of `forms.txt` whose number is above 1, the product keeps `testdata/forms/<name>/<number>.json` (or `.bin`): a sample written by that form. Two tests per name: the present code reads the sample of N-1 and of N; and with `WriteOld` true, what the code writes equals the form N-1 (compared after parsing). When a form's number rises, the sample of N-2 and the code that read it are deleted in the same release.

## 5. The whole upgrade (X.6)

`e2e/upgrade.sh <from tag> <to tag>` in the workspace: start the stack with the images of `<from>`; load data (users, keys, a provider, names, a ceiling, traces, three spaces with files, a table and a collection); start a load of model calls against the fake provider and of file writes, 10 a second; run the upgrade steps with the images of `<to>`, replacing services one at a time; stop the load. Pass when: no call of the load failed with a status of 500 or above; every proof of the stages passes; every row and file loaded before is read back equal; `odin_install.version` is `<to>`. The result goes to `docs/runs/upgrade-<from>-<to>.txt`.

## 6. Template versions in Muninn (X.7 to X.10)

### 6.1 Steps

`steps` of a version is a JSON list:

```json
[ { "step": "folder", "path": "notes" },
  { "step": "note", "path": "notes/welcome.md", "text": "..." },
  { "step": "table", "path": "data/main.db", "statements": ["CREATE TABLE contacts (...)"] },
  { "step": "sql", "path": "data/main.db", "statements": ["ALTER TABLE contacts ADD COLUMN phone TEXT"], "unless": "SELECT 1 FROM pragma_table_info('contacts') WHERE name = 'phone'" },
  { "step": "collection", "path": "docs", "embed": true },
  { "step": "move", "from": "old", "to": "new" } ]
```

- `unless` (only on `sql`) is one read-only statement; if it returns a row, the step's statements are skipped. It is how an `sql` step is made safe to run twice. A `sql` step without `unless` is refused unless each of its statements is `CREATE ... IF NOT EXISTS`.
- Checked when a version is saved (`400 invalid_request` with `details: {"step","reason"}`): paths by the rules of files; statements parsed by preparing them on an empty in-memory database under the authorizer of `51-muninn-build.md` section 8 with `DROP` and `DELETE` also refused; at most 50 steps and 100 statements.

### 6.2 Running a version on a space (`muninn/internal/space/migrate.go`)

```go
func Migrate(ctx context.Context, s *Space, tpl Template, to int) error   // brings the space from to-1 to to
```

1. The state's `Template.Version` is `to - 1`, else nothing to do (or an error if lower: the caller runs the versions in order).
2. Build the changes: `folder` → a put of `<path>/.keep` if no file is under the path; `note`, `table`, `collection` → a put if no file is at the path; `move` → a move (a folder: one move per file under it) if the old exists and the new is free; `sql` → fetch the newest version of the table file, run `unless`, run the statements in one transaction, a put of the result with `Base` = that version.
3. Add the change `template` with the version. Commit as `muninn`, all in one commit.
4. `409 version_conflict` (the user wrote meanwhile): start again from step 1, at most 5 times.
5. After the commit, rewrite the header's hint.
6. A failure: no commit; the header gets `migration_failed: {"version","reason"}` with a reason of `sql_error`, `timeout`, `too_large`, `conflict` or `internal`; the alert `muninn.template.failed` is raised with `{"template","version"}` (once per version, by a cache mark). A later success clears the mark.

**At opening**: `who.Resolve`, after loading the state of a space for its owner or a writer, compares `Template.Version` with the active version held in memory (the template rows are read every 30 seconds) and calls `Migrate` for each missing version in order. A space marked failed for that version is tried again at most once every 10 minutes.

### 6.3 Routes and the catch-up

| Route | Does |
|---|---|
| `GET /muninn/v1/admin/templates/{id}/versions` | every version with its state and counters |
| `POST .../versions` `{"steps"}` | a new `draft` (one draft at a time) |
| `PATCH .../versions/{n}` `{"steps"}` | a draft only |
| `POST .../versions/{n}/try` `{"space"}` | runs the steps on a copy of that space's state and files in memory, commits nothing, answers the changes it would make or the failure. Needs `muninn.content.read` for a user's space |
| `POST .../versions/{n}/publish` | `draft` → `waiting` if any space is behind the active version, else straight to `active` (and the old one `past`). Refused while another version is `waiting` |
| `POST /muninn/v1/admin/templates/{id}/catch-up` | starts the catch-up without a new version |
| `GET .../versions/{n}/failed?cursor=` | the spaces marked failed: the user's id and the reason |
| `POST .../versions/{n}/retry` | clears the wait of 10 minutes for failed spaces and starts the catch-up |

**The catch-up** (index service, one copy, the lock `muninn:lock:catchup:<template>`): list the prefixes of spaces; for each, read the header's hint; behind → open and `Migrate`, at most `muninn.templates.catchup_per_second`; count `spaces_done` and `spaces_failed` into the version's row every 100 spaces. When a pass ends with no space behind that is not marked failed: a `waiting` version becomes `active` in one `Exec` with the old one becoming `past`. A shared space is migrated at once when its template's version becomes active.

`muninn.templates.catchup_per_second`: number, default 20, 1 to 1000.

## 7. Tasks

### X.1 The installed version and the check at start
- **Files (`odin`):** `pkg/version/*`; `app.Run` calls `CheckStart` before anything else and starts the release report.
- **Tests:** `TestStep_Table` (same minor, next minor, a skipped minor, the major boundary); `TestCheckStart_NPlus2Refuses`; `TestCheckStart_NPlus1Starts`; `TestCheckStart_UpgradingToPasses`; `TestWriteOld_UntilFinish`; `TestFormsFile_MatchesCode`.

### X.1b The build check
- **Files (each product):** `scripts/check-release.sh`, `forms.txt`.
- **Tests:** a test repository made in a temporary folder: a patch tag with a new migration fails; with a changed `forms.txt` fails; a minor tag passes; a changed old migration fails at any tag.

### X.2 The upgrade job
- **Needs:** O.5, X.1.
- **Tests:** `TestCheck_SkippedReleaseRefused_NothingChanged`; `TestBackup_HeaderAndSizeChecked`; `TestBackup_KeepsFive`; each step run twice (integration); `TestWait_TimesOut`; `TestFinish_WaitsForFinishingWork`; `TestFinish_OneExec`; `TestFailedStep_RaisesAlert`; `TestOnFinish_OneCopy_Reports_Retries`.

### X.3, X.4 The runners
- They are the package `migrate` of `01-engineering.md` section 5.6, built in H.0. These cards add: `TestClickHouse_SentTwice_ChangesNothing` (integration); `TestRecordOfNumbers`; `TestMigrationFile_ChangedAfterApplied_Refused` (the runner keeps each file's SHA-256 and stops on a difference).

### X.5 Readers of two forms
- **Read:** section 4. **Done when:** every product has the tests for every line of `forms.txt`. With every number still 1, the task is the test harness and `forms.txt` alone; say so.

### X.6 The whole upgrade
- **Needs:** two tagged releases. It cannot run before the second release exists; until then the script is written and run from a release to itself, and that is said in the report.

### X.7 Template versions, steps, the check
- **Needs:** M.8, M.15. **Tests:** `TestSteps_Validate_<each step>`; `TestSql_DropAndDeleteRefused`; `TestSql_NeedsUnlessOrIfNotExists`; `TestMigrate_Twice_ChangesNothing` (each step); `TestMigrate_OneCommit_AllOrNothing`; `TestTry_CommitsNothing`; `TestStates_OneWaitingOneActive`.

### X.8 Migration when a space is opened
- **Tests:** `TestOpen_BehindSpace_MigratedThenServed`; `TestOpen_EightCopies_OneMigrationCommit` (integration); `TestOpen_TwoVersionsBehind_InOrder`; `TestOpen_UserWroteMeanwhile_Retries`.

### X.9 The catch-up
- **Tests:** `TestCatchUp_10000Spaces_ActiveOnlyWhenAllReachedOrFailed` (integration, with small spaces); `TestCatchUp_RateHeld`; `TestCatchUp_OneCopy`; `TestHint_RewrittenAfterMigration`; `TestSharedSpace_MigratedAtOnce`.

### X.10 Failure
- **Tests:** `TestFailingStep_SpaceUnchangedAndReadable`; `TestFailed_MarkedWithReasonCode_NoUserText`; `TestFailed_AlertOncePerVersion`; `TestFailed_DoesNotHoldBackNextVersion`; `TestCorrectedVersion_BringsUpThroughEachMissing`; `TestRetry`.

### X.11 The console
- In `yggdrasil`, part of the page Templates (`61-yggdrasil-build.md` section 6.5): the versions with their states, the steps of a draft in a form per step, "try", "publish", progress of a waiting version polled every 5 seconds, the list of failed spaces, "bring everyone up to date". Tested against msw in each state.

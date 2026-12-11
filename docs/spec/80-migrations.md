# Odin specification, 80: Migrations

How anything that is stored changes its form: the installation's own tables and records when Odin is upgraded, and each user's data when the owner changes a template.

Decided with the owner on 2026-12-11; section 9 lists what the designer chose alone and the owner may change.

## 1. The one rule

**One step at a time, and nobody is left two steps behind.**

- Forms are numbered 1, 2, 3 ... A change goes from a number to the next, never further.
- Before step N+1 begins, everything that has not reached N is brought to N.
- So at any moment at most two forms exist side by side, N-1 and N, and every piece of code has to understand only its own form and the one before.

The rule holds at both levels: the installation (section 2 to 6) and a user's space (section 7).

Two more rules hold everywhere:

- **Nothing goes back.** There are no reverse migrations. To go back is to restore the backup taken before the step.
- **A step never destroys.** It adds and copies. What is no longer needed is removed by a later step, after nothing reads it.

## 2. The installation's version

A release of Odin has a number `major.minor.patch`. All products of one release carry the same number and are deployed together.

- A **patch** changes no form of anything stored. Patches may be skipped and may be rolled back by deploying the older patch.
- A release that holds any migration (a new file under `migrations/`, a new form number of a record, a message or an object) **must raise the minor number** and start its patch at 0 or later: after 0.1.6 it is 0.2.x, never 0.1.7. So the minor number alone says whether stored forms changed, and from 0.1.6 an installation may go straight to 0.2.3.
- A check in every product's build compares the migrations and form numbers with those of the last tag of the same minor, and fails a patch that adds one.
- A **major** release is a minor step that also drops support the release notes name. It is a step in the sense of section 1 like any minor.

**Upgrades go one release at a time.** From 1.2 the only way up is 1.3 (any patch of it), then 1.4. A major release follows the last minor of the one before: from 1.9 to 2.0. The release notes of a major name that last minor.

The installed version is the row `odin_install.version` in rqlite, published in the cache entry `odin:install`. It has two fields: `version` (the release whose forms are in place) and `upgrading_to` (set while an upgrade runs, else empty).

## 3. How an upgrade runs

The chart does this; `docs/design/03-deployment.md` keeps the list of what the chart must do.

1. **Check.** The upgrade job reads `odin_install.version`. If the new release is not the same minor or the next one, it stops and says which release to install first. Nothing has changed.
2. **Backup.** rqlite is backed up to the object store, and the backup is checked by loading it.
3. **Expand.** The job sets `upgrading_to` and runs the new release's migrations of every product (section 4). They only add: new tables, new columns, new published fields. The old release's services, still running, are not disturbed.
4. **Roll.** The services are replaced by the new release, product by product, a few copies at a time. For some minutes old and new copies serve together.
5. **Finish.** When every copy of every service reports the new release (each writes its release to the cache entry `odin:service:<product>:<service>:<copy>`, life 30 seconds), the job runs the finishing work of the release (section 6), sets `version` to the new release and empties `upgrading_to`.
6. If a step fails, the job stops and raises the alert `odin.upgrade.failed`. Steps 3 to 5 can be run again; each is safe to repeat.

**What every service checks at start:** the installed version is its own release or the one before, or `upgrading_to` is its own. Otherwise it refuses to start and says why. This is what stops a skipped release even when the chart's check is bypassed.

**What follows for code:** a release N reads every form of N-1 and N, and writes the form of N-1 until `version` says N (step 5), then the form of N. A release never contains code for N-2.

## 4. Tables in rqlite

As decided in `docs/design/01-small-data.md` section 2.2, which stays the definition:

- Each product has numbered files, `migrations/0001_...sql`, in its repository. A product touches only its own tables.
- One migration and the record of its number are one transaction.
- The upgrade job runs them, after the backup.
- Expand and contract: a release adds; the removal of what the release before still read comes one release later.
- Moving much data is cut into small pieces, run by the service after it started, not by the job.

## 5. Tables in ClickHouse

The same form: numbered files, `migrations/clickhouse/0001_...sql`, per product, run by the upgrade job, recorded in the table `<database>.schema_migration`.

- Allowed in a migration: a new table, a new column with a default, a new index or view. These are cheap at any size.
- A change that must rewrite rows (a new ordering, a changed type) is done as a new table: the release writes to both, a background task of the product copies the old rows in pieces, reads switch when the copy is complete, and the old table is dropped one release later.
- A migration must be safe to send twice (`IF NOT EXISTS`), because ClickHouse has no transaction around it.

## 6. Records, messages and objects

Everything else that outlives a process carries its form's number.

| Kind | Where the number is | Rule |
|---|---|---|
| A published record in the cache (the catalogue, settings, a key's record) | a field `v` | a release publishes the form of N-1 until the upgrade finishes, then N. A reader accepts both |
| A message on the queue | the envelope's `v` (`00-foundations.md` section 9) | the same. A message older than one release is not read: streams keep messages at most 14 days, and an installation that waited longer between steps 3 and 5 loses nothing it could still use |
| An object in the object store (a commit or a snapshot of Muninn, a media file, a backup) | a first byte or a header field | a reader accepts N-1 and N. A product whose objects change form brings every object to N as its finishing work (step 5), in the background, before the release counts as finished |
| A counter in the cache | none | rebuilt from the truth when its form changes |

**Finishing work.** A product may declare work that must be complete before an upgrade is finished: bringing old objects or rows to the new form. The upgrade job starts it and waits; the product reports its progress; the console shows it. Until it is done, `version` stays at N-1 and the next upgrade is refused. This is the rule of section 1 applied to the installation.

For Muninn the finishing work can be long, because it may touch every space. It follows the same path as section 7: a space is brought to the new form when it is next opened, and the rest in the background at a limited rate.

## 7. A user's data: templates

### 7.1 Versions of a template

A template (`50-muninn.md` section 13) has versions 1, 2, 3 ... Version 1 is what a new space starts with. Each later version is a list of **steps** that bring a space from the version before.

`muninn_template_version` (rqlite): `template_id`, `version`, `steps` (JSON), `state`, `made_by`, `made_at`, `activated_at`, and counters `spaces_done`, `spaces_failed`.

| State | Meaning |
|---|---|
| `draft` | being written; can be tried on a sample space |
| `waiting` | the owner published it, but spaces are still behind the active version. The server is bringing them up |
| `active` | the present version. Spaces reach it when opened |
| `past` | an earlier version; its steps are kept for the record |

At most one version is `waiting` and exactly one is `active`.

### 7.2 Steps

| Step | Does |
|---|---|
| `folder` | makes a folder if absent |
| `note` | writes a note at a path if no file is there |
| `table` | makes a table file at a path, with its statements, if no file is there |
| `sql` | runs statements on an existing table file |
| `collection` | makes an empty collection if absent |
| `move` | gives a file or folder a new path, if the old one exists and the new one is free |

Rules:

1. All steps of one version are one commit of the space, with the author `muninn`. Either all of them hold or none.
2. A step never deletes a file, never overwrites one the user changed, and never removes a row, a column or a table: an `sql` step may hold `CREATE`, `ALTER TABLE ... ADD COLUMN`, `CREATE INDEX`, `INSERT` and `UPDATE`, checked by the same authorizer as `50-muninn.md` section 8. `DROP` and `DELETE` are refused when the version is saved.
3. Every step is written so that running it on a space that already has its result changes nothing.
4. The commit records the template version the space now has. That record, in the space's state, is the truth. The space's header carries the same number as a hint, so that the background work can find spaces that are behind without opening them.
5. The version before a migration is kept like any other version of the files (`50-muninn.md` section 6.4), so a member with the right, or the user, can restore a file.

### 7.3 When a space is migrated

1. **When it is opened.** On the first request to a space after a version became `active`, the service that opens it sees that the space is behind, runs the steps, and then serves the request. Two copies that try at once are settled by the commit: one wins, the other reads again and finds nothing to do.
2. **When the next version is published.** The owner publishes version N+1. It becomes `waiting`. The index service goes through every space whose hint is below N and brings it to N, at the rate `muninn.templates.catchup_per_second` (default 20). When none is left, N+1 becomes `active`, and N becomes `past`.
3. The owner may also start the catch-up by hand at any time ("bring everyone up to date"), without publishing a new version.

The console shows, for the template: the active version, how many spaces have reached it, and for a `waiting` version the progress of the catch-up and an estimate of the time left.

### 7.4 When a migration fails

- The commit is not made, so the space stays whole in its earlier version.
- The space's header is marked `migration_failed` with the version and a reason code (never a text of the user's data), and the alert `muninn.template.failed` is raised once for the version.
- The space still serves. Sections of the safe that need the new version show "not available yet" (`70-draupnir.md` section 12).
- Failed spaces do not hold back the next version: a `waiting` version becomes `active` when every space has either reached N or is marked failed. A failed space is tried again on each later opening, and by "try again" in the console after the owner corrected the steps with a new version.
- A space that is two versions behind because it failed runs the missing versions in order, each as its own commit.

### 7.5 Sections of the safe

Sections (`70-draupnir.md` section 6) are checked against the `active` version of the default template when saved. Because a space is migrated before it is shown, the portal never has to show a section on an older space, except a failed one.

A change that needs both (a new column and its field in a section) is done in this order: publish the template version, wait until it is active, then change the section. The console's page "Safe" offers this as one action that does both in order.

### 7.6 Shared spaces

A shared space has a template too and follows the same steps. It is migrated at once when a version becomes active, because there are few of them.

## 8. Tasks

Each task's full card, with the exact package, job, steps and routes, is in `81-migrations-build.md`.

| # | Task | Where | Done when |
|---|---|---|---|
| X.1 | The installed version, the check at the start of every service | `odin` (shared package) | a service of release N+2 refuses to start on an installation at N; N+1 starts |
| X.1b | The build check that a release with a migration raises the minor number | each product | a patch tag with a new migration file fails the build |
| X.2 | The upgrade job: check, backup, expand, wait for the roll, finishing work, finish | `odin` | each step is safe to run twice; a skipped release is refused before anything changes; a failed step raises the alert |
| X.3 | The runner of rqlite migrations | `odin` (shared package) | as `docs/design/01-small-data.md` section 2.2 |
| X.4 | The runner of ClickHouse migrations | `odin` (shared package) | a migration sent twice changes nothing; the record of numbers is right |
| X.5 | The form number in published records, messages and objects; readers of N-1 and N | each product | a test per record: release N reads what N-1 wrote, and N-1 reads what N writes before the finish |
| X.6 | A test of a whole upgrade: start release N-1 with data, upgrade to N under load, check that no call failed and nothing was lost | `hlidskjalf` | run for every release before it is tagged |
| X.7 | Template versions, steps, the check of statements | `muninn` | a `DROP` is refused; steps run twice change nothing |
| X.8 | Migration when a space is opened | `muninn` | eight copies opening one space at once give one migration commit |
| X.9 | The catch-up, the `waiting` state, the hint in the header | `muninn` | with 10,000 spaces behind, N+1 becomes active only when all reached N or failed; the rate is held |
| X.10 | Failure: the mark, the alert, trying again | `muninn` | a failing step leaves the space unchanged and readable; a corrected version brings it up through each missing version |
| X.11 | The console: versions of a template, progress, failed spaces, "bring everyone up to date" | `yggdrasil` | the page against fake answers in each state |

## 9. Chosen by the designer, open to the owner

1. Patches may be skipped; minor and major releases may not.
2. All products of a release share one number and are deployed together.
3. A service refuses to start on an installation more than one release away.
4. Failed spaces do not hold back the next template version.
5. A template step may update rows but never delete or drop.
6. ClickHouse changes that rewrite rows are done by a second table and a copy.
7. The catch-up rate of 20 spaces a second.

## 10. Later

- A step that removes data, behind an explicit confirmation and a waiting time.
- Trying a template version on a share of users first.

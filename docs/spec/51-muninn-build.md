# Odin specification, 51: Muninn, the build file

`50-muninn.md` says what Muninn is and why. This file says exactly what to build: files, the format of every object, the commit algorithm, the state, each kind of file, every route's request and answer, and the tasks as cards.

Read `00-foundations.md`, `01-engineering.md` and `50-muninn.md` first. Where this file and `50-muninn.md` differ, stop and ask.

## 1. Files

```
muninn/
  cmd/muninn/main.go
  settings.go
  internal/
    app/app.go
    domain/        ids.go, path.go (rules and kinds), commit.go, state.go, ref.go, access.go, template.go
    seal/          object.go (the encrypted object format), spacekey.go (opening and holding space keys)
    space/         store.go (objects of one space), commit.go (the compare-and-swap), load.go (state from snapshot and log),
                   snapshot.go, size.go, create.go
    who/           resolve.go (which space, what the caller may do), record.go (the access record), consent.go
    notes/         parse.go (links, tags, front matter), resolve.go
    sqlbox/        open.go, authorizer.go, limits.go (SQLite under the rules of section 8)
    vec/           collection.go, segment.go, query.go, merge.go
    search/        pieces.go, words.go, meaning.go, hybrid.go
    embed/         client.go (the call to Huginn), queue.go
    rqstore/       shared_space.go, template.go, view.go, access_request.go
    store/         the service `store`: routes.go, spaces.go, files.go, commits.go, changes.go, export.go, refs.go, access.go, admin.go, views.go
    data/          the service `data`: routes.go, sql.go, collections.go, search.go, memory.go
    index/         the service `index`: follow.go, reindex.go, embed.go, snapshot.go, merge.go, retention.go, delete.go
  migrations/0001_init.sql
  openapi.yaml
```

**SQLite inside Muninn.** Tables, collections and the search index need an SQLite binding that offers: the authorizer callback, stopping a statement at a deadline, the full-text module FTS5, and the `sqlite-vec` extension. The first step of task M.8 is a trial of two candidates, `github.com/mattn/go-sqlite3` (needs cgo; with `github.com/asg017/sqlite-vec-go-bindings/cgo`) and `github.com/ncruces/go-sqlite3` (no cgo), against those four needs. The builder writes the result to `docs/measurements.md` and asks the owner before adding the dependency (`99-build-plan.md` section 2). Tasks M.1 to M.7 need no SQLite.

**The work folder.** Decrypted table files and segments are placed in `MUNINN_WORK_DIR`, which the chart makes a memory-backed volume. It is emptied at start. Nothing decrypted is ever written to a disk that outlives the process.

## 2. Tables in rqlite

`STRICT`, with `tenant_id`, `created_at`, `updated_at`, and `version` where changed with `PATCH`.

```sql
CREATE TABLE muninn_shared_space (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, description TEXT NOT NULL DEFAULT '',
  read TEXT NOT NULL DEFAULT '"all_users"', write TEXT NOT NULL DEFAULT '[]', template_id TEXT, created_by TEXT NOT NULL, deleted_at INTEGER) STRICT;
CREATE TABLE muninn_template (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, "for" TEXT NOT NULL CHECK ("for" IN ('user','shared')), is_default INTEGER NOT NULL DEFAULT 0) STRICT;
CREATE UNIQUE INDEX muninn_template_default ON muninn_template ("for") WHERE is_default = 1;
CREATE TABLE muninn_template_version (template_id TEXT NOT NULL, version INTEGER NOT NULL, steps TEXT NOT NULL, state TEXT NOT NULL,
  made_by TEXT NOT NULL, made_at INTEGER NOT NULL, activated_at INTEGER, spaces_done INTEGER NOT NULL DEFAULT 0, spaces_failed INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (template_id, version)) STRICT;
CREATE TABLE muninn_access_request (id TEXT PRIMARY KEY, user TEXT NOT NULL, member TEXT NOT NULL, reason TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('asked','granted','refused','ended')), asked_at INTEGER NOT NULL, answered_at INTEGER, until INTEGER) STRICT;
CREATE INDEX muninn_access_request_user ON muninn_access_request (user, state);
```

`muninn_view` is defined in `70-draupnir.md` section 6.2 and built by task D.9. A template's first version holds the `items` of `50-muninn.md` section 13 as its `steps` (each item is a step that creates); later versions are `80-migrations.md` section 7.

## 3. Objects

### 3.1 Names

Under the space's prefix (`<tenant>/muninn/u/<user id>/` or `<tenant>/muninn/s/<space id>/`):

| Object | Holds |
|---|---|
| `space` | the header, as plain JSON: `{"v":1,"kind":"user" or "shared","owner","made_at","key_sealed","template":{"id","version"},"migration_failed": null}` |
| `log/<number, 12 digits>` | one commit, encrypted |
| `snap/<number, 12 digits>` | the state after that commit, encrypted |
| `v/<file id>/<version>-<8 hex characters>` | the bytes of one version, encrypted. The random ending is there because two writers that start from the same base would otherwise write the same name; the commit records which object is the version |
| `access/<13 digits>-<id>` | one access record, encrypted. The digits are `9999999999999` minus the time in milliseconds, so that a listing is newest first |

### 3.2 The encrypted object (`seal/object.go`)

```
bytes 0..3    "ODM1"
bytes 4..19   salt: 16 random bytes, new for every write
then pieces:  each is AES-256-GCM(key, nonce, plaintext piece, aad), that is the piece's bytes followed by a 16-byte tag
```

- `key = HKDF-SHA-256(secret = space key, salt = the object's salt, info = "odin-muninn-object-v1" || 0x00 || the object's full name)`, 32 bytes.
- A plaintext piece is 1,048,576 bytes; the last one may be shorter, and an empty file is one empty piece.
- `nonce` = 4 zero bytes, then the piece's number (from 0) as 8 bytes, big-endian. This is safe because the key is new for every write (the salt).
- `aad` = the object's full name, `0x00`, the piece's number as 8 bytes, then one byte: 1 for the last piece, 0 otherwise.
- Reading checks every tag. A missing last piece, a moved piece, or an object under another name fails with `errs` code `internal` and the log event `muninn.object.corrupt` (the object's name only).
- Piece `i` starts at byte `20 + i × 1,048,592`, so a byte range of a file is answered by reading only the pieces it needs.

```go
func Encrypt(spaceKey []byte, name string, r io.Reader) io.Reader
func Decrypt(spaceKey []byte, name string, r io.Reader) io.Reader
func DecryptRange(spaceKey []byte, name string, at io.ReaderAt, size int64, from, to int64) (io.Reader, error)
```

`seal/object_test.go` holds fixed vectors (a key, a salt, a name, a plaintext, the expected bytes) for an empty file, one byte, exactly one piece, and one piece plus one byte.

### 3.3 The space key (`seal/spacekey.go`)

Making: 32 bytes from `crypto/rand`, sealed with `sealer.Seal("odin-muninn-spaces", key, aad = the space's prefix)`. Holding: a map of prefix to key with the time it was opened; an entry is dropped after `muninn.keys.hold_seconds`, and the bytes are overwritten with zeros when dropped. At most 10,000 keys are held; the oldest goes first.

### 3.4 A commit

```json
{ "v": 1, "number": 42, "at": "...", "author": "user" | "key:key_..." | "member:usr_..." | "muninn", "writer": "<16 random hex characters>",
  "changes": [
    { "op": "put", "file": "fil_...", "path": "notes/a.md", "kind": "note", "version": 3, "object": "v/fil_.../3-9f2c11aa",
      "size": 1234, "sha256": "...", "media_type": "text/markdown",
      "refs": [ { "how": "link" | "embed" | "stated", "to": "fil_..." } | { "how": "link", "name": "other note", "heading": "Intro" } ],
      "tags": ["x"], "front": { "status": "open" } },
    { "op": "move", "file": "fil_...", "path": "notes/b.md" },
    { "op": "delete", "file": "fil_..." },
    { "op": "restore", "file": "fil_...", "version": 2 },
    { "op": "purge", "file": "fil_..." },
    { "op": "template", "id": "tpl_...", "version": 2 } ] }
```

`purge` and `template` are added by this file to the four changes of `50-muninn.md` section 6.2: `purge` records that a file's versions were removed, `template` records the template version the space has reached (the truth that the header's hint repeats).

## 4. The state and the commit

### 4.1 The state (`domain.State`)

```go
type State struct {
    Head     uint64
    Files    map[string]*File      // by file id
    ByPath   map[string]string     // lower-cased path → file id, for files not deleted
    Template TemplateRef
    Bytes    int64                 // every kept version, the trash included
}
type File struct {
    ID, Path, Kind, MediaType string
    Versions  []Version            // ascending; the newest is the last
    DeletedAt *time.Time           // in the trash
    Refs      []Ref                // of the newest version
    Tags      []string
    Front     map[string]string
}
type Version struct { N int; Object string; Size int64; SHA256 string; At time.Time; Author string; Commit uint64; Removed bool }
func (s *State) Apply(c Commit) error   // the only way a State changes; pure and the same on every copy
```

`Apply`, per change: `put` adds a version (and the file if new; its version must be the file's newest plus one); `move` changes the path; `delete` sets `DeletedAt`; `restore` clears `DeletedAt`, or with a version adds a new version that names the old object; `purge` removes the file; `template` sets `Template`. After the changes, **open references are bound**: for every file put or moved in this commit, every reference in the state that has a `name` and no `to`, and that this file satisfies by the rule of section 7, gets `to` = this file's id. Because binding happens in `Apply`, every copy reaches the same state from the same log.

A snapshot is the state as JSON lines (the first line the head and the template, then one line per file), compressed with gzip, then encrypted. It is written by the index service after every 200 commits.

**Loading** (`space/load.go`): find the newest `snap/` by listing; decode it; list `log/` after its number; apply each. **Bringing up to date**: if `muninn:head:<space>` equals `Head`, nothing; else list `log/` after `Head` and apply. A copy holds the states it serves in memory, least recently used first out, up to `muninn.state.cache_mb` (default 512) in all, and drops one with its key.

### 4.2 Accepting a write (`space/commit.go`)

```go
type Change struct { Op, FileID, Path, Kind, MediaType string; Base int; Body io.Reader; StatedRefs []Ref; Version int }
func (s *Space) Commit(ctx context.Context, author string, changes []Change) (commit uint64, results []Result, err error)
```

1. Bring the state up to date. Check each change against it: the path's rules; for a new file the path is free; `Base` equals the file's newest version (else `409 version_conflict` with `details: {"file","version"}`); the space will not pass its size or its 100,000 files (`413 space_full`); a body is within `muninn.file.max_mb` (`413 file_too_large`).
2. For each `put`: read the body through a hasher into `Encrypt`, upload as `v/<file id>/<base+1>-<random>`. For a note, parse the references, tags and front matter while reading (the body is at most 4 MB for parsing; beyond that only the first 4 MB are parsed).
3. Build the commit with `number = Head + 1` and a new `writer`.
4. Write `log/<number>`:
   - with conditional writes: `PUT` with `If-None-Match: *`. A `412` means another commit has that number;
   - without: take the cache lock `muninn:commit:<space>` (`SET NX PX 10000`), `HEAD` the name, `PUT` if absent, read it back and compare `writer`, release the lock. The lock cannot be taken within 5 seconds: `503 cache_unavailable`.
5. If the number was taken: load that commit, apply it, check step 1 again for the files this write touches. No conflict: go to step 3 (at most 20 rounds, then `503 store_unavailable` with `details.reason = "busy"`). Conflict: delete the objects of step 2 and answer `409 version_conflict`.
6. Apply the commit to the state; `SET muninn:head:<space>`; update `muninn:size:<space>`; publish `odin.muninn.space.changed` with `{"space","commit"}`. A failure of these three does not fail the write: each heals by itself.

A version's bytes that no commit names (a writer died between steps 2 and 4) are removed by the index service: an object under `v/` older than one hour that the state does not name.

## 5. Who may do what (`who`)

```go
type Access struct { Space SpaceRef; Read, Write bool; Record bool; Grant string }   // Record: this opening must be written to the access record first
func Resolve(ctx context.Context, c credential.Caller, ref string, needContent bool) (Access, error)
```

| `ref` | Caller | Result |
|---|---|---|
| `me` | a user's token; a user's own key with `muninn.user`; an installation key with `muninn.user`, `act_for_user` and `odin-user` | that user's space, read and write |
| `usr_...` | the same user, by any of the three ways above | the same |
| `usr_...` | a member | numbers only, unless `needContent`: then `muninn.content.read` is needed, and `muninn.members.access` decides: `never` → `403 content_closed`; `consent` → a live grant, else `403 consent_needed`; `logged` → allowed. Read only, `Record = true` |
| `usr_...` | anyone else | `404 space_not_found` |
| `spc_...` | a user | read if the space's `read` is `all_users` or shares a group; write if `write` shares a group |
| `spc_...` | a member | read with `muninn.shared.read`, write with `muninn.shared.write` |
| `spc_...` | an installation key without a named user | by the scopes `muninn.shared.read`, `muninn.shared.write` |

A space that the caller may not see at all is `404 space_not_found`, never `403`.

**A user's space is made the first time it is resolved for its owner** (`space/create.go`): write `space` with a conditional write (or under the lock); if it already exists, read it. Then commit number 1, authored `muninn`, applies the newest active version of the default user template, with the change `template`. A space whose header exists but has no commit 1 gets it on the next use.

**The access record** (`who/record.go`): `{"member","at","route","file": "fil_..." or null,"query": "sql" | "search" | "collection" | null,"grant": "grt_..." or null}`, written with `Encrypt` before the handler reads any content; if the write fails the answer is `503 store_unavailable`. Then `odin.muninn.content.opened` `{"space","member"}`.

**Consent.** `POST /muninn/v1/spaces/{user}/access/requests` `{"reason"}` (1 to 500 characters) → `201 {"id","state":"asked"}`; one open request per member and user; mail `draupnir/access_request` to the user with `link = <base>/account/access`. `GET /muninn/v1/spaces/me/access/requests` → `{"requests":[{"id","member":{"id","name"},"reason","state","asked_at","until"}]}`; the member's name comes from the token of nobody: it is the member's id only, and the portal shows the id beside the reason (Muninn does not know names). `POST .../requests/{id}/answer` `{"answer":"yes" or "no"}`: yes sets `granted`, `until = now + consent_hours`, and `SET muninn:grant:<user>:<member> <request id>` with that life. `DELETE .../grants/{id}` sets `ended` and deletes the entry. A check reads the cache entry; on a miss it reads the row (`granted` and `until` in the future) and writes the entry again.

`GET /muninn/v1/spaces/me/access?cursor=&limit=` lists `access/` and decrypts each: `{"records":[...],"next_cursor"}`.

## 6. Files

### 6.1 Paths and kinds (`domain/path.go`)

`CheckPath(p string) error` enforces `50-muninn.md` section 7.1 and answers `400 path_invalid` with `details.reason` one of `empty`, `too_long`, `part_too_long`, `dot_part`, `control_character`, `reserved` (begins `.muninn/`, unless the author is `muninn`), `not_utf8`, `case_clash`, `taken`, `inside_collection` (a caller may not write under a `.vec/` folder).

`KindOf(path string, first []byte, given string) string`: `given` if it is one of the five; else by ending: `.md` → `note`; `.db`, `.sqlite` → `table` if the bytes begin `SQLite format 3\0`, else `blob`; `.txt .json .csv .yaml .yml .toml .xml .html .css .js .ts .py .go .rs .java .sh .sql .log` → `text` if the first 8 KB are valid UTF-8 without a zero byte, else `blob`; anything else `blob`. A file under `<name>.vec/` is `vectors`.

### 6.2 Routes of the service `store`

`{file}` in a path is a file id, or `path:` followed by the path, percent-encoded. `File`: `{"id","path","kind","media_type","version","size","sha256","changed_at","changed_by","deleted_at","tags"}`.

| Route | Request | Answer |
|---|---|---|
| `GET /muninn/v1/spaces` | | `{"spaces":[{"id" or "user","kind","name","read","write"}]}`: `me` and the shared spaces the caller may read |
| `GET /muninn/v1/spaces/{space}` | | `{"kind","files","bytes","limit_bytes","head","changed_at","template":{"id","version"}}`; needs no content right |
| `GET .../files?prefix=&kind=&after=&limit=&trash=` | | `{"files":[File],"next_after"}`, ordered by path; `trash=1` lists only the trash |
| `GET .../files/{file}` | `?version=`, `Range` | the bytes; headers `odin-version`, `odin-file-id`, `ETag` (the SHA-256), `Content-Type`. `HEAD` answers the headers alone |
| `GET .../files/{file}/versions` | | `{"versions":[{"version","size","at","author","commit"}]}` |
| `PUT .../files/path:{path}` | the bytes; headers `odin-base` (required), `odin-kind`?, `odin-refs`?, `Content-Type`? | `200` or `201` `{"file": File, "commit": n}` |
| `POST .../files/{file}/move` | `{"path","base"}` | `{"file","commit"}` |
| `DELETE .../files/{file}` | `?purge=true` | `{"commit"}`. Purge: the commit, then every object of the file is deleted before the answer |
| `POST .../files/{file}/restore` | `{}` or `{"version"}` | `{"file","commit"}` |
| `POST .../commits` | multipart: a part `changes` (JSON list of `{"op","path" or "file","base","part"?,"kind"?,"refs"?}`), and one part per body | `{"commit","files":[File]}`; all or nothing |
| `GET .../changes?after=&wait=&limit=` | | `{"commits":[{"number","at","author","changes":[...without object names]}],"head"}`. With `wait` (1 to 60 seconds) and nothing new, the handler checks `muninn:head` every 500 ms until there is |
| `GET .../export` | | `application/x-tar` (gzip), the newest version of every file not in the trash, under its path, `.muninn/` left out; streamed |
| `GET .../refs/{file}/out`, `/in` | | `{"refs":[{"how","file": File or null,"name","heading","broken","hidden"}]}`; `hidden` is true for a target in another space the reader may not see, and then nothing else of it is shown |
| `GET .../refs/open` | | `{"refs":[{"from": File,"name"}]}` |

Every route that answers bytes, a listing with paths, references or a change feed needs content and passes through `who.Resolve(..., needContent = true)`.

### 6.3 Versions, the trash, removal

Done by the index service's retention pass (daily per space, and at once for a purge or a deleted space):

- a version is removed when it is older than `muninn.versions.keep_days` **and** not among the newest `muninn.versions.keep_count` of its file, and is not the newest;
- a file in the trash longer than `muninn.trash.days` is purged;
- removal is a commit (`purge`, or a `put`-less marking written as `{"op":"drop","file","versions":[...]}`), then the deletion of the objects. A snapshot or a log entry that is older than the newest two snapshots is deleted when no kept version was first named by it.

`drop` is the seventh change; `Apply` marks those versions `Removed`.

## 7. Notes and references (`notes`)

`Parse(body []byte) (refs []Ref, tags []string, front map[string]string)`:

- Front matter: the file begins with a line `---`; up to the next `---` line is YAML; top-level keys with a scalar value are kept as text (`front`); `tags` as a list or a comma-separated text adds tags.
- Outside fenced code blocks and inline code: `[[target]]`, `[[target#heading]]`, `[[target|shown]]`, `![[target]]` (how = `embed`), and `[text](target)` where the target has no scheme and does not begin with `#`.
- Tags: `#` followed by letters, digits, `_`, `-`, `/`, with at least one letter, at the start of a line or after white space.

**Binding a target to a file** (`notes/resolve.go`; used at commit time and in `Apply`):

1. The target, with `.md` added if it has no ending, equals a path of the space: that file.
2. Else the target relative to the note's folder equals a path: that file.
3. Else the files whose name without ending equals the target's last part (and whose path ends with the whole target, if the target has folders): one → it; several → the one in the note's own folder, else the one with the fewest path parts, else the first by path.
4. None: the reference stays open, with `name`.

A stated reference (`odin-refs`) is a comma-separated list of `fil_...` or `odin-file://<space>/<file id>[@<version>]`; the writer must be able to read each target, else `400 invalid_request`.

A table file's references: on `put` of a table of at most 16 MB, the store service does not open it; the data service's `exec` and `create` add the values of every column whose name ends in `_ref` (at most 10,000) as stated references of the new version.

## 8. Tables (`sqlbox`, the service `data`)

A table file version is fetched, decrypted into the work folder as `<random>.db`, and kept there for 60 seconds after its last use (a map of (space, file, version) to the path; at most `muninn.sql.cache_mb`, default 1024).

```go
func OpenRead(path string) (*DB, error)     // read-only, immutable
func OpenWrite(path string) (*DB, error)    // on a private copy
func (d *DB) Query(ctx context.Context, sql string, params []any, lim Limits) (cols []string, rows [][]any, truncated bool, err error)
func (d *DB) Exec(ctx context.Context, stmts []Stmt, lim Limits) (changed int64, err error)   // one transaction
```

The authorizer (`400 sql_refused` with `details.reason`):

| Allowed for `Query` | `SELECT`, `READ`, `FUNCTION` (every built-in but `load_extension`, `readfile`, `writefile`, `edit`, `fts3_tokenizer`), `RECURSIVE`; `PRAGMA` only `table_info`, `table_list`, `index_list`, `index_info`, `foreign_key_list`, `user_version` (read) |
|---|---|
| Also for `Exec` | `INSERT`, `UPDATE`, `DELETE`, `CREATE` and `DROP` of tables, indexes, views and triggers, `ALTER TABLE`, `REINDEX`, `ANALYZE`, `PRAGMA user_version = n` |
| Never | `ATTACH`, `DETACH`, `TRANSACTION` and `SAVEPOINT` (the service holds the transaction), virtual tables other than FTS5, any other `PRAGMA` |

Other limits: one statement per `sql` (text after the first statement is `sql_refused`); the deadline cancels the statement (`408 sql_timeout`); rows are counted and their encoded size summed while reading, and the answer says `"truncated": true` at 10,000 rows or 8 MB; loading of extensions is off; the limits of SQLite itself are lowered (attached databases 0, statement length 100 KB, 100 columns in a result).

| Route | Request | Answer |
|---|---|---|
| `POST .../sql/query` | `{"file","sql","params":[...],"version"?}` | `{"columns":[...],"rows":[[...]],"truncated","version"}`. A blob value is `{"$blob": "<base64>"}` |
| `POST .../sql/exec` | `{"file","base","statements":[{"sql","params"}]}` | `{"version","commit","changed"}`. Steps: copy the cached file of `base`; `Exec`; close; the size is within `muninn.table.max_mb` (`413 file_too_large`); `space.Commit` with one `put` (`Base = base`) |
| `GET .../sql/schema?file=&version=` | | `{"tables":[{"name","columns":[{"name","type","notnull","pk","default"}],"indexes":[{"name","unique","columns"}]}],"user_version"}` |
| `POST .../sql/create` | `{"path","statements"?}` | `201 {"file","commit"}` |

Values: JSON numbers, strings, `null`; an integer beyond 2^53 is answered as a string.

## 9. Collections (`vec`)

A collection at `<path>.vec/` is these files of the space, all written by Muninn (author as the caller, kind `vectors`):

| File | Holds |
|---|---|
| `collection.json` | `{"v":1,"id":"col_...","dimension","distance","embed": true or false,"embed_name","made_at"}` |
| `seg-<ULID>.db` | one segment: an SQLite file with `CREATE TABLE item (id TEXT PRIMARY KEY, vector BLOB, text TEXT, tags TEXT NOT NULL DEFAULT '{}', gone INTEGER NOT NULL DEFAULT 0)`. `vector` is the numbers as little-endian 32-bit floats; `gone = 1` with no vector marks a deleted id |

The order of segments is the order of the commits that added them (the state knows). For an id, the newest segment that holds it decides: its row there, or gone.

**Writing items**: validate (`400 dimension_mismatch`; id 1 to 128 characters; text at most 8 KB; tags a flat object of at most 16 keys with text, number or boolean values); with `embed: true`, make vectors first (section 11; `409 embed_unavailable` when the name is unset; when the call fails the items are refused with `503`, since a collection has no "later"); build one segment in the work folder; commit it. The count of live items (kept in memory per collection from its segments) may not pass `muninn.vectors.max_items` (`413 space_full` with `details.reason = "collection"`).

**Deleting items**: by ids → a segment of `gone` rows. By a filter → query the ids that match in every segment, then the same.

**A query** (`vec/query.go`): open each segment (fetched and decrypted into the work folder, kept as in section 8); in each, run the nearest-neighbour statement over its rows with `gone = 0` and the tag filter (`json_extract(tags, '$.<key>') = ?` per key), asking for `k + dead` rows, where `dead` is the number of that segment's ids that a newer segment replaces or deletes; drop those; merge by distance; answer the first `k`: `{"items":[{"id","distance","text","tags"}],"commit"}`. The distance functions are those of `sqlite-vec`, named as its documentation names them on the day of the build; if it offers none for `dot`, that distance is computed in Go over the segment's rows. Segments are searched in parallel, at most 8 at once.

| Route | Request | Answer |
|---|---|---|
| `POST .../collections` | `{"path","embed": true}` or `{"path","dimension","distance"?}` | `201 Collection`: `{"id","path","dimension","distance","embed","items","segments","bytes"}`. With `embed`, the dimension is learned from one call |
| `GET .../collections`, `GET .../collections/{id}` | | found by the `collection.json` files of the state |
| `POST .../collections/{id}/items` | `{"items":[{"id","vector" or "text","text"?,"tags"?}]}` | `{"commit","items": n}` |
| `DELETE .../collections/{id}/items` | `{"ids":[...]}` or `{"filter":{...}}` | `{"commit","deleted": n}` |
| `POST .../collections/{id}/query` | `{"text" or "vector","k","filter"?}` | above |
| `DELETE .../collections/{id}` | | `{"commit"}`: purges every file under the folder |

**Merging** (index service): when a collection has more than 8 segments smaller than half of `segment_items`, or more than a fifth of its rows are dead: write new segments holding the live rows of the chosen ones, in one commit that adds the new and purges the old.

## 10. Search (`search`, the services `index` and `data`)

**Pieces** (`search/pieces.go`): a note is split at headings; a part longer than 2,000 characters is split again at paragraph ends; a text file is cut into windows of 2,000 characters that overlap by 200. Each piece: `{"file","version","seq","heading","text"}`. Only the first 4 MB of a file's text are used.

**The words index** is the space's own table file `.muninn/search.db`:

```sql
CREATE VIRTUAL TABLE piece USING fts5 (text, heading, file UNINDEXED, version UNINDEXED, seq UNINDEXED, path UNINDEXED, kind UNINDEXED, tags UNINDEXED, front UNINDEXED, tokenize = 'unicode61 remove_diacritics 2');
CREATE TABLE done (file TEXT PRIMARY KEY, version INTEGER NOT NULL);
CREATE TABLE pending_embed (file TEXT NOT NULL, version INTEGER NOT NULL, seq INTEGER NOT NULL, PRIMARY KEY (file, seq));
CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);   -- 'commit': the commit the index reflects; 'embed_name', 'dimension'
```

**The meaning index** is the collection `.muninn/search.vec/`; an item's id is `<file id>:<seq>`, its tags `{"file","path","kind"}`.

**Following** (`index/follow.go`): a consumer `muninn-index` on `odin.muninn.space.changed`. Per space, one copy at a time (the lock `muninn:lock:index:<space>`), and no more often than every 5 seconds: load the state; for every note and text file whose newest version differs from `done` (and every file in `done` that is gone or in the trash): delete its pieces, insert the new ones, list them in `pending_embed` when an embedding name is set; set `meta.commit`; write the file back as one commit authored `muninn`. Its own commits are skipped as triggers. `.muninn/search.db` is not subject to `muninn.table.max_mb`. `muninn.index.behind` is raised when a space's index is more than 5 minutes behind its head.

**Embedding** (`index/embed.go`): for spaces with `pending_embed` rows: batches of 64 pieces to Huginn (section 11); write the vectors as items of `.muninn/search.vec/`; delete the rows. A failure leaves the rows; `muninn.embed.behind` is raised when rows are older than 10 minutes.

**The query** (`POST .../search`): words → `SELECT ..., bm25(piece) FROM piece WHERE piece MATCH ?` with the caller's text turned into a safe expression (each word quoted, joined by `AND`; if that finds nothing, by `OR`), filtered by `prefix`, `kinds`, `tags`, 50 rows. Meaning → embed the query text, query the collection for 50. Hybrid → for each piece, `score = Σ 1 / (60 + rank)` over the lists it is in; sort; first `k`. Answer: `{"hits":[{"file","path","version","heading","text","score"}],"commit","meaning": true or false}`. A hit whose file is now gone or in the trash is dropped.

## 11. The embedding client (`embed`)

`POST <ODIN_BASE_URL>/huginn/v1/embeddings` `{"model": <muninn.embed.name>, "input": [...]}` with `Authorization: Bearer <muninn.embed.key>` and `odin-tag-muninn: index` or `collection` or `query`. Time-out 30 seconds. At most 64 inputs and 100,000 characters a call. The dimension of the first answer is written to `meta` and to the collection; a later answer of another length raises `muninn.embed.changed` and is not written. `POST /muninn/v1/admin/reindex` `{"what":"meaning" or "all"}` sets the cache mark `muninn:reindex:<number>`; the index service, on next handling a space whose `meta` holds an older number, empties its meaning index (or both) and builds again.

## 12. The memory verbs (the service `data`)

An item is the note `memory/<YYYY>/<MM>/<item id>.md`:

```
---
id: mem_...
at: 2026-12-11T10:00:00Z
author: key:key_...        (or user, set by Muninn)
kind: fact
subject: ...
tags: [a, b]
source: ...
expires: ...
---
<the text>
```

| Route | Request | Answer |
|---|---|---|
| `POST .../memory` | `{"text","kind"?,"subject"?,"tags"?,"source"?,"expires"?}`; text 1 to 16,000 characters; `kind` 1 to 32 of `a-z0-9_` (default `fact`) | `201 Item`: `{"id","at","author","kind","subject","tags","source","expires","text","version"}` |
| `POST .../memory/recall` | `{"q","k"?,"kinds"?,"subject"?,"tags"?,"since"?}` | `{"items":[Item with "score"],"commit","meaning"}`: the search of section 10 with `prefix = "memory/"`, filtered on the stored front matter, expired items dropped, equal scores newest first. One item is answered once even if several of its pieces hit |
| `GET .../memory/{id}`, `PATCH .../memory/{id}` | `{"text"?,"kind"?,"subject"?,"tags"?,"expires"?,"base"}` | `Item`; `id`, `at` and `author` never change |
| `DELETE .../memory/{id}` | | `204`: a purge |
| `GET .../memory?kind=&subject=&after=&limit=` | | `{"items":[Item without "text"],"next_after"}`, from the state's `Front`, newest first |

The path of an id is found through the state (`Front["id"]`), not by a search.

## 13. Shared spaces, templates, the panel

| Route | Request | Answer |
|---|---|---|
| `GET /muninn/v1/admin/spaces?cursor=&limit=&sort=` | | `{"spaces":[{"user","files","bytes","changed_at"}]}`, from the cache entries `muninn:size:<space>`, which the index service refreshes for every space once a day by listing the prefixes |
| `GET`, `POST`, `PATCH`, `DELETE /muninn/v1/admin/shared[/{id}]` | `{"name","description"?,"read","write","template_id"?}` | the row. Making one creates the space (as section 5, with the template). `DELETE` sets `deleted_at`, removes `space`, publishes `odin.muninn.space.deleted` |
| `GET`, `POST`, `PATCH`, `DELETE /muninn/v1/admin/templates[/{id}]` | `{"name","for","is_default"?,"items":[{"path","note"} | {"path","table":[statements]} | {"path","collection":{"embed" or "dimension"}} | {"path","folder": true}]}` | the template with its versions. `POST` makes version 1 from `items`, active at once. A template in use by a space cannot be deleted (`409 in_use`) |

A folder is kept as an empty file `<path>/.keep`.

Each service copy keeps the rows of `muninn_shared_space` in memory, read every 30 seconds, so that shared spaces work while rqlite has no leader.

**A deleted user** (`odin.heimdall.user.deleted`): the store service deletes `space` (so nothing can be opened), the head and size entries, the grants and the requests; publishes `odin.muninn.space.deleted`. The index service then deletes every object of the prefix and reports the count.

## 14. Tasks

Each card follows `01-engineering.md` section 9. Cards that list only tests follow the full form: the files are those of section 1 named after the sections under "Read", and "Do" is to build those sections in the order written.

### M.1 Skeleton and tables
- **Needs:** H.0, O.1, O.3, O.4.
- **Tests:** `TestMigrate_TwiceIsSame`; `TestSettings_MatchSpec`; `TestWorkDir_EmptiedAtStart`.

### M.2 The space key and the encrypted object
- **Read:** `50-muninn.md` section 6.1; this file sections 3.1 to 3.3.
- **Tests:** `TestVectors_<empty|oneByte|onePiece|onePiecePlusOne>`; `TestRoundTrip_Random` (sizes 0 to 5 MiB); `TestMovedPiece_Refused`; `TestDroppedLastPiece_Refused`; `TestRenamedObject_Refused`; `TestTwoWritesSameName_DifferentKeys`; `TestRange_ReadsOnlyNeededPieces`; `TestSpaceKey_AADIsPrefix`; `TestSpaceKey_DroppedAfterHold_Zeroed`; `TestWithoutSpaceObject_NothingOpens` (integration); `TestNoPathInAnyObjectName` (integration: after mixed writes, every object name matches the patterns of 3.1).
- **Stop if:** a key or a plaintext would reach a log, an event, a cache entry or a lasting disk.

### M.3 Commits, the state, snapshots
- **Needs:** M.2. Before it: the installer's test of conditional writes (O.4) has been run and its result recorded.
- **Read:** `50-muninn.md` sections 6.2, 6.3; this file sections 3.4, 4.
- **Tests:** `TestApply_<each op>`; `TestApply_SameLogSameState` (two orders of loading); `TestProperty_EightWriters` (integration: every accepted commit has its own number; two writes from one base give exactly one conflict; writes to different files never conflict; the final state equals a replay of the log); the same with `conditional_writes = false`; `TestLoser_RemovesOnlyItsOwnObject`; `TestSnapshot_LoadEqualsReplay`; `TestUpToDate_HeadHintAvoidsListing`; `TestOrphanVersionObject_RemovedAfterAnHour`; `TestCommit_Max100Changes`; `TestIdempotencyKey_SameCommit`.

### M.4 The file routes, versions, the trash, limits
- **Needs:** M.3, M.6 (`who.Resolve` for the owner's own space is enough to start; build M.6's first row first).
- **Read:** `50-muninn.md` sections 6.4, 6.5, 7.1, 7.2; this file section 6.
- **Tests:** one per route; `TestPath_<each reason>`; `TestKindOf_Table`; `TestGet_Range`; `TestGet_OldVersion`; `TestPut_WrongBase_409`; `TestPurge_LeavesNoObject` (integration); `TestRestore_FromTrash_AndOldVersion`; `TestRetention_KeepDaysAndCount`; `TestTrash_PurgedAfterDays`; `TestSpaceFull_413`; `TestFileTooLarge_413`; `TestMultiCommit_AllOrNothing`.

### M.5 The change feed and the export
- **Tests:** `TestFollowChanges_SameTreeAfter1000Commits` (integration); `TestChanges_Wait_ReturnsOnNewCommit`; `TestChanges_NoObjectNames`; `TestExport_TarHoldsNewestVersions_NoTrash_NoMuninnFolder`.

### M.6 Who may do what, the access record, consent
- **Read:** `50-muninn.md` section 5; this file section 5.
- **Tests:** a table test with one case per row of section 5; `TestKeyWithoutUser_ReachesNoUserSpace`; `TestNotVisible_404`; `TestRecord_WrittenBeforeContent`; `TestRecord_WriteFails_NoContent`; `TestMembersAccess_<logged|consent|never>`; `TestConsent_GrantOnlyForThatMember_Expires_EndedEarly`; `TestConsent_SurvivesEmptiedCache`; `TestMemberNeverWrites`; `TestFirstUse_MakesSpaceOnce_UnderRace` (integration).

### M.7 Notes and references
- **Read:** `50-muninn.md` sections 7.3, 7.4; this file section 7.
- **Tests:** `TestParse_<each link form>`; `TestParse_IgnoresCode`; `TestParse_TagsAndFrontMatter`; `TestBind_<each rule>`; `TestVault_LinksAndBacklinks` (the folder `testdata/vault/` and the hand-written `expected.json`); `TestOpenRef_BoundWhenFileAppears`; `TestMove_KeepsReferences`; `TestDeletedTarget_Broken`; `TestCrossSpaceRef_HiddenFromReaderWithoutRight`.
- **Not exercised:** the fixture is checked against the rules of section 7, not against a running Obsidian. Say so in the report.

### M.8 Tables
- **Needs:** M.4. First step: the trial of section 1 and the owner's answer.
- **Read:** `50-muninn.md` section 8; this file section 8.
- **Tests:** `TestAuthorizer_<each refused thing>`; `TestQuery_Timeout_408`; `TestQuery_Truncated`; `TestQuery_OneStatementOnly`; `TestExec_OneTransaction_RollsBackOnError`; `TestExec_OldBase_409`; `TestExec_TooLarge_413`; `TestSchema`; `TestRefColumns_BecomeReferences`; `TestWorkFile_GoneAfterUse`.

### M.9 Collections of vectors
- **Needs:** M.8.
- **Tests:** `TestItems_ReplaceAndDelete_NotReturned`; `TestQuery_EqualsPlainSearch` (2,000 random items over 5 segments with replacements and deletions, each distance; the answer equals a search in Go over the live items); `TestFilter_Tags`; `TestDimensionMismatch`; `TestMaxItems`; `TestCallerCannotWriteInsideCollection`.

### M.10 The index service: merging, snapshots, retention, deleted spaces
- **Tests:** `TestMerge_AnswersUnchanged`; `TestSnapshot_Every200Commits`; `TestOldLogAndSnapshots_Removed_WhenNothingKeptNeedsThem`; `TestDeletedUser_PrefixEmpty` (integration); `TestOneCopyPerSpace`.

### M.11 A measurement of collections
- **Do:** build collections of 10,000, 50,000, 100,000 and 200,000 random items at 768 and 1,536 dimensions; measure the time of 100 queries (median and the slowest tenth), the memory of the data service, and the bytes stored; write them to `docs/measurements.md`; propose values for `segment_items` and `max_items`; tell the owner.
- **Done when:** the numbers are in the file. Nothing is changed in the defaults without the owner.

### M.12 The embedding calls
- **Needs:** G.6 (a running Huginn with the fake provider, integration).
- **Tests:** `TestNameUnset_EverythingElseWorks`; `TestRefused_DelaysDoesNotFailWrite`; `TestTagSent`; `TestDimensionChange_RaisesAlert_NotWritten`; `TestBatch_Max64`.

### M.13 Search
- **Tests:** `TestPieces_NoteByHeadings`, `TestPieces_TextWindows`; `TestWords_Finds`; `TestMeaning_Finds` (with a fake embedding that maps prepared texts to prepared vectors); `TestHybrid_ReciprocalRank`; `TestNoEmbedName_WordsOnly_SaysSo`; `TestDeletedFile_NotFoundAfterCatchUp`; `TestAnswerNamesCommit`; `TestQueryText_CannotBreakMatchSyntax`; `TestIndexCommit_DoesNotTriggerItself`; `TestIndexSize_On10000Notes` (integration; the time of one update and the file's size go to `docs/measurements.md` and to the owner).

### M.14 The memory verbs
- **Tests:** `TestRemember_NoteAtItsPath`; `TestAuthor_SetByMuninn`; `TestRecall_Filters_ExpiredDropped_NewestFirstAmongEquals`; `TestRecall_OneItemOnce`; `TestPatch_NewVersion`; `TestForget_LeavesNoVersion`.

### M.15 Templates
- **Tests:** `TestNewSpace_StartsFromNewestActiveDefault`; `TestItems_<note|table|collection|folder>`; `TestTemplateChange_RecordedInCommit`; `TestTemplateInUse_CannotBeDeleted`.

### M.16 Shared spaces
- **Tests:** `TestShared_UsersByGroups`; `TestShared_MembersByRole`; `TestShared_KeysByScope`; `TestShared_WorksWhileRqliteHasNoLeader` (integration); `TestShared_Delete`; `TestGroupDeleted_LeavesLists`.

### M.17 The failure table
- **Do:** one integration test per row of `50-muninn.md` section 18.

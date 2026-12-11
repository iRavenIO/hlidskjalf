# Odin specification, 50: Muninn

Muninn keeps data: for each user a space of files that only that user's key opens, and shared spaces that belong to the installation. A file can be a note, a table, a set of vectors or anything else. On top of the files it offers search and a small memory for agents.

It rests on `00-foundations.md`. Decided with the owner on 2026-12-11; section 20 lists what the designer chose alone and the owner may change.

The exact object formats, the commit algorithm, the state, requests, answers and task cards are in `51-muninn-build.md`. A builder reads both.

## 1. Goal and limits

Muninn does:

- give every user a **space**: a tree of folders and files, encrypted with a key of that space;
- give the installation **shared spaces**, the same in every way except who may read and write;
- keep versions of every file, and accept a change only if it was made from the newest version;
- understand three kinds of file beyond plain bytes: Markdown notes as Obsidian writes them, SQLite files as tables, and collections of vectors;
- keep references between files and answer "what refers to this";
- search a space by words and by meaning;
- offer agents three verbs on top of the files: remember, recall, forget;
- record every time a member of the panel opens a user's content, and show the user that record.

Muninn does not:

- hide data from the server. The server can open a space; this is not end-to-end encryption;
- keep any table of files in a database. Everything about a space is in the object store, under that space;
- call a chat model, extract facts or link things by itself. The one model it calls is the embedding model;
- decide what is true. It records who wrote each thing and nothing more;
- serve a table that thousands write at once (section 19).

## 2. Words

| Word | Meaning |
|---|---|
| Space | one tree of files with one key. A **user space** belongs to one user; a **shared space** to the installation |
| File | a path in a space, with a kind and a chain of versions |
| Version | one stored state of a file, numbered 1, 2, 3 ...; never changed once written |
| Commit | one accepted change to a space, numbered in order; it may touch several files |
| Reference | "this file points at that file" |
| Collection | a set of vectors with their texts and tags |
| Memory item | a note an agent or a user asked Muninn to remember |

## 3. Services

One program, `muninn`, with three run modes.

| Service | Run as | Duty | Load |
|---|---|---|---|
| store | `muninn store` | spaces, files, versions, commits, references, the change feed | every read and write of a file |
| data | `muninn data` | queries on tables, collections of vectors, search, the memory verbs | by use |
| index | `muninn index` | off the caller's path: the search index, embeddings, snapshots, merging, removal of old versions and of deleted spaces | follows the writes |

| Path prefix | Service |
|---|---|
| `/muninn/v1/spaces`, `/muninn/v1/views`, `/muninn/v1/spaces/{space}/files`, `.../commits`, `.../changes`, `.../refs`, `.../access`, `/muninn/v1/admin/` | store |
| `/muninn/v1/spaces/{space}/sql`, `.../collections`, `.../search`, `.../memory` | data |

In a path, `{space}` is `me` (the caller's own user space), a user's id (that user's space) or a shared space's id.

## 4. Ids

`spc` shared space, `fil` file, `cmt` commit (shown as its number), `col` collection, `mem` memory item, `tpl` template, `grt` grant. A user space has no id of its own: it is named by its user's id.

## 5. Who may do what

### 5.1 Callers

| Caller | Reaches |
|---|---|
| A signed-in user, or a user's own key with the scope `muninn.user` | the user's own space, whole; shared spaces as section 5.3 says |
| An installation key with `muninn.user` and `act_for_user`, naming a user with `odin-user` | that user's space, whole. This is how an agent on the customer's server works |
| An installation key with `muninn.shared.read` or `muninn.shared.write` | shared spaces |
| A member of the panel | numbers of every space; shared spaces by role; a user's content only as section 5.2 says |

No key reaches a user's space without naming the user. There is no route that reads across users' spaces.

### 5.2 Members and a user's content

The setting `muninn.members.access` is `logged` (default), `consent` or `never`.

| Value | A member with `muninn.content.read` may |
|---|---|
| `logged` | open a user's space. Each opening is recorded (section 5.4) |
| `consent` | ask (`POST /muninn/v1/spaces/{user}/access/requests`, with a reason). The user answers in the portal; a yes is a grant for `muninn.members.consent_hours` (default 24, at most 168) for that member only. Each opening is recorded |
| `never` | nothing. Only numbers |

By default only the role `owner` holds `muninn.content.read`. A member never writes into a user's space.

### 5.3 Shared spaces

`muninn_shared_space` (rqlite): `id`, `name` (unique), `description`, `read` (`all_users`, or a list of group ids), `write` (a list of group ids, may be empty), `template_id`, `created_by`.

Users read and write by their groups. Members: every role reads; `owner`, `admin` and `developer` write. Keys by scope.

### 5.4 The access record

Every opening of a user's content by a member writes one small object under that space, `access/<time>-<id>`: the member's id, the time, the route, the file or query touched (ids only), and for `consent` the grant. It is written before the content is answered; if it cannot be written the content is not answered.

A user answers requests with `GET /muninn/v1/spaces/me/access/requests`, `POST .../{id}/answer` (`yes` or `no`) and ends a grant early with `DELETE /muninn/v1/spaces/me/access/grants/{id}`.

`GET /muninn/v1/spaces/me/access` shows a user their record, newest first. The portal shows it. The record is removed only with the space. Each opening is also the event `odin.muninn.content.opened` (ids only).

## 6. How a space is stored

Everything of a space is under one prefix of the object store: `<tenant>/muninn/u/<user id>/` or `<tenant>/muninn/s/<space id>/`.

| Object | Holds |
|---|---|
| `space` | the header: kind, owner, the time of making, the template and the template version the space has reached (a hint; the truth is in the commits), a mark if a migration failed, and the **space key** sealed by the key service |
| `log/<number, 12 digits>` | one commit |
| `snap/<number>` | the state of the space after that commit: the tree as compressed JSON lines |
| `v/<file id>/<version>-<random>` | the bytes of one version of one file. The random ending keeps two writers that start from one base from writing the same name |
| `access/...` | section 5.4 |

### 6.1 Encryption

1. When a space is made, the store service asks the key service for 32 random bytes sealed under the transit key `odin-muninn-spaces`, with the space's prefix as the context. The sealed bytes go into `space`; that is the space key.
2. To work on a space, a service asks the key service to open the space key and holds it in memory for at most `muninn.keys.hold_seconds` (default 300).
3. Every other object of the space is encrypted with a key derived from the space key, the object's name and a random salt kept at the object's start (HKDF-SHA-256), with AES-256-GCM in pieces of 1 MiB, each piece bound to its number and to the object's name, so that pieces cannot be moved, dropped or put under another name unseen.
4. Names in the store are ids and numbers. A file's path is inside the encrypted commits and snapshots, never in an object's name.
5. Removing the object `space` makes the rest unreadable. A space is deleted by removing `space` first and the other objects after.
6. If the key service is down, a space that no copy holds open cannot be opened: `503 key_service_unavailable`.

Because the server encrypts, the bytes of a file pass through Muninn. A caller never gets an address of the object store.

### 6.2 Commits

A commit is the only way a space changes. Its body:

- `number`, `at`, `author` (`user`, `key:<id>` with the user it acted for, `member:<id>`, or `muninn` for the index service's own writes);
- a list of changes, each one of: **put** (file id, path, kind, version, size, SHA-256, media type, the references found in it), **move** (file id, new path), **delete** (file id), **restore** (file id, version).

**Accepting a write** (the compare-and-swap):

1. The caller sends the change with `base`: the version of the file it started from (0 for a new file), or for a commit of several files, a base for each.
2. The service writes the new version's bytes as `v/<file id>/<base + 1>-<random>`; the commit records that name.
3. It reads the space's state, checks that every file's newest version is still its `base`, and writes the commit as `log/<last + 1>` **only if no object of that name exists**.
4. If the object exists, another commit won. The service reads it and tries step 3 again: a commit that touched other files is no conflict. If one touched the same file, the answer is `409 version_conflict` with the file's present version, and the bytes of step 2 are removed. The caller then takes the new version, applies its change and sends again.

"Only if no object of that name exists" is the conditional write of the S3 protocol (`If-None-Match: *`). An object store without it is served by a lock in the cache instead, `muninn:commit:<space>`, held for the length of step 3; the setting `muninn.store.conditional_writes` says which, and the installer's test of the object store sets it. With the lock, an emptied cache during a commit can let two commits take one number; the store service detects a second writer by a marker inside the commit and refuses the later one on its next read.

A commit holds at most 100 changes. A write repeated with the same `Idempotency-Key` answers the first commit.

### 6.3 Reading the state

The state of a space (which paths exist, each file's id, kind, newest version, size, references) is the newest snapshot plus the commits after it. A service copy keeps the state of spaces it serves in memory, for `muninn.keys.hold_seconds`, and brings it up to date by listing `log/` after the number it has. The cache entry `muninn:head:<space>` holds the newest commit number as a hint, so that a copy that is up to date lists nothing.

The index service writes a new snapshot after every 200 commits. Old snapshots and the commits before the newest two snapshots are kept while any version they name is kept.

### 6.4 Versions and removal

- Every version is kept for `muninn.versions.keep_days` (default 90) and at least the newest `muninn.versions.keep_count` (default 20) of each file, whichever keeps more.
- A deleted file is in the trash for `muninn.trash.days` (default 30) and can be restored; after that its versions are removed.
- `DELETE .../files/{id}?purge=true` removes a file and all its versions at once. It is the user's "forget this now".
- A user who is deleted (`odin.heimdall.user.deleted`) loses the space: `space` at once, the rest by the index service.

### 6.5 Limits

| Setting | Default | Limits |
|---|---|---|
| `muninn.space.max_mb` (a user space) | 1024 | 1 to 1048576 |
| `muninn.shared.max_mb` (a shared space) | 10240 | |
| `muninn.file.max_mb` | 256 | 1 to 5120 |
| files in a space | 100,000 | fixed |

Versions and the trash count toward a space's size. A full space answers `413 space_full`.

## 7. Files

### 7.1 Kinds

| Kind | Is | Muninn also does |
|---|---|---|
| `note` | Markdown (`.md`), with or without a front matter block | reads links and tags; indexes the text |
| `table` | an SQLite file (`.db`, `.sqlite`) | answers queries; applies changes (section 8) |
| `vectors` | a collection (section 9) | nearest-neighbour search |
| `text` | any other text (`.txt`, `.json`, `.csv`, `.yaml`, code) | indexes the text |
| `blob` | anything else | keeps it |

The kind is set from the path's ending and the first bytes when the file is made, and can be given by the caller.

Paths: parts of 1 to 255 bytes of UTF-8 separated by `/`, at most 1024 bytes, no part `.` or `..`, no control characters. Paths that begin with `.muninn/` are Muninn's own and cannot be written by a caller. Two paths that differ only by case are refused, so that a space can be copied to any file system.

### 7.2 Routes

| Route | Does |
|---|---|
| `GET /muninn/v1/spaces` | the spaces the caller may reach |
| `GET /muninn/v1/spaces/{space}` | numbers: files, bytes, the newest commit; for a caller who may not read content, only these |
| `GET .../files?prefix=&kind=&after=` | a listing: path, id, kind, version, size, changed at, changed by |
| `GET .../files/{id or path}` | the newest bytes, with the header `odin-version`; `?version=n` for an older one; byte ranges are honoured |
| `GET .../files/{id}/versions` | the versions: number, size, at, author |
| `PUT .../files/{path}` | writes a file. Header `odin-base: <version>` (0 to create). Answers the new version and the commit's number |
| `POST .../files/{id}/move` | a new path |
| `DELETE .../files/{id}` | to the trash; `?purge=true` |
| `POST .../files/{id}/restore` | from the trash, or `{"version": n}` to make an older version the newest |
| `POST .../commits` | several changes at once, all or nothing: for each, the path, the base, and the bytes as a part of a multipart body |
| `GET .../changes?after=<commit>` | the commits after a number, without bytes. With `?wait=30` it holds the answer until there is one. This is how a program keeps a local copy in step |
| `GET .../export` | the whole space as one archive, newest versions, as a stream |

### 7.3 Notes

A note is what Obsidian writes, and a space's notes copied to a folder open in Obsidian as they are:

- links `[[name]]`, `[[folder/name]]`, `[[name#heading]]`, `[[name|shown text]]`, and embeds `![[name]]`;
- ordinary Markdown links to a path of the same space;
- tags `#tag` and the `tags` of the front matter;
- the front matter (YAML between `---` lines) is kept as written; its keys can be used as filters in search.

A link by name alone points at the file with that name nearest in the tree, as Obsidian resolves it. A link that points at nothing is kept as an open reference and resolves when such a file appears.

### 7.4 References

A reference is found by Muninn in a note (section 7.3), or stated by the caller for any file with the header `odin-refs` (a list of file ids, or `odin-file://<space>/<file id>[@<version>]` for a file of another space the writer may read).

| Route | Answers |
|---|---|
| `GET .../refs/{id}/out` | what this file points at |
| `GET .../refs/{id}/in` | what points at this file |
| `GET .../refs/open` | links that point at nothing |

Moving a file does not break references: they hold ids. A reference to a deleted file stays, marked as broken. A reference into another space is checked for the reader at the time of reading; a reader who may not see the target sees only that a reference exists.

## 8. Tables

A table file is an ordinary SQLite file. A caller can take it whole and send it back whole (section 7.2), or ask Muninn to work on it:

| Route | Does |
|---|---|
| `POST .../sql/query` | `{"file", "sql", "params", "version"?}`: runs one read-only statement on that version and answers columns and rows |
| `POST .../sql/exec` | `{"file", "base", "statements": [{"sql", "params"}]}`: applies the statements in one transaction to a copy of version `base`, and commits the result as the next version. `409 version_conflict` if `base` is not the newest |
| `GET .../sql/schema?file=` | the tables, columns and indexes |
| `POST .../sql/create` | makes an empty table file at a path, optionally with statements to run |

Rules for every statement: only that file is reachable (no `ATTACH`, no loading of extensions, no access to the file system); a query runs at most `muninn.sql.query_ms` (default 2000) and answers at most 10,000 rows or 8 MB; `exec` takes at most 100 statements and `muninn.sql.exec_ms` (default 10000). These are enforced with SQLite's own authorizer and progress handler.

A table file is at most `muninn.table.max_mb` (default 64). Each `exec` stores the file again as a new version, so a table is for thousands of rows, not for a stream of writes. A table's structure version is the file's own `user_version`; bringing it up to date is the application's `exec`.

Rows of a table are not indexed for search. A table can hold references: a column whose name ends in `_ref` and whose values are file ids is read as references of that file.

## 9. Collections of vectors

A collection is a folder `<path>.vec/` that Muninn manages: a small description (the dimension, the distance `cosine`, `dot` or `l2`, the embedding name if Muninn makes the vectors) and **segments**. A segment is an SQLite file with the `sqlite-vec` extension holding at most `muninn.vectors.segment_items` (default 5000) items; it is never changed once written.

An item: `id` (the caller's, at most 128 characters), `vector`, `text` (optional, at most 8 KB), `tags` (a flat JSON object, at most 16 keys).

| Route | Does |
|---|---|
| `POST .../collections` | makes one: `path`, and either `embed: true` (Muninn makes vectors from texts with the installation's embedding name) or `dimension` (the caller brings vectors) |
| `GET .../collections`, `GET .../collections/{id}` | the list; one, with its numbers |
| `POST .../collections/{id}/items` | 1 to 500 items; an item with a known id replaces the old one. Written as one new segment in one commit |
| `DELETE .../collections/{id}/items` | by ids, or by a filter on tags |
| `POST .../collections/{id}/query` | `{"text" or "vector", "k" (at most 100), "filter"}`: the nearest items with their distance, text and tags. `filter` is equality on tags, all of which must hold |
| `DELETE .../collections/{id}` | the whole collection |

How it works: a deleted or replaced item is marked in a later segment; a query searches every segment and merges; the index service merges small segments and drops marked items. The data service keeps the segments of a collection it serves on its own disk, encrypted as they came, and opens them in memory.

Size: a vector of 1536 numbers takes about 6 KB, so 100,000 items are about 600 MB. A collection is refused beyond `muninn.vectors.max_items` (default 200,000). Task M.11 measures the real speed and sets the defaults.

Making vectors: section 11.

## 10. Search

`POST /muninn/v1/spaces/{space}/search`: `{"q", "k" (at most 50), "prefix"?, "kinds"?, "tags"?, "mode": "hybrid" | "words" | "meaning"}`.

Answer: for each hit the file's id, path and version, the piece of text that matched (a heading's section of a note, or a window of a text file), and a score.

- **Words**: an index of the texts of notes and text files, kept by the index service as Muninn's own file `.muninn/search.db` (SQLite's full-text index), in the same space, encrypted like any file.
- **Meaning**: Muninn's own collection `.muninn/search.vec/`, one vector per piece of text. Only when the installation has an embedding name (section 11).
- **Hybrid** (default): both lists merged by reciprocal rank. Without an embedding name it is words alone, and the answer says so (`"meaning": false`).

The index follows the commits and may be a few seconds behind; the answer carries the commit number it reflects. A file larger than 4 MB of text is indexed up to that size. Pictures, sound and other blobs are not searched.

Search runs inside one space. There is no search across users.

## 11. The embedding model

Muninn calls one kind of model, through Huginn's public door `/huginn/v1/embeddings`, like any program:

- `muninn.embed.name`: the name to call. Unset means no search by meaning and no `embed: true` collections; everything else works.
- `muninn.embed.key`: an installation key with `huginn.call`, as a secret setting. Its ceiling in Huginn is the budget of all embedding. Each call carries the tag `muninn`.
- The dimension is learned from the first answer and kept in each collection. If the name later answers another dimension, the alert `muninn.embed.changed` is raised and the owner starts a rebuild (`POST /muninn/v1/admin/reindex`), which runs space by space as each is next used.
- If the ceiling is reached or the call fails, writes are still accepted; the pieces wait and are embedded later (the alert `muninn.embed.behind`).

The text sent to the embedding model is the user's content. It goes only to the provider the owner chose for that name.

## 12. The memory verbs

Built after everything above works (tasks M.14 and M.15). They are a convenience for agents; all they do is read and write files of the same space, in a layout that is fixed and documented, so that the user sees every memory as a note.

**Layout:** `memory/<year>/<month>/<item id>.md`. Front matter: `id`, `at`, `author` (set by Muninn from the caller, never from the body), `kind` (a free word the caller chooses: `fact`, `preference`, `event`, `instruction` ...), `subject` (optional), `tags`, `source` (optional: a trace id, a file id), `expires` (optional). The body is the text.

| Route | Does |
|---|---|
| `POST .../memory` | remember: `{"text", "kind"?, "subject"?, "tags"?, "source"?, "expires"?}`. Writes one note. Answers its id |
| `POST .../memory/recall` | `{"q", "k", "kinds"?, "subject"?, "tags"?, "since"?}`: the search of section 10 inside `memory/`, newest first among equals, without expired items |
| `GET .../memory/{id}`, `PATCH .../memory/{id}` | one item; a change is a new version of its note |
| `DELETE .../memory/{id}` | forget: removes the note and all its versions at once |
| `GET .../memory?kind=&subject=&after=` | a listing |

Nothing is merged, summarised or judged by Muninn. An application that wants that reads items, calls a model itself through Huginn, and writes the result back as another item.

## 13. Templates

A template says what a new space starts with. `muninn_template` (rqlite): `id`, `name`, `for` (`user` or `shared`), `items` (a list of: a path with a note's text; a path with a table's statements; a path of an empty collection; an empty folder), `is_default`.

- A user's space is made the first time it is used, from the default user template. The built-in default is empty.
- A template has versions. A later version is a list of steps that bring an existing space up from the version before. When and how a space is brought up, and what happens when that fails, is `80-migrations.md` section 7: a space is migrated when it is next opened, and before a further version becomes active the server brings up every space that is still behind.
- Panel routes: `GET`, `POST`, `PATCH`, `DELETE /muninn/v1/admin/templates[/{id}]`.

How the portal shows a space built from a template (the "safe") is in `70-draupnir.md`. Its sections are the table `muninn_view` (rqlite), defined there in section 6.2, with the routes `GET /muninn/v1/views` (a signed-in user: the enabled sections visible to them) and `GET`, `POST`, `PATCH`, `DELETE /muninn/v1/admin/views[/{id}]` (`muninn.spaces.read`, `muninn.config.write`). A section that names a table or a column the default template does not have is refused.

## 14. Panel routes and permissions

| Route | Permission |
|---|---|
| `GET /muninn/v1/admin/spaces` (users' spaces by size and last change; numbers only) | `muninn.spaces.read` |
| `GET`, `POST`, `PATCH`, `DELETE /muninn/v1/admin/shared[/{id}]` | `muninn.spaces.read`, `muninn.shared.manage` |
| templates (section 13) | `muninn.spaces.read`, `muninn.config.write` |
| `POST /muninn/v1/admin/reindex` | `muninn.config.write` |
| the routes of sections 7 to 12 on a shared space | `muninn.shared.read`, `muninn.shared.write` |
| the read routes of sections 7 to 12 on a user's space | `muninn.content.read`, under section 5.2 |

| Permission | owner | admin | developer | reader |
|---|---|---|---|---|
| `muninn.spaces.read`, `muninn.shared.read` | yes | yes | yes | yes |
| `muninn.shared.write` | yes | yes | yes | no |
| `muninn.shared.manage`, `muninn.config.write` | yes | yes | no | no |
| `muninn.content.read` | yes | no | no | no |

Key scopes: `muninn.user`, `muninn.shared.read`, `muninn.shared.write`. A user's own key may hold `muninn.user`.

## 15. Data outside the spaces

- **rqlite:** `muninn_shared_space`, `muninn_template`, `muninn_template_version`, `muninn_view`, `muninn_access_request` (`id`, `user`, `member`, `reason`, `state`, `asked_at`, `answered_at`, `until`).
- **Cache:** `muninn:head:<space>` (the newest commit), `muninn:commit:<space>` (the lock of section 6.2), `muninn:grant:<user>:<member>` (a consent, with its life), `muninn:size:<space>` (bytes and files, rebuilt from the state when missing), `muninn:embed:queue` positions.
- **ClickHouse:** none. Muninn does not use the trace store.

## 16. The queue

Published (ids and numbers only, never a path, a name or a text): `odin.muninn.settings.declared`; `odin.muninn.space.created`, `.deleted`; `odin.muninn.space.changed` (the space and the commit number; this wakes the index service and any listener of `changes`); `odin.muninn.content.opened`; `odin.muninn.access.requested`, `.answered`; `odin.muninn.alert.raised`, `.cleared` (keys: `muninn.embed.behind`, `muninn.embed.changed`, `muninn.index.behind`, `muninn.space.full`, `muninn.template.failed`).

Listened to: `odin.odin.setting.changed`; `odin.heimdall.user.deleted` (the space goes); `odin.heimdall.group.deleted` (the group leaves the lists of shared spaces).

Mail: an access request sends the user the template `access_request` through `odin.cmd.mail.send`.

## 17. Settings

Besides those of sections 6.5, 8 and 9:

| Name | Type | Default | Limits |
|---|---|---|---|
| `muninn.members.access` | text | `logged` | `logged`, `consent`, `never` |
| `muninn.members.consent_hours` | number | 24 | 1 to 168 |
| `muninn.keys.hold_seconds` | number | 300 | 30 to 3600 |
| `muninn.state.cache_mb` | number | 512 | 64 to 65536 |
| `muninn.sql.cache_mb` | number | 1024 | 64 to 65536 |
| `muninn.versions.keep_days` | number | 90 | 1 to 3650 |
| `muninn.versions.keep_count` | number | 20 | 1 to 1000 |
| `muninn.trash.days` | number | 30 | 0 to 365 |
| `muninn.embed.name` | text | unset | a name of Huginn |
| `muninn.embed.key` | secret | unset | |
| `muninn.store.conditional_writes` | bool | set by the installer's test | |
| `muninn.templates.catchup_per_second` | number | 20 | 1 to 1000 |

## 18. Failure and error codes

| If | Then |
|---|---|
| The object store is down | `503 store_unavailable` on everything |
| The key service is down | spaces already held open go on until their hold ends; others answer `503 key_service_unavailable` |
| The cache is emptied | consents are read again from rqlite; sizes are rebuilt; with the lock of section 6.2 in use, writes wait until the cache answers |
| The queue is down | writes are accepted; the index follows by listing when it returns |
| The index service is behind | search answers with an older commit number; the alert `muninn.index.behind` after 5 minutes |
| The embedding name is unset, refused or at its ceiling | section 11 |
| rqlite has no leader | users' spaces work; shared spaces work with the lists a copy already holds; nothing of section 14 can be changed |

| Code | Status | Meaning |
|---|---|---|
| `version_conflict` | 409 | `details`: the file and its present version |
| `space_not_found`, `file_not_found` | 404 | also for what the caller may not see |
| `space_full` | 413 | |
| `file_too_large` | 413 | |
| `path_invalid` | 400 | `details.reason` |
| `sql_refused` | 400 | a statement outside the rules of section 8; `details.reason` |
| `sql_timeout` | 408 | |
| `dimension_mismatch` | 400 | a vector of the wrong length |
| `embed_unavailable` | 409 | the action needs the embedding name |
| `consent_needed` | 403 | section 5.2 |
| `content_closed` | 403 | `muninn.members.access` is `never` |
| `key_service_unavailable`, `store_unavailable` | 503 | `90-errors.md` |

## 19. Tasks

All in the repository `muninn`. Each task's full card is in `51-muninn-build.md` section 14; this table is the summary.

| # | Task | Read | Done when |
|---|---|---|---|
| M.1 | The skeleton, three run modes, the tables of rqlite | 3, 15 | migrations run twice change nothing |
| M.2 | The space key and the encryption of objects | 6.1 | test vectors for the piece format; a moved, dropped or renamed piece is refused; without `space` nothing opens; no path appears in any object's name |
| M.3 | Commits, the state, snapshots | 6.2, 6.3 | a property test: with 8 copies writing at once, every accepted commit has its own number, two writes from one base give exactly one `version_conflict`, and writes to different files never conflict; the same test passes with the lock in place of conditional writes |
| M.4 | The file routes, versions, the trash, limits | 6.4, 6.5, 7.1, 7.2 | each route is tested; a purge leaves no object of the file; a full space refuses |
| M.5 | The change feed and the export | 7.2 | a program that follows `changes` ends with the same tree as the space after 1,000 mixed commits |
| M.6 | Who may do what, the access record, consent | 5 | a key without a named user reaches no user's space; an opening that cannot be recorded is refused; each value of `muninn.members.access` behaves as its row |
| M.7 | Notes and references | 7.3, 7.4 | a folder of notes written by Obsidian gives the same links and backlinks as Obsidian shows; a moved file keeps its references |
| M.8 | Tables | 8 | each forbidden statement is refused; a query that runs too long is stopped; `exec` from an old base conflicts |
| M.9 | Collections of vectors | 9 | items replaced and deleted are not returned; a query equals a plain search over all items on a test set |
| M.10 | The index service: merging segments, snapshots, old versions, deleted spaces | 6.3, 6.4, 9 | after a merge the answers are unchanged; a deleted user's prefix is empty |
| M.11 | A measurement of collections | 9 | query time and memory for 10,000, 50,000, 100,000 and 200,000 items at 768 and 1536 dimensions, written to `docs/measurements.md`, with the defaults set from them |
| M.12 | The embedding calls | 11 | with the name unset everything else works; a refused call delays and does not fail a write; the tag is sent |
| M.13 | Search | 10 | words, meaning and hybrid each find prepared cases; a deleted file is not found after the index catches up; the answer names its commit |
| M.14 | The memory verbs | 12 | a remembered item is a note at its path; forget leaves no version; `author` cannot be set by the caller |
| M.15 | Templates | 13 | a new space starts with the newest active version of the default template; later versions are tasks X.7 to X.10 of `80-migrations.md` |
| M.16 | Shared spaces | 5.3, 14 | reading and writing follow the groups and the roles |
| M.17 | The failure table | 18 | each row is reproduced in a test |

Stop and ask the owner if a task would put a path, a name or a text of a user outside that user's space (a log, an event, a cache entry, an object's name), let a member read without a record, or need a table of files in a database.

## 20. Chosen by the designer, open to the owner

1. Nothing about a space is in a database: the commits and snapshots in the object store are the truth. This is what lets Muninn hold any number of users.
2. One key per space, sealed by one transit key of the key service, instead of one transit key per user.
3. File bytes pass through Muninn, because it is Muninn that encrypts.
4. The compare-and-swap rests on the object store's conditional write, with a cache lock where the store has none. Whether RustFS honours the conditional write has not been tested; the installer's test decides.
5. A collection is made of segments, not one file, because one file of a large collection would be stored again on every write.
6. A table file is stored again on every `exec`, and is limited to 64 MB.
7. The memory items are plain notes, and Muninn never merges or judges them.
8. Embedding is paid from one key's ceiling, not from each user's.
9. Members never write into a user's space, and only the owner reads by default.
10. The defaults of sizes, versions and times.

## 21. Later

- A separate product for large shared tables with many writers at once.
- A table file changed by pages instead of stored whole.
- An approximate index for collections beyond a few hundred thousand items.
- Sharing a file or a folder between two users.
- Search inside pictures, sound and PDF files.
- End-to-end encryption for chosen folders.

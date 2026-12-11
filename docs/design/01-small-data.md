# Odin, 01: where data lives

Decided with the owner on 2026-12-11.

## 1. Four kinds of data, four stores

| Data | Size and shape | Store |
|---|---|---|
| Users, devices, members, keys, settings, providers, model names, prices, policies | small; written rarely, read on every call | rqlite (section 2) |
| Sessions, sign-in codes, ceiling counters, rate limits | small; written very often | the cache |
| Usage records of each call, the record of events, traces | large; only ever added to | ClickHouse |
| Each user's own files | large | the object store (RustFS) |

The queue between services is NATS with JetStream. The cache is Valkey in cluster mode; an installation's own Redis also works.

No call to a model reads or writes rqlite on its way. The gateway reads from memory and the cache.

## 2. The small data: rqlite

rqlite keeps one SQLite database on several nodes. One node is the leader and takes every write. A write is confirmed when most nodes have it in their log. Any node answers a read.

The shape Odin uses:

- **Three nodes, and each can become the leader.** The leader writes; the other two serve reads.
- **All in memory.** Each node's data directory is a memory volume.
- **A node that comes back empty** rejoins by itself and takes the data from the leader.
- **The leader backs up the whole database to the object store every minute.**
- **If all three stop at once,** the newest backup is loaded. Writes of the last minute are lost. To make this rare, an installation should put the three nodes on three machines; that is set by the chart's values.

### 2.1 What a service must do

- Send every write so that sending it twice does no harm. In the test below, a few writes that the client saw fail had in fact been stored.
- Choose the kind of read: the fast one, which may be a few milliseconds behind, or the one confirmed by the leader.
- Speak to rqlite over its HTTP interface. That interface is never shown to a client: whoever reaches it can run any SQL.
- Keep the memory limit of a rqlite pod several times the size of the data, with an alert. A full memory volume stops the node.

### 2.2 Migrations

- Each service keeps numbered SQL files inside its own program, and one table that records which have run.
- One migration and the record of its number are sent as one transaction. Either all of it is stored on every node, or none. A second runner that sends the same migration is refused on the repeated number.
- A job in the chart runs the migrations before a new version starts. It takes a backup first. To go back is to load that backup; there are no reverse migrations.
- Old and new pods run together for a moment during an update. So a change is made in two releases: add first, remove in the next.
- A migration is one entry of the log. Moving much data is cut into small pieces.
- ClickHouse has its own numbered files and its own record. A user's file in Muninn carries its structure version inside it (`00-overview.md`, section 5).

## 3. The measurements

Run on 2026-12-11 on one Mac (Apple silicon), rqlite 10.9.1, three nodes on the same machine, a table shaped like `keys` with five columns. The numbers show behaviour and order of size. They are not the ceiling of a cluster.

| Case | Nodes on disk | Nodes in memory |
|---|---|---|
| Write, one row per request, 1 client | 40 per second | 658 per second |
| Write, one row per request, 32 clients | 120 per second | 2,403 per second |
| The same, sent to a node that is not the leader | 111 per second | 2,328 per second |
| Write, 100 rows in one transaction | 3,900 rows per second | 26,000 rows per second |
| Write, queued (answered before it is stored) | 2,770 per second | 8,771 per second |
| Read by key, fast, from a node that is not the leader | 24,900 per second | 27,500 per second |
| Read by key, the strictest kind | 393 per second | 3,994 per second |

Losing the leader under load:

| | On disk | In memory |
|---|---|---|
| Time with no confirmed write | 2.6 s | 2.5 s |
| Confirmed writes | 1,786 | 29,738 |
| Confirmed writes lost | 0 | 0 |
| Stored although the client saw an error | 3 | 2 |

In memory, the killed leader was started again with the same identity and an empty directory. It rejoined with no manual step and held all 141,740 rows.

Backup: a full copy of 112,000 rows (13 MB) was taken from the leader in 0.05 s and passed SQLite's integrity check. With all three nodes stopped, loading it into a new node took 0.24 s and all 112,000 rows were there.

In a first run, a memory volume of 1 GiB shared by five nodes filled up and the nodes stopped. A node used up to 250 MB for 112,000 small rows, because its log and snapshots sit in the same place.

### 3.1 Not exercised

- rqlite's own automatic backup to an object store. The backup was taken over HTTP into a local file.
- Linux, and nodes on separate machines.
- A database larger than 140,000 rows.

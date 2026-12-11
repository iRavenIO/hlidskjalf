# Odin, 03: deployment

The chart lives in a repository of its own, `asgard`. It is not written yet: the chart and everything about deployment are set aside for now. This file keeps what is already decided, so that the chart starts from it.

## 1. For development

`dev/compose.yaml` starts the outside systems a service needs on a developer's machine. It deploys nothing and is never used for an installation: every port is bound to `127.0.0.1` and every password in it is a fixed development value.

| Command | Does |
|---|---|
| `dev/up.sh` | starts everything, prepares it (the transit keys, the cluster slots of the cache, the bucket), then runs the check |
| `dev/check.sh` | tests every system from the machine; one line per test; status 1 if any failed |
| `dev/down.sh` | stops; the volumes stay. `dev/down.sh -v` deletes the data |

`dev/stack.env` holds the same addresses as boot settings, for a service or a test to load.

| System | Image | Address on the developer's machine |
|---|---|---|
| rqlite, three nodes in memory | `rqlite/rqlite:10.9.1` | `http://127.0.0.1:4001`, `:4011`, `:4021` |
| Key service (OpenBao, development mode, token in `dev/keyservice.token`) | `openbao/openbao:2.7.3` | `http://127.0.0.1:8200` |
| Cache (Valkey, one node in cluster mode with every slot) | `valkey/valkey:9-alpine` | `127.0.0.1:6379` |
| Queue (NATS with JetStream) | `nats:2.12-alpine` | `127.0.0.1:4222`, monitoring `http://127.0.0.1:8222` |
| Object store (S3), bucket `odin-dev` | `rustfs/rustfs:latest` | `http://127.0.0.1:9000` |
| Trace store (ClickHouse), databases `odin`, `huginn`, `saga` | `clickhouse/clickhouse-server:25.8` | HTTP `http://127.0.0.1:8123`, native `127.0.0.1:19000` |
| Mail catcher | `axllent/mailpit:latest` | SMTP `127.0.0.1:1025`, pages and API `http://127.0.0.1:8025` |

What a builder must know:

- **rqlite** nodes advertise their container names (`rqlite1:4001`), which the machine cannot reach. A client is given the three addresses above and never follows an address a node reports. A write sent to a follower is passed on to the leader by rqlite itself.
- **The cache** is in cluster mode so that a script whose keys are in two slots fails here as it would in production. It announces `127.0.0.1:6379`, so a cluster client on the machine works; a client inside another container would not.
- **The object store** honours conditional writes (`If-None-Match: *` on an existing name answers 412), so `muninn.store.conditional_writes` is true on this stack. `rustfs:latest` is not a pinned version; if the check starts to fail after a pull, look there first.
- **The key service** is a development server: its keys are lost when its container is removed, and with them everything sealed. `dev/down.sh -v` followed by `dev/up.sh` gives a clean start.

Exercised on 2026-12-11, on macOS with Docker 29.10 and Compose 5.8: `dev/up.sh` from nothing, again after `dev/down.sh`, and again while running; all 21 tests of `dev/check.sh` passed each time. They cover: a leader and three reachable rqlite nodes, a write on node 2 read on node 3; every transit key, a value sealed and opened, another key refused; the cache's cluster state, slots, a script over two slots refused and over one slot accepted; the queue and JetStream; the object store's put, get, conditional write, byte range and delete; ClickHouse insert, replacing of a repeat and token search, and its native port; a mail sent by SMTP and found. One rqlite node was stopped and a write on another still succeeded.

Not exercised: Linux; a queue client publishing and consuming (only the monitoring page was asked); the stack under load; any Odin service against it, because none exists yet.

## 2. What the chart must do, when it is written

1. One chart deploys everything.
2. Each service is its own Deployment with its own number of copies, set by a value.
3. rqlite: three nodes, each able to become the leader, each on a memory volume whose limit is several times the size of the data, with an alert before it fills (`01-small-data.md`, section 2).
4. The leader's backup to the object store every minute, and the loading of the newest backup when all three nodes start empty.
5. A job that runs each service's migrations before a new version starts, after taking a backup (`01-small-data.md`, section 2.2). Its full duty, and the rule that upgrades go one release at a time, are in `docs/spec/80-migrations.md` section 3.
6. Which machines the pods run on is set by values. The chart has no opinion; an installation with three machines should put the three rqlite nodes apart.
7. Only what a service needs in order to start is set by the chart: the base address and the addresses of rqlite, the cache, the queue and the key service. Every other setting comes from Odin.
8. No autoscaler in the chart. The number of copies is a value the installation's owner sets.
9. The bundled key service (OpenBao): its data on a persistent volume, its automatic unseal from a secret the chart keeps, a daily copy of its data to the object store, and a service account and policy per service (`docs/spec/20-odin.md`, section 4). The installer may instead be pointed at the customer's own key service.
10. An address inside the installation, never exposed by the entry, on which each front end serves its mail templates (`docs/spec/20-odin.md`, section 10.2).

## 3. Open

Where the chart lives is open question 6 (`02-open-questions.md`).

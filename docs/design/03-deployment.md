# Odin, 03: deployment

The chart is not designed yet. It is written when the first services are ready to be deployed. This file keeps what is already decided, so that the chart starts from it.

## 1. For development

`dev/compose.yaml` starts the outside systems a service needs on a developer's machine: three rqlite nodes in memory, the key service, the cache, the queue, the object store, the trace store, and a mail catcher. It deploys nothing and is never used for an installation.

| System | Address on the developer's machine |
|---|---|
| rqlite | `http://127.0.0.1:4001`, `:4011`, `:4021` |
| Key service (OpenBao, development mode) | `http://127.0.0.1:8200` |
| Cache | `127.0.0.1:6379` |
| Queue (NATS) | `127.0.0.1:4222` |
| Object store (S3) | `http://127.0.0.1:9000` |
| Trace store (ClickHouse, HTTP) | `http://127.0.0.1:8123` |
| Mail catcher | SMTP `127.0.0.1:1025`, pages `http://127.0.0.1:8025` |

Not exercised: the file was written and its syntax checked. No container was started from it.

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

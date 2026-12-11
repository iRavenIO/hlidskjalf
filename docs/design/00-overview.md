# Odin, 00: overview

Decided with the owner on 2026-12-11. This file states what was decided. What is still open is in `02-open-questions.md`.

## 1. Goal

Odin is a platform for one tenant. It gives an application:

- sign-in and registration for its users, members with roles for its panel, and keys for its programs;
- a gateway to language models, with a policy per model that picks the provider at call time, and a ceiling on spending;
- traces of every call, with search, dashboards and evaluations;
- for each user, a private store of files that only that user's key can open.

Odin is built to take very heavy traffic: every service can run in many copies, and each scales by its own load.

Everything in Odin is open source under the Apache License 2.0.

## 2. What Odin is not

- Odin does not serve many tenants. A later, closed product (iRaven) will manage many Odin tenants. Odin's design must not block that, and does nothing else for it now.
- Payments by a tenant's users are not in this version.
- iRaven v0 is a source to take code from. It is not kept, copied whole or depended on.

## 3. Products and services

| Product | Repository | Services | Duty |
|---|---|---|---|
| Heimdall | `heimdall` | auth | registration, sign-in, tokens, devices, sessions |
| | | members | the panel's members, their roles (`owner`, `admin`, `developer`, `reader`), invitations |
| | | keys | keys for programs and what each may do |
| Odin | `odin` | config | the settings of every service, the outside resources, switching a product on or off |
| | | events | the record of what happened, calls to the tenant's server, alerts |
| | | mail | sending mail |
| Huginn | `huginn` | gateway | the hot path: takes a call, picks a provider by the model's policy, moves to the next provider on failure, streams the answer. Holds no database |
| | | catalog | providers and their sealed keys, model names, prices, the policy of each model |
| | | meter | usage, ceilings, the reservation made before a call |
| | | jobs | calls that run later or in batches, and uploads for models |
| Saga | `saga` | trace-ingest | takes traces from the gateway and from the OpenTelemetry door |
| | | trace-query | history, search, dashboards, scores, share links |
| | | evals | datasets, experiments, judges, prompts and the playground |
| Muninn | `muninn` | memory | each user's own files, encrypted with that user's key |

Two user interfaces, each with its own backend:

| Name | Repository | For whom |
|---|---|---|
| Yggdrasil | `yggdrasil` | the people who run the installation: the console |
| Draupnir | `draupnir` | the tenant's users: sign-in, registration, and their own store, built from templates the tenant can change |

Client libraries (SDKs) matter and come after the services' routes are fixed.

## 4. Rules between services

1. **One duty each.** A service owns one domain and its own tables.
2. **No calls between services.** A service checks the signature of Heimdall's token with Heimdall's public keys. It does not ask Heimdall.
3. **Changes travel on the queue.** When something happens that another service must know (a user is deleted, a setting changes), the owner of the fact publishes it.
4. **The reservation stays.** Every call that can cost is reserved against a ceiling before it runs. The gateway does this with counters in the cache, not by calling the meter.
5. **Settings come from Odin.** A changed setting reaches every service without a restart. Only what a service needs in order to start (addresses, the sealing key) is in a Kubernetes Secret.
6. **Shared infrastructure, separate data.** Services share the database cluster, the object store, the trace store, the queue and the cache, and each keeps to its own part.

## 5. Muninn

- Each user has a space in the object store, encrypted with a key that belongs to that user and is kept in an internal vault.
- The space holds files of any common kind: Markdown notes as Obsidian writes them, SQLite files, and whatever the tenant's application stores.
- Every file has versions and can refer to other files.
- To change a file, a client takes it with its version, changes it and sends it back. The change is accepted only if the stored version is still the one the client took. Otherwise the client takes the new version and tries again.
- A file's structure version is inside the file. It is brought up to date when the file is next opened.

## 6. Deployment

One Helm chart deploys everything. Each service is its own Deployment with its own number of copies. Which machines the pods run on is a matter for each installation, set by values.

## 7. Names

| Name | In the myth | Here |
|---|---|---|
| Odin | the god who owns the two ravens | the core and the whole platform |
| Hlidskjalf | Odin's seat, from which he sees everything | the workspace |
| Heimdall | the watchman of the bridge | sign-in |
| Huginn | the raven "thought" | models |
| Muninn | the raven "memory" | each user's data |
| Saga | the goddess of history | traces |
| Yggdrasil | the tree that joins the worlds | the console |
| Draupnir | Odin's ring that multiplies itself | the user's portal |

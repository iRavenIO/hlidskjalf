# Hlidskjalf

The workspace of Odin: a platform for one tenant that gives an application sign-in, a model gateway, traces, and each user's own encrypted data.

This repository holds the design, the shared rules and the compose file for development. The code lives in eleven other repositories, cloned side by side into this folder.

| Folder | Repository | What it is |
|---|---|---|
| `odin/` | `iRavenIO/odin` | settings, events and mail; the shared library |
| `heimdall/` | `iRavenIO/heimdall` | sign-in, members and keys |
| `huginn/` | `iRavenIO/huginn` | the model gateway, catalogue, meter and jobs |
| `saga/` | `iRavenIO/saga` | traces and evaluations |
| `muninn/` | `iRavenIO/muninn` | each user's own encrypted data |
| `yggdrasil/` | `iRavenIO/yggdrasil` | the console |
| `draupnir/` | `iRavenIO/draupnir` | the user's portal |
| `odin-js/` | `iRavenIO/odin-js` | the client library for TypeScript |
| `odin-python/` | `iRavenIO/odin-python` | the client library for Python |
| `odin-swift/` | `iRavenIO/odin-swift` | the client library for Swift |
| `asgard/` | `iRavenIO/asgard` | the chart that installs Odin; not written yet |

## Start

```console
./bootstrap.sh
```

## Build

[docs/BUILD-PROMPT.md](docs/BUILD-PROMPT.md) is the prompt for the agent that builds every task of the plan.

## Read

1. [docs/design/00-overview.md](docs/design/00-overview.md): the goal, the services, the rules between them.
2. [docs/design/01-small-data.md](docs/design/01-small-data.md): where data lives, and the measurements behind the choice.
3. [docs/design/02-open-questions.md](docs/design/02-open-questions.md): what is not decided yet.
4. [docs/design/03-deployment.md](docs/design/03-deployment.md): the development compose file, and what the chart must do when it is written.
5. [docs/spec/00-foundations.md](docs/spec/00-foundations.md): the rules every product follows.
6. [docs/spec/01-engineering.md](docs/spec/01-engineering.md): tools, libraries, the layout of a repository, the shared packages and the form of a task.
7. [docs/spec/10-heimdall.md](docs/spec/10-heimdall.md): sign-in, members and keys.
8. [docs/spec/11-heimdall-build.md](docs/spec/11-heimdall-build.md): Heimdall's tables, routes and task cards in full.
9. [docs/spec/20-odin.md](docs/spec/20-odin.md): the key service, settings, the installer, events, webhooks, alerts and mail.
10. [docs/spec/21-odin-build.md](docs/spec/21-odin-build.md): Odin's tables, routes, background work and task cards in full.
11. [docs/spec/30-huginn.md](docs/spec/30-huginn.md): the model gateway, policies, ceilings, rules, guards, the response cache and usage.
12. [docs/spec/31-huginn-build.md](docs/spec/31-huginn-build.md): Huginn's tables, drivers, scripts, algorithms and task cards in full.
13. [docs/spec/40-saga.md](docs/spec/40-saga.md): traces, media, search, scores, prompts, datasets, experiments, judges and dashboards.
14. [docs/spec/41-saga-build.md](docs/spec/41-saga-build.md): Saga's tables, capture, reading, evaluation and task cards in full.
15. [docs/spec/50-muninn.md](docs/spec/50-muninn.md): each user's encrypted space of files, tables and vectors, shared spaces, search and the memory verbs.
16. [docs/spec/51-muninn-build.md](docs/spec/51-muninn-build.md): Muninn's object formats, commit algorithm, routes and task cards in full.
17. [docs/spec/60-yggdrasil.md](docs/spec/60-yggdrasil.md): the console, its pages, and the design system both front ends share.
18. [docs/spec/61-yggdrasil-build.md](docs/spec/61-yggdrasil-build.md): the console's files, tokens, plumbing, pages and task cards in full.
19. [docs/spec/70-draupnir.md](docs/spec/70-draupnir.md): the portal: signing in, the account, and the safe built from sections.
20. [docs/spec/71-draupnir-build.md](docs/spec/71-draupnir-build.md): the portal's pages, the safe's sections and task cards in full.
21. [docs/spec/80-migrations.md](docs/spec/80-migrations.md): how stored forms change, for the installation and for each user's data.
22. [docs/spec/81-migrations-build.md](docs/spec/81-migrations-build.md): the version package, the upgrade job, template versions and their task cards in full.
23. [docs/spec/85-sdk.md](docs/spec/85-sdk.md): the client libraries in TypeScript, Python and Swift.
24. [docs/spec/86-sdk-build.md](docs/spec/86-sdk-build.md): the libraries' layout, generators, shared scenarios and task cards in full.
25. [docs/spec/90-errors.md](docs/spec/90-errors.md): every error code.
26. [docs/spec/99-build-plan.md](docs/spec/99-build-plan.md): the order of the tasks, the proof each stage owes, and when to ask the owner.

## Licence

Apache License 2.0. See [LICENSE](LICENSE).

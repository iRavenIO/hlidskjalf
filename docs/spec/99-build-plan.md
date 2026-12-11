# Odin specification, 99: The build plan

The order in which the tasks of the specifications are built, what each stage must prove before the next begins, and when to stop and ask the owner.

The tasks themselves are defined at the end of each specification. This file only orders them. Task letters: `H` Heimdall, `O` Odin, `G` Huginn, `S` Saga, `M` Muninn, `Y` Yggdrasil, `D` Draupnir, `X` migrations, `K` client libraries.

## 1. Rules for whoever builds

1. Read `AGENTS.md` and `00-foundations.md` first, then the specification of the task, then the sections the task names under "Read".
2. One task is one commit in the repository the task names: the code, its tests, and the lines of the product's `openapi.yaml` it makes true. Push after each.
3. A task is done when its "Done when" is true and was run. Say what was run and what was not. Never claim a test that did not run.
4. The tests every service owes (`00-foundations.md` section 13) are part of every task that adds a route, a write or a consumer.
5. If the code and a specification disagree, or two specifications disagree, stop and ask. Do not choose. When the owner has answered, the specification is corrected in the same commit as the code.
6. Build nothing a specification lists under "Later".
7. A product never imports another product's code. Shared code lives in the repository `odin` under `pkg/`, and only there.
8. Keep `docs/progress.md` in the workspace: one line per finished task, with its commit.
9. No tag and no deployment without the owner's word.

### 1.1 Who does what

| Who | Model | Does |
|---|---|---|
| Builder | a mid-size model at medium effort | one task card: the code and its tests. Runs the card's tests once, with the output sent to a file under `docs/runs/<task>.txt` in the workspace, and reports |
| Reviewer | the cheapest model | reads the card, the commit's diff and the run file. Checks: every test the card names exists and is in the run file as passed; nothing under "Stop if" happened; no file outside the card's "Files" changed without a reason in the report; the rules of `01-engineering.md` section 4. Answers `pass`, or a list of what is missing. It has no time limit and it does not run the tests again |
| Lead | the session the owner talks to | orders the tasks, answers a builder's question from the specifications or takes it to the owner, and runs each stage's proof |

- **A test is run once.** The builder runs a task's tests; nobody runs them again to check the builder. The run file is the evidence. A reviewer who doubts the file says so; the lead then asks the builder to run again, and that is the only case of a second run.
- The proofs of the stages (section 4) are different tests from the tasks' own. The lead runs them once at the end of a stage, earlier proofs included, because they show that the parts work together.
- A task that fails review goes back to the same builder with the reviewer's list. After two returns the lead reads it and decides.

## 2. Stop and ask the owner

Besides the "stop" line of each specification's tasks:

- before the first task, the questions of section 3;
- at the end of every stage, with the stage's proof shown (section 4);
- before adding a dependency that is not named in a specification;
- before any change to a specification's contract with another product (a route, a published record, a message, a permission);
- when a measurement contradicts a default (the limits of collections, the speed of rqlite, the size of the console);
- before anything that is public or hard to undo: a release, a package name on a registry, a new repository.

## 3. Open before the first task

| # | Question | Proposed |
|---|---|---|
| 1 | The language of the services | Go. Every specification assumes it |
| 2 | Where the chart lives | `deploy/` in the workspace repository |
| 3 | How the development stack runs. `dev/compose.yaml` describes it, but it has never been run, and the owner's machine does not use Docker | Native programs started by one script (`dev/up.sh`) for rqlite, Valkey, NATS, OpenBao, ClickHouse, a mail catcher and the object store; the compose file stays for others. To be decided with the owner before stage 0 |
| 4 | Where the tests of a push run | The owner's existing build system, one pipeline per repository; to be shown to the owner before it is set up |
| 5 | The names of the packages on npm, PyPI and the Swift index, and the three library repositories | Not created until the owner says so |

## 4. The stages

Each stage ends with a **proof**: a scenario that runs from start to end against the development stack, kept as a test in `e2e/` of the workspace so that every later stage runs it again. A stage is not finished until its proof and all earlier proofs pass.

Inside a stage, tasks on different lines of the table can be built side by side. Tasks on one line are in order.

### Stage 0: the ground

Nothing a user can see. Everything later rests on it.

| Track | Tasks |
|---|---|
| Shared code | H.0 (ids, errors, HTTP conventions, credential checks, permissions), then O.1 (sealing), X.3 and X.4 (migration runners), X.1 and X.1b (the installed version and the release check) |
| Development stack | the stack of question 3, with a check that every part answers |
| Front end ground | Y.1 (workspace, build, checks), Y.2 (tokens, themes, fonts) |
| Library ground | K.1 (the generator and its check), with an empty description to start |

**Proof:** a skeleton service built on the shared packages starts against the stack, runs a migration in rqlite and one in ClickHouse, seals and opens a value, and refuses a request without a credential with the right error.

### Stage 1: install and sign in

| Track | Tasks |
|---|---|
| Heimdall | H.1, H.2, H.3, H.4, H.9, H.10 |
| Odin | O.2, O.3, O.4, O.5 |
| Design system | Y.3 (components: actions, forms, layout, feedback) |
| Console | K.2, K.3 (the TypeScript client and browser sign-in), then Y.5, Y.6, Y.7 |
| Portal | D.1, D.2 |

**Proof:** on an empty stack, the installer is completed in the browser with the setup code; the owner signs in through the portal's page and lands in the console; a setting changed in the console reaches a running service within two seconds; a key is made and passes the credential check.

### Stage 2: the first model call

| Track | Tasks |
|---|---|
| Huginn | G.1, G.2, G.3, then G.5, G.6, G.8 |
| Console | Y.4 (tables, filters, charts), Y.8 (access pages), then Y.9 and Y.10 for what exists so far: providers, models, names with the policy `priority`, ceilings, usage |

**Proof:** in the console the owner adds a provider (the fake provider of the tests), a model and a name, and makes a key; a program calls the name with the OpenAI library, with and without a stream; the usage page shows the call and its cost; with a small ceiling the next call is refused with `ceiling_reached`; with the cache stopped a call is refused and none runs unreserved.

### Stage 3: the trace of a call

| Track | Tasks |
|---|---|
| Saga | S.1, S.2, S.3, S.7, S.9, S.10 |
| Huginn | S.4 (the trace command, the trace headers, lifting media) |
| Odin | O.6 (the record of events) |
| Console | Y.11 (the page of a trace), Y.12 for live, traces and sessions |

**Proof:** a call made in stage 2's way appears on the live page within two seconds and opens as a trace with its route, tries, tokens and cost; with the level `content` the conversation is shown and a picture sent to the model is displayed; with the level `facts` no content is stored anywhere; a member with the role `reader` sees the trace without its content; with Saga stopped, calls are as fast as before.

**After stage 3 the installation is usable end to end.** This is the first point at which a release (0.1) can be proposed to the owner.

### Stage 4: complete sign-in and the platform

| Track | Tasks |
|---|---|
| Heimdall | H.5, H.6, H.7, H.8, H.10b, H.11, H.12, H.13 (bundled tools sign in through Heimdall) |
| Odin | O.7, O.8, O.9, O.10 |
| Portal | D.3, D.4, D.11, D.12 |
| Console | Y.16, Y.17, Y.18 |

**Proof:** a user registers, proves the address by a mail read from the development mail box, signs in by each way (password, email code, passkey, authenticator code, an outside provider against a fake issuer), manages the account, makes a key of their own and calls a model with it; a webhook receives a signed event; an alert is raised, mailed and cleared.

### Stage 5: complete Huginn

| Track | Tasks |
|---|---|
| Drivers | G.4 |
| Routing | G.7, G.10, G.11 |
| Limits | G.9 |
| Guards and cache | G.12, G.13, G.14 |
| Jobs | G.15 |
| Last | G.16; the rest of Y.9 and Y.10 (PolicyEditor, RuleBuilder, guards, health) |

**Proof:** a name with three models under `cheapest`, one model with two providers under `stable`: calls go where the policy says; a provider made to fail is left within the breaker's numbers and returned to after it recovers; a rule sends a user with an attribute to another name; a pattern guard masks an address on input and a model guard refuses an output; the second of two equal calls is a cache hit at no cost; each of these is visible on the trace.

### Stage 6: Muninn, the files

| Track | Tasks |
|---|---|
| Store | M.1, M.2, M.3, M.4, M.5 |
| Access | M.6, M.16 |
| Kinds | M.7 (notes), M.8 (tables) |
| Templates | M.15 |
| Console | Y.15 |

Before M.3: run the installer's test of conditional writes against the development object store and record the result (`50-muninn.md` section 20 point 4). If the store does not honour them, tell the owner before going on.

**Proof:** two programs write one file from the same version and exactly one gets `version_conflict`; a folder of notes written by Obsidian is uploaded and its links and backlinks are right; a table is queried and changed; a program that follows the change feed ends with the same tree; a member opens a user's space and the user sees that opening in their record; with `space` removed nothing of the space can be read.

### Stage 7: Muninn, search and memory

| Track | Tasks |
|---|---|
| Vectors | M.9, M.10, then M.11 (the measurement) |
| Search | M.12, M.13 |
| Memory | M.14 |
| Last | M.17 |

After M.11: show the owner the numbers and set the defaults from them.

**Proof:** a note is found by a word, and by its meaning with a different word; a collection answers the same as a plain search over its items; an agent remembers three things, recalls the right one, forgets one, and the forgotten one has no version left; with the embedding name unset everything but search by meaning still works.

### Stage 8: the safe and its migrations

| Track | Tasks |
|---|---|
| Muninn | D.9 (sections), X.7, X.8, X.9, X.10 |
| Portal | D.5, D.6, D.7, D.8 |
| Console | D.10 (the page "Safe"), X.11 |

**Proof:** the owner designs a safe with one section of each kind and a user fills it in the portal on a narrow screen; the owner publishes a template version that adds a column and the user's space gets it when next opened; a further version stays `waiting` until every space is brought up, then becomes active; a version whose step fails on one space leaves that space readable and marked, and does not hold back the rest.

### Stage 9: Saga, quality

| Track | Tasks |
|---|---|
| Ingest | S.5, S.6 |
| Reading | S.8, S.11, S.12 |
| Quality | S.13, S.14, then S.15, S.16, S.17 |
| Dashboards | S.18 |
| Last | S.19, S.20 |
| Console | Y.13, Y.14, the rest of Y.12 |

**Proof:** a program traced with a standard OpenTelemetry library appears with the right columns; a word of an answer finds its trace; a reviewer scores items of a queue; a prompt version is labelled `production`, fetched by a program and recorded on its calls; a dataset is made from traces, an experiment runs it against two models and the page compares them; a judge scores new traces and pauses at its ceiling; a deleted user's content is gone from every table.

### Stage 10: the client libraries

| Track | Tasks |
|---|---|
| TypeScript | K.4, K.5, K.6 (K.1 to K.3 were built in stages 0 and 1) |
| Scenario | K.15 |
| Python | K.7 to K.10 |
| Swift | K.11 to K.13, then K.14 |

K.4 can begin after stage 3 and K.5 after stage 7, if someone is free; Python and Swift begin only when the TypeScript library passes the shared scenario.

**Proof:** the shared scenario of `85-sdk.md` section 7 passes in all three languages.

### Stage 11: upgrades and the first release

| Track | Tasks |
|---|---|
| Migrations | X.5 in every product, X.2 (the upgrade job), X.6 (the whole-upgrade test) |
| Deployment | the chart, following `docs/design/03-deployment.md`, designed with the owner first |
| Checks | every failure table once more against the deployed chart; a review of every route for the checks of `00-foundations.md` section 13; licences of every dependency |

**Proof:** a release is installed by the chart on a cluster the owner names, every earlier proof passes against it, and an upgrade from that release to a second one with a migration passes X.6 under load.

## 5. What may be built side by side

| With | Can run at the same time | Because |
|---|---|---|
| Stage 2 | the Heimdall and Odin tracks of stage 4 | they touch other repositories |
| Stage 3 | stage 6 (Muninn's store) | Muninn needs only stages 0 and 1 |
| Stage 5 | stage 7 | other repositories |
| Any stage | Y.3 and Y.4, the design system | it needs only Y.1 and Y.2 |

Two builders never work in one repository on tasks that touch the same files. A stage's proof is run by one builder, after every track of the stage is pushed.

## 6. What the plan does not hold

- No dates and no estimates of time. Nothing has been built, so there is nothing to measure them from.
- No task for the chart. It is designed with the owner when stage 11 comes near.
- No task for the multi-tenant service. Every table keeps `tenant_id` and every path its tenant prefix; that is all version 1 owes it.

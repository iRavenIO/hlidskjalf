# Instructions for coding agents: the Odin workspace

This folder is the repository `iRavenIO/hlidskjalf`. It ignores eleven other repositories that `bootstrap.sh` clones into it. Each of them is its own git repository with its own rules.

## Read first

1. `docs/spec/00-foundations.md` and `docs/spec/01-engineering.md`: binding for every product. The first gives the rules, the second the code that carries them.
2. `docs/spec/99-build-plan.md`: the order of work, and when to stop and ask the owner.
3. The specification of the product you are building (`docs/spec/10` to `85`), and `docs/spec/90-errors.md` for every error code.
4. `docs/spec/80-migrations.md` before changing the form of anything stored.

`docs/design/` explains why. Where it and `docs/spec/` differ, `docs/spec/` holds.

## Rules

- A product has one duty. A service never calls a service of another product. It learns who the caller is from the signature of Heimdall's token, and learns of changes from the queue.
- A service reads and writes only its own product's tables (the product's prefix).
- Settings that can change live in Odin. Only what a service needs to start is in a Kubernetes Secret.
- A secret is never printed, logged or committed.
- A write may be sent twice. Every write is safe to repeat.
- English only in files. No em dashes. No attribution or tool signatures in commits, code or documents.
- One branch, `main`. No feature branches, no history rewrite, no force push.
- Never claim a test ran or passed unless it did. Say what was not exercised.
- Nothing is deployed, tagged or made public without the owner's word.
- The development stack runs with Docker from `dev/compose.yaml` (`dev/up.sh`, `dev/check.sh`, `dev/down.sh`). The owner allowed Docker on his machine for this stack on 2026-12-11. Docker is used for nothing else: images of the products are not built here.

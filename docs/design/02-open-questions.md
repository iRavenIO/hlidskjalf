# Odin, 02: open questions

Each is the owner's to answer. When one is answered, the answer moves into the design file it belongs to and the row leaves this file.

| # | Question | Proposed |
|---|---|---|
| 1 | One rqlite cluster shared by every service, each with its own table prefix, or one cluster per product? | One shared cluster. Each service has its own setting for the database address, so a busy service can move to its own cluster later by changing that address |
| 2 | The cache: KeyDB (the owner's first thought) or Valkey? | Valkey as a cluster. Each user's counter then has exactly one writer. Two masters that both accept writes can lose an increment, which would let a user pass a ceiling |
| 3 | The queue | NATS with JetStream |
| 4 | Saga: which open-source parts take traces in and draw dashboards? | Settled, `docs/spec/40-saga.md`: the trace pages are in the console; free dashboards are Grafana, optional; the OpenTelemetry protocol is taken by Saga's own ingest; search is ClickHouse's text index |
| 5 | Tables shared by the whole panel (like Airtable). A user's own tables are in Muninn. Where do shared ones live, and is that a product of its own? | Settled, `docs/spec/50-muninn.md`: shared spaces in Muninn. A product of its own for large tables with many writers may come in a later version |
| 6 | Where the chart lives | `deploy/` in this repository |
| 7 | The language of the services | Go |
| 8 | Which languages get a client library first | Not proposed yet |
| 9 | The design system of Yggdrasil and Draupnir | Settled, `docs/spec/60-yggdrasil.md` section 5: our own tokens on open-source components (Radix, shadcn/ui, Tailwind), one package for both front ends, both writing directions |

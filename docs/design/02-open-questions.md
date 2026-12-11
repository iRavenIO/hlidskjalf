# Odin, 02: open questions

Each is the owner's to answer. Rows 6 and 7 are still open; the others are settled and say where.

| # | Question | Proposed |
|---|---|---|
| 1 | One rqlite cluster shared by every service, or one per product? | Settled: one shared cluster. Each product has its own tables under its own prefix and its own setting for the address, so a product can move to a cluster of its own later without a change of code |
| 2 | The cache | Settled: Valkey as a cluster is what the chart ships. The code uses only the standard Redis commands, so an installation may point at its own Redis. Tests run on Valkey and once on Redis. Never a mode in which two nodes accept writes for one key |
| 3 | The queue | Settled: NATS with JetStream |
| 4 | Saga: which open-source parts take traces in and draw dashboards? | Settled, `docs/spec/40-saga.md`: the trace pages are in the console; free dashboards are Grafana, optional; the OpenTelemetry protocol is taken by Saga's own ingest; search is ClickHouse's text index |
| 5 | Tables shared by the whole panel (like Airtable). A user's own tables are in Muninn. Where do shared ones live, and is that a product of its own? | Settled, `docs/spec/50-muninn.md`: shared spaces in Muninn. A product of its own for large tables with many writers may come in a later version |
| 6 | Where the chart lives | Settled: a repository of its own, `asgard`. The chart is set aside for now |
| 7 | The language of the services | Settled: Go |
| 8 | Which languages get a client library first | Settled, `docs/spec/85-sdk.md`: TypeScript, then Python, then Swift |
| 9 | The design system of Yggdrasil and Draupnir | Settled, `docs/spec/60-yggdrasil.md` section 5: our own tokens on open-source components (Radix, shadcn/ui, Tailwind), one package for both front ends, left-to-right languages |

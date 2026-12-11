# Odin, 02: open questions

Each is the owner's to answer. When one is answered, the answer moves into the design file it belongs to and the row leaves this file.

| # | Question | Proposed |
|---|---|---|
| 1 | One rqlite cluster shared by every service, each with its own table prefix, or one cluster per product? | One shared cluster. Each service has its own setting for the database address, so a busy service can move to its own cluster later by changing that address |
| 2 | The cache: KeyDB (the owner's first thought) or Valkey? | Valkey as a cluster. Each user's counter then has exactly one writer. Two masters that both accept writes can lose an increment, which would let a user pass a ceiling |
| 3 | The queue | NATS with JetStream |
| 4 | Saga: which open-source parts take traces in and draw dashboards? Langfuse is the main rival and is not used | The OpenTelemetry Collector to take traces in. The dashboards are not chosen |
| 5 | Tables shared by the whole panel (like Airtable). A user's own tables are in Muninn. Where do shared ones live, and is that a product of its own? | Not proposed yet |
| 6 | Where the chart lives | `deploy/` in this repository |
| 7 | The language of the services | Go, as in iRaven v0, so that its code can be taken |
| 8 | Which languages get a client library first | Not proposed yet |
| 9 | The design system of Yggdrasil and Draupnir: new, not iRaven's | Not proposed yet |

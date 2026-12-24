# Domain docs

Single context.

- `GLOSSARY.md` (repo root): domain terms only — no implementation details, no decisions, no TODOs. Add a term inline as soon as it is resolved.
- `docs/adr/NNNN-<slug>.md`: architecture decision records. Write one only when the decision is hard to reverse, would surprise a future reader, and came from a real trade-off. Otherwise note the decision in the ticket.
- `docs/research/`: cited research notes. Facts about Dota rules, timers and macOS APIs live here, not in the glossary or the spec.

Consumers (every skill and agent): read `GLOSSARY.md` before naming anything; read the ADRs before changing perception, actuation, packaging or session rules, and do not contradict an ADR without writing a new one that supersedes it.

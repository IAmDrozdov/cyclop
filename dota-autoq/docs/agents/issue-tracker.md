# Issue tracker: local markdown

This repo has no remote tracker. Specs and tickets are markdown files under `.scratch/`, one folder per feature.

## Layout

```
.scratch/
  <feature-slug>/
    spec.md                 # the spec (written by /to-spec)
    issues/
      01-<slug>.md          # tickets (written by /to-tickets), numbered in dependency order
      02-<slug>.md
```

- Feature slug: short kebab-case, e.g. `autoq-v1`, `ranked-roles`.
- Ticket numbers start at `01` per feature and follow dependency order (blockers first). A new ticket takes the next free number.
- Cross-references use the ticket number and title, e.g. `05 — Queue and accept`.

## Status

The first lines of every spec and ticket carry its status, using a triage label from `triage-labels.md`:

```
Status: ready-for-agent
Blocked by: 01, 03
```

- Finished work: `Status: done` plus a one-line `Resolution:` under it. Do not delete finished tickets.
- Never edit the spec to mark progress; progress lives in tickets.

## Ticket template

```markdown
# NN — <title>

Status: ready-for-agent
Blocked by: None — can start immediately
Spec: .scratch/<feature-slug>/spec.md (user stories N, M)

## What to build

End-to-end behaviour from the user's point of view, not a list of layers.

## Acceptance criteria

- [ ] ...
- [ ] ...

## Blocked by

None — can start immediately
```

## Adding work

- New feature: `/grill-me` (optional) → `/to-spec` → `.scratch/<new-slug>/spec.md` → `/to-tickets`.
- New task on an existing feature: `/to-tickets` from the conversation, or copy the template above into the next free number.
- Bug: a ticket in the affected feature folder; use `/diagnosing-bugs` for hard ones.

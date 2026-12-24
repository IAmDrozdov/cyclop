# 0003 — Never decline a found match

Status: accepted (2026-12-04)

## Context

In Dota, declining or ignoring a found match gives the player a queue cooldown and lowers their behaviour score, while abandoning a loaded game leads to Low Priority matchmaking. The owner may want to stop a session at any time, including after a match is found.

## Decision

dota-autoq never declines a match. A session can be cancelled only while it is in the queue (multi-app, CLI, Telegram `/stop`, or the max queue time). Once a match is found, the session accepts and runs to a confirmed pick, or to Recover.

## Consequences

- A stop request that arrives after a match is found is refused with an explanation.
- The max queue time is the main protection against accepting a match while the owner is far away.
- The owner is told at accept, at draft start and at the confirmed pick, so they can get back to the Mac in time.

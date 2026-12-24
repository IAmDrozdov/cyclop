# 0004 — Deterministic perception at runtime, LLM vision only offline

Status: accepted (2026-12-04)

## Context

The owner's first idea was to recognise Dota screens with an LLM vision model and later switch to cheaper pixel checks. The match-found dialog must be accepted within a 30–40 second timer and a pick must land inside a ~30 second window; an LLM call per frame is slow, costs money and can give different answers to the same frame.

## Decision

At runtime, screen states come from deterministic detectors: template matching, pixel probes and on-device OCR (Apple Vision), with a two-frame debounce. GSI is authoritative wherever it reports the state. LLM vision is used offline to propose labels and regions for fixtures, and at runtime only in Recover, to describe an unknown screen to the owner.

## Consequences

- Classification is fast (< 100 ms per frame) and testable by replay.
- Each new screen or UI change needs fixtures and detector updates rather than a prompt change.
- Detectors start as templates/OCR and are replaced by pixel probes once a state is stable.

# 0002 — A standalone daemon with a local HTTP API

Status: accepted (2026-12-04)

## Context

Screen capture and synthetic input on macOS need Screen Recording and Accessibility permissions, which the system grants to a specific signed binary. The multi-app that triggers sessions may be written in any stack, and running perception inside it would tie the permissions and the release cycle to it.

## Decision

dota-autoq runs as its own signed macOS app bundle containing a long-running daemon. It holds the macOS permissions and exposes a small HTTP API on 127.0.0.1 (bearer token) plus server-sent events. The multi-app and the CLI are thin clients of that API.

## Consequences

- Permissions are granted once to dota-autoq and survive updates of the multi-app.
- The multi-app integration is a thin client and a button, in whatever stack the multi-app uses.
- dota-autoq must ship its own packaging and signing, and report missing permissions through a health endpoint.

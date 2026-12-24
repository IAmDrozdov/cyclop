# 0001 — Read the game only through the screen and GSI

Status: accepted (2026-12-04)

## Context

Dota 2 has no local client API for matchmaking or drafting (unlike League of Legends' client API). The options for knowing what the client is doing are: reading process memory, running a separate Game Coordinator client library, or watching the screen plus Valve's Game State Integration (GSI) feed. Valve has banned tens of thousands of accounts for third-party software that read hidden client information, and Game Coordinator libraries log in as a separate client that cannot drive the owner's running game.

## Decision

dota-autoq observes the game only through captured frames of the Dota window and GSI JSON, and acts only through synthetic mouse and keyboard input. It never reads process memory, never uses Game Coordinator clients, and modifies no Dota files except its own GSI config (and, in a later feature, the hero grid file with a backup).

## Consequences

- Perception needs templates, pixel probes and OCR per display profile, and breaks when Dota's UI changes; fixtures and replay tests are mandatory.
- Ban risk stays low: everything dota-autoq sees is visible to the owner, and GSI is an official feature.
- Menus and the queue are invisible to GSI, so screen detectors are required there.

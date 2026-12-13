# Documentation index

Use this as a router, not a reading list. Read the relevant section of one page; inspect the
code when implementation facts are needed. Current version, interfaces, dependencies and load
order live in [JustJunk.toc](../JustJunk.toc); defaults live in
[Config_Data.lua](../Config_Data.lua).

| Question | Read |
|---|---|
| Contributor rules | [AGENTS.md](../AGENTS.md) |
| Player features, configuration and optional integrations | [Project README](../README.md) |
| Item tooltip line: look, words, when it shows | [TOOLTIP_STYLE.md](TOOLTIP_STYLE.md) |
| Shared Retail/Forever rules and client differences | [CLIENT_COMPAT.md](CLIENT_COMPAT.md#rules) |
| Gear scoring read from JustGear, scoring events, Pawn on Retail | [API.md](API.md#consumed-gear-scoring-wow-forever-only) |
| Functions JustLoot calls (Make Room handoff, loot priority) | [API.md](API.md#exposed-loot-handoff-read-by-justloot) |
| Auction price sources, their order, price age and scan recency | [API.md](API.md#consumed-auction-prices-and-their-age) |
| Offline tests | [DEV_TOOLING.md](DEV_TOOLING.md#tests) |
| Lua static checks | [DEV_TOOLING.md](DEV_TOOLING.md#lua-static-analysis) |
| Runtime test sync | [DEV_TOOLING.md](DEV_TOOLING.md#runtime-test-sync) |
| Build and release | [DEV_TOOLING.md](DEV_TOOLING.md#build-and-release) |

## Historical

| Document | Scope / caution |
|---|---|
| [CLIENT_COMPAT.md](CLIENT_COMPAT.md#retailforever-merge-2026-11-17) | The 2026-11-17 Retail/Forever merge: what changed for both clients and why no gate was needed |

## Maintenance

- Keep durable rules in [AGENTS.md](../AGENTS.md) and operational detail in the page that owns
  it. Link instead of duplicating tables.
- Do not copy version numbers, file inventories or test counts here; the TOC, the code and the
  test runner are the sources of truth.

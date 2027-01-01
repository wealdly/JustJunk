# Development tooling

## Tests

`python tools/run_lua_tests.py` runs every `Tests/*.lua` under Lua 5.1
([lupa](https://pypi.org/project/lupa/), `python -m pip install lupa`), once as Retail and
once as WoW Forever. The JustLoot handoff cases load `..\JustLoot\JustLoot.lua`, so a JustLoot
checkout must sit next to this one. See [CLIENT_COMPAT.md](CLIENT_COMPAT.md#rules).

Those handoff cases therefore test JustLoot's working tree, not a release. `LoadJustLoot`
returns the first frame `JustLoot.lua` creates (its event frame); a JustLoot change to its
timing or event handling can fail them without any JustJunk change. Fix the expectation in the
JustLoot handoff test, not JustJunk, when only JustLoot moved.

Each case is a `tests["..."]` entry in the file; a `FAIL` line names it, and a duplicate name
stops the run. For a bug in logic the tests can reach, add the failing case first.

JustGear's `Tests/ForeverGearScoring.lua` loads JustJunk's `Config_Data`, `Utils`, `MarketEngine`
and `ItemEngine` from this checkout, so run its `python tools/run_lua_tests.py` too after changing one.

The engines cache WoW globals as file locals at load (`local GetInventoryItemLink = ...`), so a
test that replaces one after `NewEnvironment()` has no effect. Route such mocks through `env`
state the default stub reads instead (equipped items: `e.equipped[slot] = link`).

## Lua static analysis

```
tools/check.ps1                 # whole addon (per .luacheckrc)
tools/check.ps1 Core.lua ...    # just the files you touched
```

`check.ps1` prefers **luacheck** and falls back to a **luaparser** syntax check. Neither binary is
committed: it uses `tools/luacheck.exe` when present, otherwise the one in the sibling development
checkout's `tools` folder, otherwise one on `PATH`. With luaparser installed it also checks the
Lua 5.1 compile limits (60 upvalues and 200 locals per function). Add no errors or new warnings.

`read_globals` in [.luacheckrc](../.luacheckrc) lists the WoW API the addon actually uses. Add a
name only after confirming the API exists.

## Contract check

`python tools/check_contracts.py [WoW folder] [UI source folder]` looks up the client enum values
and the names of other addons that JustJunk reads, in the UI source mirrors and the installed addons
of both clients, and prints what is gone. A renamed one raises no error in game, so run it after a
client patch (first refresh the mirrors with `..\..\reference\update-sources.ps1`) or after addon
updates. Add a row when JustJunk starts reading a new name.

## Forever recipe reagents

`python tools/gen_forever_reagents.py <build>` downloads eleven of the client's tables for that build
from https://wago.tools and rewrites [ForeverReagents.lua](../ForeverReagents.lua). Run it after a
WoW Forever content patch; a recipe it misses is still learned when the profession window is opened.
On 2026-12-23 the list for build 1.60.1.71542 held everything saved from the full profession windows
of the eleven professions then read, except two Engineering reagents;
build 1.60.1.71619 has the same list. Some saved readings hold only a few
of a profession's recipes, so the list is used beside a reading, not only without one.
On 2026-12-27 the grey levels in `SkillLineAbility` agreed with what the windows had reported
(`maxTrivialLevel`) for 1,948 of 1,949 reagents on whether they still gave skill; the other sat exactly
at its limit. The skill a recipe needs is not in that table (nearly every row says 1), so Lean Bags goes
by the skill at which it turns yellow. The bandage list exists because item data cannot rank them: the
eight from Linen to Heavy Mageweave all have required level 0 and item level 1, and their First Aid skill
is in `ItemSparse` only, not in the item API. The food list says which food only heals ("plain"), by the
effects of its spell: some buff food has the same spell name ("Food") as plain food. Lean Bags' list of vendor supplies is kept by hand in `ItemEngine.lua`.

## Runtime test sync

Edit and test in the development checkout, never in the runtime copy
(`D:\.src\WOW\runtime\JustJunk\JustJunk`) that both clients load through junctions. After tests and
the Lua check pass, deploy with:

```
python ..\..\tools\deploy.py --apply JustJunk
```

It copies what differs, never deletes, verifies the runtime against the checkout and checks both
client junctions. Running it without `--apply` only prints the plan. Documentation-only changes need
no sync. A running client needs a `/reload` to pick up the change.

## Build and release

Only act on explicit authorization. A cleanup or test is not a release request.

- Track pending player-facing changes in `UNRELEASED.md`.
- `.\release.ps1 -Version X.Y.Z` promotes `UNRELEASED.md` into `CHANGELOG.md` under the new
  version, bumps `JustJunk.toc` and resets `UNRELEASED.md`. It does not commit.
- Review the diff, commit, then `git tag vX.Y.Z` and push the branch and the tag by name:
  `git push origin vX.Y.Z`. The tag push triggers
  [release.yml](../.github/workflows/release.yml) and the CurseForge upload. Do not rely on
  `--follow-tags`: it skips lightweight tags.
- `.\build.ps1` builds a local test ZIP in `dist\` from the files the TOC loads. It does not
  publish.

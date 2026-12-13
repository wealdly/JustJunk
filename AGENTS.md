# JustJunk contributor instructions

Lua 5.1 + WoW API + Ace3 addon for Retail and WoW Forever that sells what is not worth keeping
and keeps the rest. When unsure (no price data, an item class it cannot classify, no gear
verdict) it keeps: a false sell is worse than a false keep. Greys are always junk. One `main`
branch, one release for both clients. Read [JustJunk.toc](JustJunk.toc) for interfaces,
version, dependencies and load order; do not duplicate changing inventories here.

## Workflow

- State a short plan (goal, files, verification) before building. Sell/keep decisions, new
  defaults and scope changes wait for approval, even when they look easy to undo.
- Preserve unrelated work. Do not build, commit, push, tag or publish without authorization.
  Never bump the version unless explicitly asked; bumps happen only through the release flow in
  [DEV_TOOLING.md](Documentation/DEV_TOOLING.md#build-and-release).
- Edit and test in this development checkout, never in the runtime copy
  (`D:\.src\WOW\runtime\JustJunk\JustJunk`) that both clients load through junctions. After tests and the
  Lua check pass, deploy from this checkout with `python ..\..\tools\deploy.py --apply JustJunk`.
  That local deploy has standing authorization; it is not a build. See
  [runtime test sync](Documentation/DEV_TOOLING.md#runtime-test-sync).
- Track pending changes in [UNRELEASED.md](UNRELEASED.md), written for players: what they see
  change, in plain terms. Tooling, tests and research do not belong there.
- Smallest working diff. No speculative abstractions; comments explain why.
- Preserve each file's line endings (several are CRLF): edit those with a script that opens the
  file with `newline=''`.

## Naming and attribution

- No AI tool names or authorship attribution anywhere: code, comments, docs or commit messages.
  No `Co-Authored-By` trailers, no "generated with". All work is authored by the project owner.
- Never name a third-party addon as the cause of a bug, for comparison or in compatibility
  notes; describe the behavior. Exceptions are functional integrations the code reads by name,
  which may be named in code and credited in the README: TSM, Auctionator, Oribos Exchange,
  OneForAll, Mastercraft, BootyBayBroker, Pawn, Ace3/LibStub and the QuestieDB item database
  (`LibQuestieDB`). Exact identifiers such as TOC `OptionalDeps` and `_G.JustGear` are fine.
- No em dashes in project files (LICENSE is verbatim and exempt). Use a hyphen, colon, comma or
  a new sentence.

## Cross-client correctness

- `JustJunk.IS_FOREVER` (set once in `Config_Data.lua`) is the only client predicate. Retail
  behavior stays as it is unless a change is meant for both; rules and the current differences
  are in [CLIENT_COMPAT.md](Documentation/CLIENT_COMPAT.md#rules).
- Never guess WoW API, enum or data behavior. Check the matching client's UI source
  (`..\..\reference\wow-ui-source` for Retail, `..\..\reference\wow-ui-source-forever` for
  Forever) before relying on it;
  for enums and DB2 data also https://github.com/TrinityCore/WowPacketParser and https://wago.tools.
  Enum fields that protect items from being sold (for example
  `Enum.ItemMiscellaneousSubclass.Mount`, `Enum.BagSlotFlags.ExcludeJunkSell`) fail open: a
  wrong field name silently sells the protected item.
- Cross-addon contracts (gear scoring read from JustGear, functions JustLoot calls) are in
  [API.md](Documentation/API.md). Change them only with the other side in mind, and update
  that page.

## Lua safety

- camelCase locals, UPPER_SNAKE_CASE constants, PascalCase public API, early returns (about
  three nesting levels at most).
- Everything local except the `JustJunk` table and the globals declared in
  [.luacheckrc](.luacheckrc); no accidental globals.
- Wrap fallible WoW calls and other addons' functions in `pcall`; an error or unknown result
  means keep. Read optional addons through `rawget(_G, ...)` and check types before calling.
- Never use `a and b or c` when `b` can be nil/false; write an explicit branch.
- Cache and invalidate on the events that change the answer.
- Indentation: the engine files use tabs. Match the file; never mix tabs and spaces in one file.

## Validation

- `python tools/run_lua_tests.py` runs `Tests/*.lua` as Retail and as Forever (needs `lupa`
  and a JustLoot checkout next to this one). For a bug in logic the tests can reach, add the
  failing case first. See [tests](Documentation/DEV_TOOLING.md#tests).
- `.\tools\check.ps1 <changed files>` (or no arguments for the whole addon) before deploying;
  add no errors or warnings. See [Lua static analysis](Documentation/DEV_TOOLING.md#lua-static-analysis).
- Put multi-line edit scripts in a temporary file, not an inline shell heredoc; quotes and
  backslashes in Lua and Markdown break heredocs on Windows.
- Agents cannot drive the game client, so in-game behavior stays unverified until the player
  checks it. After deploying, say so and name what would confirm it: `/jj status` (settings and
  gear-scoring availability), `/jj inspect modules`, `/jj inspect pricing <item>`,
  `/jj inspect markers`, `/jj debug` for debug output. Never report an in-game flow as seen.

## Read only what the task needs

`Documentation/` is this project's wiki and [Documentation/README.md](Documentation/README.md)
is its index; do not create `docs/wiki/`. For a localized code or test change start with the
relevant source and tests, and open only the index rows the task needs, at the relevant heading.

Record a non-obvious finding (a decision and its reason, a gotcha, an undocumented command) in
the page that owns the topic, or add a page and an index row when none does. Mark anything not
verified in game as unverified.

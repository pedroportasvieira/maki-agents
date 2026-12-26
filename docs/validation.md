# Validation

This implementation targets the documented Maki Lua and package APIs. The
declared minimum version (0.7.3) is a provisional compatibility floor, not a
verified support guarantee. No live Maki run or token benchmark is claimed.

## Automated checks

CI runs on pull requests to main, not on release pushes. See the
[release policy](releases.md). From the repository root with Lua 5.4 and Python 3:

```sh
lua5.4 tests/run.lua
python3 -m unittest discover -s tests -p 'test_version.py'
find lua plugin tests -name '*.lua' -exec sh -c 'for f do luac5.4 -p "$f" || exit 1; done' sh {} +
```

The test runner exercises the parser with an injected decoder, dense sequence
and snapshot validation, discovery including cross-root blocking, prompt
composition, session creation, persistence, isolation and failure handling
against a fake Maki host. It also covers UTF-8 query editing, display-width
layout, the settings file, shortcut toggle and rollback failures, Settings
view, `/agent-new` and the repeat-agent action. It does not exercise Maki's
actual YAML decoder, native JSON decoder/schema validator, session APIs,
permissions or TUI.

### Line coverage

Pull-request CI runs the same Lua suite under [LuaCov](https://lunarmodules.github.io/luacov/)
and publishes the measured summary and `lua-coverage-<run_attempt>` report artifact. Coverage
includes `lua/` and `plugin/`, including untested source files; it excludes
tests and development tooling. This is line coverage under the fake host,
not branch coverage or native Maki coverage. There is no minimum threshold yet.

To reproduce locally with Lua 5.4, LuaRocks and its development headers:

```sh
luarocks --lua-version=5.4 --local install luafilesystem 1.8.0-1
luarocks --lua-version=5.4 --local install luacov 0.17.0-1
eval "$(luarocks --lua-version=5.4 --local path)"
export PATH="$(luarocks --lua-version=5.4 --local path --lr-bin):$PATH"
rm -f luacov.stats.out luacov.report.out
lua5.4 -lluacov tests/run.lua
luacov
```

Open `luacov.report.out` for line counts and the summary. CI attaches the
report to each successful PR run; the README links to those runs rather than
claiming a continuously updated main-branch percentage. No external coverage
account, token, or extra runtime dependency is required.

## Required live smoke tests

Follow the [interactive smoke procedure](agent-smoke-test.md) for a reproducible custom-agent discovery, activation and resume check.

Use a disposable config, an actual Maki build and a configured model. Record
Maki version, plugin commit, OS and results with evidence. Do not mark an
unexecuted check as passed.

| Check | Expected |
| --- | --- |
| Package install, permission approval, reload | Commands registered, no plugin errors |
| Global and project definitions | Shared and Maki-specific paths discovered without extra configuration; correct precedence and source, optional missing roots, empty catalogue shows paths and status (home displayed as `~`) |
| External directory | Plain Markdown and YAML manifests recognized |
| Picker | Compact size, literal case-insensitive ranked search (exact, prefix, substring), paste, Backspace/Ctrl+U, Up/Down/Ctrl+P/Ctrl+N, Home/End, Enter, Escape, resize, many agents, source paths under home shown as `~` |
| Partial selection | `/agent <unique partial>` opens that agent; exact name wins even if also a prefix of another; ambiguous opens the picker pre-filtered and ranked; no match flashes Unknown and creates no session; `/agent default` works with invalid preferences; partial with invalid preferences shows the preferences error |
| Repeat agent shortcut | `<C-n>` opens a fresh session for the focused session's agent with its preferences, with any draft; each focused session uses its own agent; native session opens the picker; removed agent (including a partial name of another agent), damaged snapshot and invalid preferences fail with `/agent <name>` errors and zero sessions; disabled setting creates no binding; `/agent-new` repeats even while the shortcut is disabled |
| Settings | Shift+Tab opens Settings from the picker footer (last hint is Esc close); Escape returns preserving picker query and selection; organized sections/rows/description and separate status area (including at compact heights); Enter toggles Enabled/Disabled immediately and persists; conflicts report the owner and leave the existing binding untouched; resize while open restores the resized picker height; startup bind failure appears as error while `/agent` works; missing/invalid settings fall back; nil or thrown write failure keeps or rolls back binding; `agent-models.json` unchanged; other processes see change after `/reload` |
| Inline suggestions | Typing `/agent <query>` shows dimmed ghost/list matching what Enter does; no interference with native `/` command completion; Enter after typing args; Right completes a single suggestion (prefix and substring), which alone shows a `→ to autocomplete` hint, and otherwise moves the cursor natively; Tab stays with the native `/` command palette; multiple tabs keep independent state; revoking `session_read` disables only suggestions and completion; revoking `input` or `agent` disables only completion; performance stays flat with many agents (no per-keystroke discovery) |
| Direct selection | New primary session, original transcript untouched |
| Model/thinking | Tab configuration lists native available models, filters by full spec, saves and reloads one profile, Escape cancels, reset restores definition defaults; current session unchanged; verify native effective model and effort after opening a new chat |
| First and subsequent turns | Only selected persona in system prompt; ordinary sessions unaffected |
| Resume/reload | Persona snapshot and indicator survive, including a changed source file |
| Skills | Native discovery and on-demand loading work; no false restriction |
| Cancellation/errors | No unexpected model call, no existing chat deleted or altered; empty catalogue and write failure visible; malformed JSON, nulls and arrays rejected, invalid preferences not overwritten |
| Permissions | No unnecessary grants (adds `session_read` for input draft suggestions; `input` and `agent` only because Maki requires them for `input_edit` on Right completion); inherited native approval behavior unchanged |
| Token use | No extra model requests; compare actual input/cached/output token counts against baseline |

Use Maki logs and native telemetry to verify results. Check folder trust,
multiple simultaneous chats, session reset and working-directory changes
before claiming support. If behavior differs from the docs, fix or document
the limitation rather than masking it.

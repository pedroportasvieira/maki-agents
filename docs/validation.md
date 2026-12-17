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

The test runner exercises the parser with an injected decoder, discovery,
prompt composition, session creation, persistence, isolation and failure
handling against a fake Maki host. It does not exercise Maki's actual YAML
decoder, native JSON decoder/schema validator, session APIs, permissions or TUI.

## Required live smoke tests

Follow the [interactive smoke procedure](agent-smoke-test.md) for a reproducible custom-agent discovery, activation and resume check.

Use a disposable config, an actual Maki build and a configured model. Record
Maki version, plugin commit, OS and results with evidence. Do not mark an
unexecuted check as passed.

| Check | Expected |
| --- | --- |
| Package install, permission approval, reload | Commands registered, no plugin errors |
| Global and project definitions | Shared and Maki-specific paths discovered without extra configuration; correct precedence and source, optional missing roots, empty catalogue shows full paths and status |
| External directory | Plain Markdown and YAML manifests recognized |
| Picker | Compact size, literal case-insensitive search, paste, Backspace/Ctrl+U, Up/Down/Ctrl+P/Ctrl+N, Home/End, Enter, Escape, resize, many agents |
| Direct selection | New primary session, original transcript untouched |
| Model/thinking | Tab configuration lists native available models, filters by full spec, saves and reloads one profile, Escape cancels, reset restores definition defaults; current session unchanged; verify native effective model and effort after opening a new chat |
| First and subsequent turns | Only selected persona in system prompt; ordinary sessions unaffected |
| Resume/reload | Persona snapshot and indicator survive, including a changed source file |
| Skills | Native discovery and on-demand loading work; no false restriction |
| Cancellation/errors | No unexpected model call, no existing chat deleted or altered; empty catalogue and write failure visible; malformed JSON, nulls and arrays rejected, invalid preferences not overwritten |
| Permissions | No unnecessary grants; inherited native approval behavior unchanged |
| Token use | No extra model requests; compare actual input/cached/output token counts against baseline |

Use Maki logs and native telemetry to verify results. Check folder trust,
multiple simultaneous chats, session reset and working-directory changes
before claiming support. If behavior differs from the docs, fix or document
the limitation rather than masking it.

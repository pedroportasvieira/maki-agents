# Architecture

The plugin adds primary-agent selection to Maki's native interactive sessions.
It does not replace Maki's agent loop, provider, tools, permissions or session
storage.

## Boundaries

| Module | Responsibility |
| --- | --- |
| manifest | Decode and validate the Markdown/YAML contract, construct a prompt |
| catalog | Discover definitions, resolve precedence, report errors |
| state | Store and read one immutable persona snapshot per session |
| session | Create a fresh native session, save state before focus |
| picker | Render and navigate a local list using Maki UI |
| maki_agents | Register commands, prompt hint and focus event |

Definitions are ordinary text; the native YAML decoder is the only parser.
A selected definition is snapshotted locally; no other persona enters the
model context. The prompt hint is a session-scoped aggregate contribution,
not a replacement for the host system prompt. It preserves native prompt
construction and tool instructions. Each session has a title and status
indicator. Maki's normal session resume is the intended resume path.

The plugin requests read/write filesystem and session creation permissions
only. Filesystem writes are restricted by implementation to its session data;
this is not a sandbox claim. The plugin does not change permissions or
register tools. Project definitions can contain arbitrary instructions; they
are activated only by selection, not automatically on entry.

## Failure behavior

Invalid definitions do not become agents. Duplicate names in a directory
are blocked. A new session is created unfocused and the snapshot is written
atomically before focus; if writing fails, only that newly created empty
session is eligible for cleanup. If focus fails, report it and preserve the
created session. No previous session is modified.

Native model resolution, skill discovery and permission enforcement are
outside the plugin. The host can fall back on model selection; the plugin
does not claim to enforce a model allowlist. If plugin state is unreadable,
the host may not be able to distinguish an ordinary session from a damaged
snapshot. This limitation requires live validation and may warrant a native
session metadata API in the future.

## Non-goals

Subagent delegation, workflow orchestration, automatic prompting, skill
installation, hard tool restrictions and cross-harness integration. Those
are distinct capabilities, not requirements of an interactive agent picker.

# Architecture

The plugin adds primary-agent selection to Maki's native interactive sessions.
It does not replace Maki's agent loop, provider, tools, permissions or session
storage.

## Boundaries

| Module | Responsibility |
| --- | --- |
| manifest | Decode and validate the Markdown/YAML contract, construct a prompt |
| paths | Resolve dynamic shared and Maki-specific global/project roots |
| catalog | Discover definitions, resolve precedence, report errors |
| preferences | Read, validate and atomically update local model/thinking overrides |
| settings | Validate and atomically store plugin settings (`agent-settings.json`) |
| shortcut | Bind the fixed repeat-agent chord when enabled and persist toggles |
| settings_picker | Structured Settings list inside `/agent` with toggle, descriptions and separate status area |
| model_picker | Configure a selected agent from Maki's available models without switching sessions |
| state | Store and read one immutable persona snapshot per session |
| session | Open a fresh native session, snapshot persona before interaction |
| matcher | Rank catalogue names by literal case-insensitive substring (exact, prefix, substring) |
| picker | Size, filter and navigate a compact local list using Maki UI |
| completion | Parse `/agent <query>` drafts, draw dimmed input marks and accept a single suggestion with Right; cached catalogue discovery per mode entry |
| maki_agents | Register `/agent` and `/agent-new` commands, prompt hint, focus and input events |

Definitions are ordinary text parsed with the native YAML decoder.
Local preferences use the native JSON decoder and JSON Schema validator,
which preserve null and array identity before semantic validation.
A selected definition is snapshotted locally; no other persona enters the
model context. The prompt hint is a session-scoped aggregate contribution,
not a replacement for the host system prompt. It preserves native prompt
construction and tool instructions. Each session has a title and status
indicator. Maki's normal session resume is the intended resume path.

The plugin requests read/write filesystem, session creation, session read,
input and agent permissions. Session read is used only to read the chat input
draft for inline `/agent` suggestions; drafts are not stored, sent or logged.
Input and agent are required by Maki's `input_edit`, used only when Right
accepts a single `/agent` suggestion by replacing the query with the agent name;
the plugin never submits input or makes model calls. Filesystem writes
are restricted by implementation to its session data, global model preferences
and plugin settings; this is not a sandbox claim. The plugin does not change
permissions or register tools. Project definitions can contain arbitrary instructions; they
are activated only by selection, not automatically on entry.

## Portability

Discovery includes shared `.agents/agents` and native Maki locations at
both global and project scope. Project definitions override global ones;
Maki-specific definitions override shared ones within the same scope.
Explicit extra directories retain their existing priority between global
and project definitions. Skills use the native Maki mechanism, not a
second catalogue. Shared directory conventions do not imply compatibility
with every harness's manifest or permissions. Do not ignore unsupported
security-related fields to make a foreign agent appear compatible.

The picker abbreviates paths under the current home directory to `~` for
presentation only. Discovery, persistence and logs retain the actual paths.

Local model preferences are applied after persona discovery, in memory,
without modifying source definitions or snapshots. The Maki config's
`agent-models.json` accepts only model/thinking overrides, independently for
each field. Invalid preferences block custom selection; native default
sessions remain available. No provider-specific settings are hardcoded.
Shift+Tab opens Settings inside the picker (also with an empty catalogue)
without changing the query, filter or selected row; Escape returns to the
picker. Settings enlarges its host window, uses a sectioned list of rows with
values, describes the selected row below, and reserves a separate status area
for Saved, Warning and Error messages so feedback never mixes with settings.
Tab opens a configuration view inside the picker, using the native available
model catalogue. The byte-capped search query edits and deletes on UTF-8
boundaries, and Settings rows measure display cells so values stay visible in
narrow windows. Saving replaces only the selected profile and refreshes the
in-memory catalogue; Escape cancels. No call to model.set or session.new is
made by the configuration view. For models other than the focused one, the
native API does not expose a full effort list; Maki resolves requested levels.

## Repeat-agent shortcut

The repeat shortcut is a single chord, `<C-n>`, bound in normal and insert
modes when enabled. Ctrl+n is free in Maki's chat input (Ctrl+n is only the
new-session key inside Maki's pickers, which take keys first) and is forwarded
by terminal multiplexers such as TuiOS, which capture Alt+n. A chord does not
type text, so it acts with any draft and needs no draft check, timer or
temporary binding. The same action is registered as `/agent-new` so users who
cannot use the chord can still repeat the focused agent's session.

The repeat action reads the focused session id with `maki.session.current()`,
loads its persona snapshot, and then resolves the agent. A native session
without a snapshot opens the picker via the same path as `/agent`. A custom
snapshot is looked up by exact agent name in the discovered catalogue, never
through partial matching, then follows the same `/agent <name>` selection path.
Removed agents, damaged snapshots and invalid preferences report the existing
errors and create no session.

The shortcut is enabled by default and can be disabled in Settings so a key
that a user or terminal wrapper already binds elsewhere does not collide.
Enabling binds the chord with `unique = true`, then saves settings. If the key
is already bound, no binding is installed, the existing binding is untouched,
and Settings reports the conflict with the owning plugin name. A failed or
throwing save removes the newly installed binding; if that removal also fails,
the error reports the remaining binding and that reload is required.
Disabling saves first, then removes only a binding installed by this shortcut;
a failed or throwing save keeps the old binding. If removal fails after a
successful save, the setting is not reported as applied: Settings shows an
error that the binding remains active until reload and the session keeps its
previous enabled state. The settings row reports the effective binding when it
differs from the saved setting. A startup bind failure is logged and shown as an error
in Settings without breaking `/agent` and without needing `session_read`.

Settings live in `agent-settings.json` under the Maki config directory, separate
from `agent-models.json`. The only setting is the boolean `repeat_agent`;
missing or `{}` means enabled, and disabling writes `{"repeat_agent": false}`.
Unknown fields and non-boolean values are rejected. Invalid files fall back to
enabled with an error, which an explicit toggle can replace. Other Maki
processes read the setting at startup and need `/reload` to apply a change.

## Failure behavior

Invalid definitions do not become agents. Duplicate names in a directory
are blocked. Once a name is blocked by an invalid definition or duplicate,
later roots cannot unblock it with a valid definition. The host requires a
blank session to open focused. The plugin immediately
persists its persona, without submitting a prompt, then confirms activation.
If writing fails, the new tab remains visible with an error; no session is
deleted. A temporary in-memory failure marker prevents treating activation
as successful in the running process, keeps the failed status indicator when
the session regains focus, and makes repeat reject that session instead of
treating it as native. No previous session is modified.
Atomic creation plus persona attachment is not a native API guarantee;
wait for confirmation before entering the first message.

Native model resolution, skill discovery and permission enforcement are
outside the plugin. The host can fall back on model selection; the plugin
does not claim to enforce a model allowlist. Missing state denotes a normal session; existing but unreadable or damaged
snapshots validate against the same agent-name rules and produce an error hint
and error status indicator. A removed snapshot cannot be distinguished
from a normal session without additional native metadata. That limitation,
and activation timing, require live validation.

Completion decorates the chat input only while the draft starts with
`/agent ` and the cursor is at the end. Catalogue names are discovered once when
the input enters the mode and cached until it leaves; keystrokes only filter the
cached list. `input_decorate` race failures (`nil, err`) are ignored at debug
level and callback errors are logged once; typing is never interrupted. Revoking
`session_read` removes `data.text` from `InputChanged`, so suggestions silently
disable while picker and partial selection keep working.

Right is bound in insert mode. A single suggestion appends a dimmed
`· → to autocomplete` hint when it fits the suggestion width; lists and empty
results never show it, because Right does nothing there. It acts only when the draft is
`/agent <query>` with the cursor at the end and the query resolves to exactly
one agent that differs from the typed text (the same case Enter would select).
The edit is `strict` against the key's input version. In every other case, or
when the edit fails, discovery errors or the event lacks input data, the key
falls back to Maki's native cursor movement; the fallback runs at most once. The
binding shadows other plugins' global insert-mode Right bindings, per Maki's
key resolution. Tab is not used: the native `/` command palette takes keys
before global bindings and uses Tab to complete the command name.

## Non-goals

Subagent delegation, workflow orchestration, automatic prompting, skill
installation, hard tool restrictions and cross-harness integration. Those
are distinct capabilities, not requirements of an interactive agent picker.

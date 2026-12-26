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
| shortcut | Bind the configurable leader and the temporary `leader` then `n` sequence |
| settings_picker | Capture, reset and display the repeat-agent shortcut inside `/agent` |
| model_picker | Configure a selected agent from Maki's available models without switching sessions |
| state | Store and read one immutable persona snapshot per session |
| session | Open a fresh native session, snapshot persona before interaction |
| matcher | Rank catalogue names by literal case-insensitive substring (exact, prefix, substring) |
| picker | Size, filter and navigate a compact local list using Maki UI |
| completion | Parse `/agent <query>` drafts, draw dimmed input marks and accept a single suggestion with Right; cached catalogue discovery per mode entry |
| maki_agents | Register commands, prompt hint, focus and input events |

Definitions are ordinary text parsed with the native YAML decoder.
Local preferences use the native JSON decoder and JSON Schema validator,
which preserve null and array identity before semantic validation.
A selected definition is snapshotted locally; no other persona enters the
model context. The prompt hint is a session-scoped aggregate contribution,
not a replacement for the host system prompt. It preserves native prompt
construction and tool instructions. Each session has a title and status
indicator. Maki's normal session resume is the intended resume path.

The plugin requests read/write filesystem, session creation, session read,
input and agent permissions. Session read is used to read the chat input draft
for inline `/agent` suggestions and to check that the draft is empty before a
typing leader key in insert mode acts; drafts are not stored, sent or logged.
Input and agent are required by Maki's `input_edit`, used only when Right
accepts a single `/agent` suggestion by replacing the query with the agent name;
the plugin never submits input or makes model calls. Filesystem writes
are restricted by implementation to its session data and global model and
shortcut settings; this is not a sandbox claim. The plugin does not change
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
picker. Tab opens a configuration view inside the picker, using the native available
model catalogue. Saving replaces only the selected profile and refreshes the
in-memory catalogue; Escape cancels. No call to model.set or session.new is
made by the configuration view. For models other than the focused one, the
native API does not expose a full effort list; Maki resolves requested levels.

## Repeat-agent shortcut

The plugin binds the configured leader in normal and insert modes. Pressing it
saves the current draft, temporarily binds `n`, and starts a one-second timer.
`n` clears the pending state; if the draft changed it falls back natively,
otherwise it opens a new session with the focused session's agent. Timeout or
a second leader removes the temporary `n` binding; a second leader also falls
back so `Space Space` types a space. While no leader is pending, `n` is never
bound and normal typing never passes through Lua. In insert mode a leader that
types text (a single character or `<Space>`) acts only with an empty draft;
chords (`<C-…>`, `<M-…>`) act with any draft. Normal mode has no draft
restriction. The second key is fixed to `n`; arbitrary sequences are out of
scope.

The repeat action reads the focused session id with `maki.session.current()`,
loads its persona snapshot, and then resolves the agent. A native session
without a snapshot opens the picker via the same path as `/agent`. A custom
snapshot is looked up by exact agent name in the discovered catalogue, never
through partial matching, then follows the same `/agent <name>` selection path.
Removed agents, damaged snapshots and invalid preferences report the existing
errors and create no session.

Rebinding binds the new leader (trying `unique = true`, then retrying without it
and warning with the owning plugin name, plus a static warning list for
documented native shortcuts), saves settings, and only then removes the old
binding. A failed save removes the new binding and keeps the old one. The same
key is not rebound. A startup bind failure is logged and shown as an error in
Settings without breaking `/agent`; a startup bind needs `session_read` because
the default leader types text.

Settings live in `agent-settings.json` under the Maki config directory, separate
from `agent-models.json`. Only `leader` is accepted, as a string key validated
after `maki.keymap.normalize`. Reserved keys (`<C-c>`, `<C-z>`, `<Paste>`,
`<Esc>`, `<CR>`, `<BS>`), `<Right>`, letters, digits, `/`, `!`, multibyte text
and unsupported named keys are rejected; `<Space>`, other punctuation, chords
and function keys are allowed. Missing files use `<Space>`; invalid files use
the default with an error. Reset writes `{}`. Other Maki processes see a new
leader only after `/reload`.

## Failure behavior

Invalid definitions do not become agents. Duplicate names in a directory
are blocked. The host requires a blank session to open focused. The plugin immediately
persists its persona, without submitting a prompt, then confirms activation.
If writing fails, the new tab remains visible with an error; no session is
deleted. A temporary in-memory failure marker prevents treating activation
as successful in the running process. No previous session is modified.
Atomic creation plus persona attachment is not a native API guarantee;
wait for confirmation before entering the first message.

Native model resolution, skill discovery and permission enforcement are
outside the plugin. The host can fall back on model selection; the plugin
does not claim to enforce a model allowlist. Missing state denotes a normal session; existing but unreadable or damaged
snapshots produce an error hint. A removed snapshot cannot be distinguished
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
when the edit fails, the key falls back to Maki's native cursor movement. The
binding shadows other plugins' global insert-mode Right bindings, per Maki's
key resolution. Tab is not used: the native `/` command palette takes keys
before global bindings and uses Tab to complete the command name.

## Non-goals

Subagent delegation, workflow orchestration, automatic prompting, skill
installation, hard tool restrictions and cross-harness integration. Those
are distinct capabilities, not requirements of an interactive agent picker.

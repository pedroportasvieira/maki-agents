<div align="center">

<img src="docs/assets/banner.gif" alt="maki-agents — reusable agents for your terminal, with an animated demonstration" width="100%">

[![CI](https://github.com/pedroportasvieira/maki-agents/actions/workflows/ci.yml/badge.svg?event=pull_request)](https://github.com/pedroportasvieira/maki-agents/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pedroportasvieira/maki-agents?sort=semver)](https://github.com/pedroportasvieira/maki-agents/releases)
[![License](https://img.shields.io/github/license/pedroportasvieira/maki-agents)](LICENSE)
[![Maki](https://img.shields.io/badge/Maki-plugin-689d6a)](https://maki.sh/)
[![Lua](https://img.shields.io/badge/Lua-Luau-617dc1)](https://maki.sh/docs/lua-api/)

**Create reusable specialists. Choose a model for each. Start a fresh conversation.**

[Features](#features) · [Installation](#installation) · [Quick start](#quick-start) · [Configuration](#configuration) · [Agent discovery](#agent-discovery) · [FAQ](#faq) · [Contributing](#contributing)

</div>

## What is maki-agents?

[maki-agents](https://github.com/pedroportasvieira/maki-agents) is a lightweight
plugin for [Maki](https://maki.sh/) that lets you turn Markdown personas into
selectable, interactive agents. Use it to keep a product manager, developer, reviewer,
or any other specialist available wherever you work, without copying prompts
into every new conversation.

Unlike a delegated subagent, a selected agent is your **primary conversation
partner**. It uses Maki's own session, models, tools and permissions. You can
switch roles by opening a new chat without repurposing the existing one.

## Features

- **Agent picker** — type `/agent`, search your catalogue, and open a fresh chat.
- **Partial selection and inline suggestions** — type `/agent rev` and press
  Enter to open a unique match, or see dimmed candidate suggestions in the chat
  input while typing. Press → to complete a single suggestion (the ghost text
  hints `→ to autocomplete`).
  Ambiguous queries open the picker pre-filtered and ranked.
- **Per-agent model and reasoning** — choose available models in the picker;
  preferences are saved locally, separately from your personas.
- **Repeat agent shortcut** — press Ctrl+n (`<C-n>`) to start another
  conversation with the focused session's agent, or run `/agent-new`. Native
  sessions open the picker instead. Toggle the shortcut in Settings if it
  conflicts.
- **Portable definitions** — use ordinary Markdown, optional YAML frontmatter,
  shared global or project folders, and Maki-specific overrides.
- **Native sessions** — each chat has its own saved persona and an active-agent
  status indicator. Resume using Maki's session selector.
- **Native skills** — use Maki's existing Agent Skills discovery and loading.
- **Small footprint** — no extra LLM requests for discovery or configuration,
  no separate runtime, no additional runtime dependencies.

### A look at the interface

The animated banner shows the workflow in motion. Explore the real interface in more detail below.

| Screenshot | What it shows |
| --- | --- |
| <img src="docs/assets/agent-picker.webp" alt="Maki agent picker showing the default session and six custom agents" width="540"> | **1. Discover your agents**<br>Run `/agent` to browse the available personas. Type to filter the catalogue, use the arrow keys to navigate, and press Enter to open a new session. |
| <img src="docs/assets/agent-suggestions.webp" alt="Maki chat input with /agent typed and dimmed suggestions default, architect, code-reviewer and +4" width="540"> | **2. See suggestions as you type**<br>Type `/agent ` in the chat input to see dimmed candidate names; `+4` counts the remaining matches. Keep typing to narrow them, or press Enter to open the picker. |
| <img src="docs/assets/agent-autocomplete.webp" alt="Maki chat input with /agent dev completed by dimmed ghost text to developer, followed by the hint → to autocomplete" width="540"> | **3. Autocomplete a single match**<br>When only one agent matches, its name appears as ghost text with a `→ to autocomplete` hint. Press → to complete it, then Enter to open the session. |
| <img src="docs/assets/model-picker.webp" alt="Developer agent configuration showing model search results for opus-5" width="540"> | **4. Choose a model**<br>Highlight a custom agent and press Tab. Search Maki's available models and choose the model for that specialist. This example configures the `developer` agent. |
| <img src="docs/assets/thinking-picker.webp" alt="Developer agent thinking configuration with high highlighted" width="540"> | **5. Configure reasoning**<br>Choose the requested thinking level when applicable. Here, `high` is highlighted for the developer agent. Maki resolves the supported levels for the selected model. |
| <img src="docs/assets/agent-settings.webp" alt="Maki agent Settings screen showing the Repeat agent shortcut toggle, description and saved status message" width="540"> | **6. Configure plugin settings**<br>Press Shift+Tab in the agent picker to open Settings. Toggle the repeat-agent shortcut between Enabled and Disabled; changes apply immediately and messages appear in a separate status area. |
| <img src="docs/assets/active-agent.webp" alt="Product manager conversation with agent:product-manager visible in the Maki status bar" width="540"> | **7. Start a focused conversation**<br>Open a fresh session with your chosen persona. The `product-manager` agent responds in its own role, and the status bar identifies the active agent. |

*Real Maki screenshots. Models, usage statistics and appearance depend on your local environment. Paths inside your home directory are displayed using `~` by the plugin.*

## Installation

### 1. Prerequisites

- [Maki 0.7.3+](https://maki.sh/).

### 2. Add the package

Open Maki's global configuration file (usually
`~/.config/maki/init.lua`). Add this declaration, or add its entry to your existing
`maki.pack.add` list.

~~~lua
maki.pack.add({
    {
        src = "https://github.com/pedroportasvieira/maki-agents",
        version = "main",
    },
})
~~~

Restart Maki and review the package installation and permission prompts.
The plugin requests filesystem read/write, session creation, session read,
input and agent permissions. Session read is used only to read the chat input
draft while it starts with `/agent ` to draw inline suggestions; drafts are
not stored or sent. Input and agent are required by Maki to edit the chat
input; they are used only when → accepts a single `/agent` suggestion. The
plugin never submits input or calls a model. It does not request shell
execution or network access. If `session_read` is revoked, inline suggestions
and → completion are disabled; if `input` or `agent` is revoked, only
→ completion is disabled. The picker, partial `/agent` selection, `/agent-new`
and the repeat shortcut keep working.

No custom loader or agent directory configuration is required.

### 3. Update or pin a release

To update a package tracking main, run:

~~~text
/packupdate maki-agents
~~~

For reproducible installations, replace main with an exact tag from
[GitHub Releases](https://github.com/pedroportasvieira/maki-agents/releases)
(e.g. `v0.4.0`). Maki's lockfile takes precedence over version: when changing a
pin, remove only this package's entry from `pack-lock.json`, then restart.
See [Maki's package documentation](https://maki.sh/docs/packages/) for
installation, locking and permission details.

## Quick start

### Create your first agent

Create a shared global agent so it is available from every project:

~~~sh
mkdir -p ~/.agents/agents
~~~

Save the following as `~/.agents/agents/product-manager.md`:

~~~markdown
---
name: product-manager
description: Prioritize product outcomes and define requirements
---

You are a product manager. Clarify user needs and business goals,
prioritize opportunities, define measurable outcomes, and translate
requirements into actionable work for engineering.
~~~

The example works without any additional skills or model configuration.
You can also use plain Markdown without frontmatter; the filename becomes
the agent name. See the [complete example](examples/agents/product-manager.md).

### Start a conversation

Open Maki in your project and run:

~~~text
/agent
~~~

Search for product-manager, press Enter, wait for the activation notification,
and start chatting. You can also type `/agent prod` and watch the dimmed inline
suggestion describe what Enter will do. Search in the picker is ranked: exact
matches first, then name prefixes, then substrings (case-insensitive). Look for `agent:product-manager` in the session status bar.

| Command | Action |
| --- | --- |
| `/agent` | Open the agent picker |
| `/agent product-manager` | Open a new session directly with product-manager |
| `/agent rev` | Open a unique partial match directly; ambiguous queries open a pre-filtered ranked picker |
| `/agent default` | Open a normal Maki session |
| `/agent-new` | Repeat the focused session's agent; a native session opens the picker (same action as Ctrl+n) |

| Key | Action |
| --- | --- |
| Type / paste | Filter by name (case-insensitive) |
| Up / Down, Ctrl+P / Ctrl+N | Navigate |
| Home / End | Jump to first / last item |
| Enter | Open the selected agent |
| Tab | Configure the selected custom agent |
| Shift+Tab | Open Settings (repeat-agent shortcut) |
| Backspace / Ctrl+U | Edit / clear search |
| Esc | Close or cancel |

## Configuration

### Configure the model and reasoning in Maki

1. Open `/agent` and highlight a custom agent.
2. Press Tab, then search and select a model from Maki's available catalogue.
3. Choose a reasoning effort if applicable and press Enter to save.
4. Back in the agent picker, confirm the displayed settings, then open the agent.

The configuration uses Maki's available authenticated model catalogue and model
policy. If no models appear, check the native model picker and reopen the editor.

- **Reset to agent defaults** removes local overrides and restores the
  definition's settings.
- **Inherit Maki model** explicitly uses the host's default model.
- **Escape** cancels an unfinished edit without saving.
- Editing a profile does not create a chat or alter an existing session.

Reasoning options are model-specific. For the currently focused model,
the plugin can show its native choices; for other models it presents requested
effort names that Maki resolves when the new session opens. Models known not to
support thinking skip that step. Check the effective native model and reasoning
in the new session; Maki may fall back if a requested model is unavailable.

### Repeat the current agent (shortcut and Settings)

Press Ctrl+n (`<C-n>`) to open a new, blank session using the focused session's
agent, with the same prompt, model/thinking preferences and status indicator as
`/agent <name>`. A native session without an agent opens the agent picker
instead. Removed agents, damaged session state and invalid preferences report
the same errors as `/agent <name>` and create no session; the existing
conversation is never modified.

- Ctrl+n works in normal and insert mode with any draft, because a chord does
  not type text. If it conflicts with your own binding or terminal wrapper,
  disable it in Settings and use `/agent-new` instead.
- Open `/agent` and press Shift+Tab to open Settings; Escape returns to the
  picker with the search and selection unchanged. The Settings screen groups
  settings into sections, shows each value on its own row, describes the
  selected entry below, and keeps success, warning and error messages in a
  separate status area.
- Select `Repeat agent shortcut` and press Enter to toggle it between Enabled
  and Disabled. Changes apply immediately without reload. If Ctrl+n is already
  bound, the existing binding is left untouched and Settings reports the
  conflict with the owning plugin name; use `/agent-new` until it is free.
- The screen is a list, ready for additional settings later.

Settings are stored atomically in `agent-settings.json` under Maki's global
configuration directory (usually `~/.config/maki/agent-settings.json`);
`agent-models.json` is not touched. Manual editing is optional:

~~~json
{"repeat_agent": false}
~~~

A missing file or `{}` keeps the shortcut enabled. Invalid settings fall back
to enabled with an error in Settings and the log; an explicit toggle can
replace an invalid file. Other running Maki processes read the setting at
startup, so run `/reload` there to apply a change.

### Agent definition format

The Markdown body defines the role. All frontmatter fields are optional.

| Field | Description |
| --- | --- |
| name | Lowercase letters, digits and hyphens; defaults to filename |
| description | Short description shown in the picker |
| mode | Only primary is supported |
| model | Native Maki model specification, or inherit |
| thinking | Native thinking setting, or inherit |
| skills | List of native skill names relevant to the agent |

Unknown fields, including tool and permission restrictions, are rejected.
Skills are recommendations, not an access-control mechanism or an installer.

For shared libraries, prefer omitting model and thinking from the persona,
and set them locally in the picker instead.

<details>
<summary>Advanced: manage model preferences as a file</summary>

Preferences are stored atomically in `agent-models.json` under Maki's global
configuration directory, usually `~/.config/maki/agent-models.json`.
Manual editing is optional.

~~~json
{
  "product-manager": {"model": "provider/model", "thinking": "medium"},
  "reviewer": {"thinking": "high"}
}
~~~

Precedence, per field: **local preference → agent frontmatter → native Maki
default**. An omitted setting preserves the definition's value; inherit
explicitly selects the native default. Unknown agent names are allowed so
preferences survive library changes.

The file is reloaded when the catalogue opens and before saving, preserving
unrelated profiles. Concurrent writes from separate Maki processes are not locked.
Only JSON objects with string model/thinking settings are supported; nulls,
arrays, blank or malformed files are rejected. Invalid preferences block custom
agent selection with an error; `/agent default` remains available.

If you used the unreleased YAML preview, back up `agent-models.yaml` outside
the configuration directory and reconfigure through the picker.

</details>

## Agent discovery

Place definitions where they make sense for your workflow. No configuration is
needed for the standard paths.

| Priority (low → high) | Directory | Scope |
| --- | --- | --- |
| 1 | `~/.agents/agents/` | Shared global |
| 2 | `<Maki config>/agents/` | Maki global (usually `~/.config/maki/agents/`) |
| 3 | Explicit extra directories | External libraries |
| 4 | `<project>/.agents/agents/` | Shared project |
| 5 | `<project>/.maki/agents/` | Maki project |

Later definitions override earlier ones with the same name. Duplicate names
within a directory and invalid overrides are blocked and logged. A blocked
agent name stays blocked in later roots, even if a later definition is valid.
Only direct Markdown files are scanned. The project root is the Git root, or the working
directory outside Git (excluding the user's home). Missing optional directories
are normal.

Shared paths are a portability convention, not a guarantee of interoperability
with every harness. Other harness-specific agent directories are not imported.

### Skills

Install skills through [Maki's native Agent Skills mechanism](https://maki.sh/docs/skills/).
It supports shared `~/.agents/skills/` and `.agents/skills/` plus Maki-specific
`~/.config/maki/skills/` and `.maki/skills/` paths, among others. To recommend an
installed skill to a specialist, add its name to the definition:

~~~yaml
skills:
  - product-management
~~~

The plugin does not implement a separate skill catalogue or restrict which
tools a persona may use.

<details>
<summary>Advanced: additional libraries and project settings</summary>

For nonstandard external directories, replace the basic package declaration
with the following custom loader:

~~~lua
maki.pack.add({
    {
        src = "https://github.com/pedroportasvieira/maki-agents",
        version = "main",
        data = {
            directories = { "/absolute/path/to/shared/agents" },
            project_agents = false,
        },
    },
}, {
    load = function(package)
        require("maki_agents").setup(package.spec.data)
    end,
})
~~~

Use `project_agents = false` to disable both project agent locations.
Leave it enabled (or omit it) to discover project agents normally.

Symlinked Markdown definitions work when Maki can read their targets.
Relative persona references are interpreted from the discovered definition
directory, not a guaranteed resolved symlink target. Keep referenced documents
accessible there or provide explicit paths. The plugin does not expand or execute
includes. Use one package declaration, not both.

</details>

## FAQ

**Why is my agent missing?** Open `/agent` and check the listed directories in
the empty catalogue, verify the .md extension, and consult the Maki log for
invalid fields, duplicates or filesystem errors. Definitions are scanned afresh;
you do not need to restart Maki after editing them.

**Does changing an agent affect old chats?** No. A snapshot of the selected
persona is stored in the new session. Changes affect future sessions; resume
old ones with Maki's session picker. Disabling or removing the plugin removes
its prompt contribution even for existing sessions.

**Is an agent a sandbox?** No. Personas guide behavior but do not enforce tool
restrictions. Maki controls authorization. Only select trusted project
definitions, and never store credentials in agent files.

**Can agents delegate to each other?** This plugin is for interactive primary
agents, not autonomous delegation or workflow orchestration. Use Maki's own
capabilities for those use cases.

**How do I uninstall?** Remove the package declaration from the global
`init.lua`, reload Maki, and run `/packdel maki-agents` to remove the inactive
package. Local preferences (`agent-models.json`), plugin settings
(`agent-settings.json`) and agent definitions are separate; remove them only if
you no longer want them.

## Project status

The plugin is pre-1.0. Automated tests cover the parser, discovery, preferences,
plugin settings, the repeat-agent shortcut and command, session snapshots and
picker behavior using a fake Maki host. They do not prove native TUI, provider
or permission compatibility. Full live validation remains
open; see the [validation status](docs/validation.md) and
[interactive smoke procedure](docs/agent-smoke-test.md).

Coverage is measured for Lua plugin source in pull-request CI using
[LuaCov](https://lunarmodules.github.io/luacov/). Open the CI badge to find
the latest PR run, its summary and downloadable report. It is not a percentage
badge for the main branch and does not measure native Maki execution.

## Contributing

Issues, bug reports, documentation improvements and focused pull requests are
welcome. For a bug report, include the Maki version, plugin version/commit,
OS, reproduction steps and relevant redacted logs or screenshots.

1. Fork and clone the repository.
2. Branch from main using the required `type/description` convention (for example,
   `feature/model-search`, `bugfix/agent-discovery`, or `docs/install-guide`).
3. Make a focused change, add tests and update documentation as needed.
4. Run the tests and increment `VERSION` according to the release policy.
5. Open a pull request targeting main.

Run from the repository root with Lua 5.4 and Python 3:

~~~sh
lua5.4 tests/run.lua
python3 -m unittest discover -s tests -p 'test_version.py'
find lua plugin tests -name '*.lua' -exec sh -c 'for f do luac5.4 -p "$f" || exit 1; done' sh {} +
~~~

Read [CONTRIBUTING.md](CONTRIBUTING.md) for branch naming, review and release rules,
and [validation.md](docs/validation.md) for coverage and live test instructions.

[Report a bug](https://github.com/pedroportasvieira/maki-agents/issues/new) ·
[Browse issues](https://github.com/pedroportasvieira/maki-agents/issues) ·
[Open a pull request](https://github.com/pedroportasvieira/maki-agents/pulls)

## Documentation

| Guide | Description |
| --- | --- |
| [Architecture](docs/architecture.md) | Design, permissions, session semantics and boundaries |
| [Validation](docs/validation.md) | Automated checks, coverage and live compatibility |
| [Interactive smoke test](docs/agent-smoke-test.md) | Reproduce discovery, configuration and session behavior |
| [Contributing](CONTRIBUTING.md) | Contributor and branch rules |
| [Releases](docs/releases.md) | Versioning, updates and publishing |
| [Example agent](examples/agents/product-manager.md) | A reusable Markdown persona |

## License

[maki-agents](https://github.com/pedroportasvieira/maki-agents) is open source
under the [MIT License](LICENSE).

This is an independent community plugin for Maki.

[Back to top](#what-is-maki-agents)

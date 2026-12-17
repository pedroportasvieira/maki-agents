# maki-agents

Primary agent support for [Maki](https://maki.sh/). Define reusable personas in
Markdown, select an agent from the terminal UI and interact with it in a fresh
primary conversation.

**Status:** initial implementation; real Maki compatibility is not yet
verified. See [validation](docs/validation.md).

## Installation

Add the following to the global Maki `init.lua` (usually
`~/.config/maki/init.lua`):

```lua
maki.pack.add({ "https://github.com/pedroportasvieira/maki-agents" })
```

Restart Maki or use its reload flow. Review the package and permission prompts.
For testing an unmerged revision use a disposable config and specify the branch
or commit in the package's `version` field. Maki's lockfile takes precedence;
see [Lua packages](https://maki.sh/docs/packages/).

### Updates and releases

Run `/packupdate maki-agents` in Maki to update a package that tracks `main`.
The project publishes a SemVer tag and GitHub Release on every merge to
`main`. Pin a specific release with `version = "v0.1.0"` once available;
changing an existing pin requires updating its lockfile entry. See the
[release policy](docs/releases.md) and [GitHub Releases](https://github.com/pedroportasvieira/maki-agents/releases).

## Usage

Create `~/.agents/agents/researcher.md` (shared global) or
`~/.config/maki/agents/researcher.md` (Maki-specific global):

```markdown
---
name: researcher
description: Research and compare alternatives
mode: primary
# model: provider/model
thinking: high
skills:
  - research
---

You are a research specialist. Investigate credible sources and explain
uncertainty. Ask clarifying questions before concluding.
```

Start Maki as usual. Use:

| Command | Behavior |
| --- | --- |
| `/agent` | Select an agent in a compact, searchable picker |
| `/agent researcher` | Start a new session with that agent |
| `/agent default` | Start a new normal Maki session |

Type to filter by name (case-insensitive); use Up/Down or Ctrl+P/Ctrl+N,
Enter to open, Backspace to erase, Ctrl+U to clear, and Escape to cancel.
If no custom agents are found, the picker shows a separate help section
with full search paths and directory status, without a search box or counts.
Long paths wrap; use Up/Down (or Home/End) to scroll the help section if
necessary. Enter still opens a normal Maki session. Discovery errors are
also logged. Model and persona details appear only for a custom selection.

The existing conversation is not repurposed. Maki's session picker resumes
previous chats. Selected agents contribute only their persona and suggested
skill names to their own session; other agent definitions are not sent to
the model. The plugin does not make model requests or register LLM tools.

### Discovery and external libraries

Agents are read afresh when opening the picker or selecting a name. The
default installation needs no additional Lua configuration.

| Precedence (low to high) | Agent directory | Scope |
| --- | --- | --- |
| 1 | `~/.agents/agents/` | Shared global |
| 2 | `<Maki config>/agents/` (usually `~/.config/maki/agents/`) | Maki global |
| 3 | Optional configured directories, in order | External libraries |
| 4 | `<project>/.agents/agents/` | Shared project |
| 5 | `<project>/.maki/agents/` | Maki project |

Project paths are relative to the Git root, or the working directory outside
Git (not the user's home). Only direct Markdown files are scanned. The home
and Maki config paths come from native APIs, not fixed user paths.

Later valid definitions take precedence over earlier ones. Duplicate names
within a directory and invalid overrides are blocked and reported in the log.
Missing standard directories are normal, not errors. The picker displays
source scope and selected model/thinking. Project personas are not activated
automatically; select only definitions you trust. Set `project_agents = false`
to disable both project agent locations.

The shared paths are a portability convention, not a standardized agent
manifest. For interoperability use the common Markdown persona format and
supported frontmatter fields. The plugin does not auto-import other harnesses'
private directories or silently ignore their tool/permission restrictions.
Use Maki-specific definitions when a persona requires Maki-only settings.

Skills remain entirely managed by Maki. Its native discovery already covers
`~/.agents/skills/`, `~/.config/maki/skills/`, `.agents/skills/`,
`.maki/skills/` and additional compatibility paths. See
[Maki skill discovery](https://maki.sh/docs/skills/). Do not duplicate its
skill scanning or loading in this plugin.

### Optional external libraries

The custom package loader remains available for nonstandard directories,
but is not needed for shared or Maki-specific paths:

```lua
maki.pack.add({
    {
        src = "https://github.com/pedroportasvieira/maki-agents",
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
```

Use one package declaration, not both examples. Relative persona references
are interpreted by the model from the original definition directory; the
plugin does not expand or execute includes. Symlinked Markdown definitions
are supported when the host can read their targets; relative references
are based on the discovered path, not a guaranteed resolved symlink target.
Keep referenced resources accessible at that path or provide explicit paths
in the persona. A plain Markdown file without frontmatter is supported
(the filename supplies the name).

### Manifest

| Field | Meaning |
| --- | --- |
| name | Lowercase letters, digits and hyphens; defaults to filename |
| description | Optional single-line picker description |
| mode | Optional; only `primary` is supported |
| model | Optional Maki model spec; omit or use `inherit` for Maki's default behavior |
| thinking | Optional native Maki thinking setting; omit or use `inherit` |
| skills | Optional sequence of native skill names, recommended to the selected persona |

The Markdown body is the persona. Unknown fields are rejected, including
tool and permission fields: prompt text is not a security boundary. Skill
names are advisory, not a filter or auto-install mechanism. Install actual
Agent Skills using [Maki's native discovery paths](https://maki.sh/docs/skills/).
Maki resolves model and thinking settings; an unavailable model may fall
back according to its own session behavior.

### Local model preferences

Keep shared personas independent of provider choices. Open `/agent`,
highlight a custom agent and press Tab (configure). Search and select a
model from Maki's own available catalogue, then choose a reasoning effort
when applicable. Enter saves the final selection; Escape cancels without
writing. The picker returns to the same agent and displays the saved
effective settings. "Reset to agent defaults" removes its local overrides;
"Inherit Maki model" uses the host's default model instead.

The model list comes from `maki.model.available()` (authenticated providers
and the native model policy), not a separate provider catalogue. An empty
list may mean the native discovery has not finished; reopen the editor to
refresh. No session is created or modified while configuring an agent.
For the focused model the UI can use its native thinking options; otherwise
it offers requested effort names and lets Maki resolve them when opening
the new session. Models known not to support thinking skip the effort step.

The plugin saves preferences atomically in `agent-models.json` in the Maki
global config directory (usually `~/.config/maki/agent-models.json`).
No manual editing is needed. The equivalent optional file format is:

```json
{
  "researcher": {"model": "provider/model", "thinking": "medium"},
  "reviewer": {"thinking": "high"}
}
```

Keys are discovered agent names. Only `model` and `thinking` are supported.
Each specified field overrides the selected definition's frontmatter;
omitted fields keep the definition's setting, and `inherit` explicitly
clears a definition setting to use Maki's native default. Unknown agent
names are permitted so preferences survive library changes. The file is
read afresh by `/agent`; the picker displays the effective values. Existing
sessions and persona files are untouched. No custom loader is required.

An absent file is normal. JSON objects and string values are required;
nulls, arrays (even empty ones), and blank files are invalid. If you tested
the unreleased YAML preview, back up `agent-models.yaml` outside the config
directory and reconfigure the agents in the UI; the plugin will not silently
ignore it when the JSON file is absent. Invalid or unreadable preferences block custom
agent selection with a visible error instead of silently ignoring the
intended model. `/agent default` still works. Model identifiers and supported
thinking levels are resolved by Maki, which may fall back on unavailable
models; verify the native session indicator. This is a Maki-local
configuration, not a cross-harness standard. The file is reloaded before
saving, preserving unrelated profiles; simultaneous writes from separate
Maki processes are not locked.

### Session semantics

The selected persona is snapshotted in Maki's per-session plugin data as
the new blank chat opens. Wait for the activation confirmation before sending
the first message. The plugin never submits that message automatically. Resuming the same chat does not depend on the
original file still existing. Changes apply to new sessions, not existing
snapshots. Native settings, permission prompts, tools, project instructions,
compaction and caching remain controlled by Maki. No separate agent runtime,
delegation, network access, model calls or shell execution is implemented by
the plugin.

Plugin data is local and can contain persona text. Do not store credentials
or secrets in agent definitions. Only select trusted project definitions.
Removing the plugin also removes its prompt contribution; do not assume an
old session retains the role when the plugin is disabled.

## Development

See [architecture](docs/architecture.md), [validation](docs/validation.md)
and [contributing](CONTRIBUTING.md). The repository uses Lua compatible with
Maki's Luau runtime, without external runtime dependencies.

Licensed under the [MIT License](LICENSE).

# Visual assets

The README banner preserves the original branding and embeds a real animated Maki v0.7.4 terminal capture on the right, demonstrating agent search, model and thinking configuration, and session activation. The original SVG remains available as an alternative.

The six WebP screenshots are real Maki captures supplied by the maintainer. The previous SVG interface previews remain available as illustrative assets, but are no longer displayed in the main README.

| File | Capture |
| --- | --- |
| `agent-picker.webp` | Agent catalogue with default and custom personas |
| `model-picker.webp` | Developer agent model search |
| `thinking-picker.webp` | Developer agent thinking level selection |
| `active-agent.webp` | Active product-manager conversation and status bar |
| `agent-suggestions.webp` | `/agent ` inline suggestions listing several candidates |
| `agent-autocomplete.webp` | Single `/agent` suggestion with ghost completion and `→ to autocomplete` hint |

The screenshots show the maintainer's configured agents and model catalogue, not bundled agents or guaranteed model availability.

## Capture provenance

| Metadata | Animated banner | Static screenshots |
| --- | --- | --- |
| Maki version | 0.7.4 (visible in the recording) | Exact version not recorded |
| Plugin revision | Exact installed commit not recorded | Exact installed commit not recorded |
| OS | Fedora Linux, isolated Xvfb terminal | Fedora Linux |
| Theme | Maintainer's configured theme (Gruvbox-like); exact theme identifier not recorded | Maintainer's Gruvbox-like theme; exact theme identifier not recorded |

The reproduction baseline is [maki-agents v0.4.1](https://github.com/pedroportasvieira/maki-agents/releases/tag/v0.4.1) (commit `cb03d3bde0c68285a162701064c9183d4dde593b`), the release preceding this documentation change. This is a reference for reproducing the demonstrated workflow, not a verified identification of the installed capture revision.

The two inline suggestion captures were added later, with their metadata
recorded at capture time:

| Metadata | `agent-suggestions.webp`, `agent-autocomplete.webp` |
| --- | --- |
| Maki version | 0.8.0 |
| Plugin revision | `1e84dafcdb4af182a5dbc1552c8b931714dec26f` (branch `feature/agent-inline-completion`, from the Maki package lockfile) |
| OS | Fedora Linux |
| Theme | Maintainer's Gruvbox-like theme; exact theme identifier not recorded |

Both were cropped to the chat input and converted losslessly from PNG to WebP.

These captures demonstrate the interface; they are not a complete live compatibility test. Unrecorded metadata must not be inferred from the current repository revision.

## Refresh the captures

Use an up-to-date Maki build, an approved plugin release, and a disposable
workspace with generic agent names and at least one configured model.
Follow the [interactive smoke procedure](../agent-smoke-test.md).

Capture these states at a readable terminal size, using your preferred theme:

1. /agent with a custom agent highlighted, its model and thinking details
   and keyboard shortcuts visible.
2. Tab configuration showing the available model list and search.
3. Thinking selection and optionally the resulting saved profile.
4. An active agent conversation with the agent indicator visible.
5. `/agent ` in the chat input with several dimmed suggestions.
6. `/agent <prefix>` with a single ghost completion and the
   `→ to autocomplete` hint.

Crop to the relevant modal, remove personal paths and sensitive information
without changing the demonstrated behavior. Use PNG or WebP for static
screenshots, and animated GIF or animated WebP for demonstrations. Preserve
terminal text legibility and check animation size before publishing.
Name assets descriptively and update README links and alternative text.
For new or refreshed captures, record the exact Maki version, installed plugin
commit or release, theme identifier and OS in this file at capture time.
Only label captures as screenshots when taken from a real running Maki
session. Refresh them whenever the displayed interaction changes.

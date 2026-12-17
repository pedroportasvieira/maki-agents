# Visual assets

The README banner preserves the original branding and embeds a real animated Maki v0.7.4 terminal capture on the right, demonstrating agent search, model and thinking configuration, and session activation. The original SVG remains available as an alternative.

The four WebP screenshots are real Maki captures supplied by the maintainer. The previous SVG interface previews remain available as illustrative assets, but are no longer displayed in the main README.

| File | Capture |
| --- | --- |
| `agent-picker.webp` | Agent catalogue with default and custom personas |
| `model-picker.webp` | Developer agent model search |
| `thinking-picker.webp` | Developer agent thinking level selection |
| `active-agent.webp` | Active product-manager conversation and status bar |

The screenshots show the maintainer's configured agents and model catalogue, not bundled agents or guaranteed model availability. Exact screenshot build and theme settings were not independently recorded.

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

Crop to the relevant modal, remove personal paths and sensitive information
without changing the demonstrated behavior, and use PNG or WebP files.
Name them descriptively and update README links and alternative text.
Record Maki version, plugin commit or release, theme and OS in this file.
Only label captures as screenshots when taken from a real running Maki
session. Refresh them whenever the displayed interaction changes.

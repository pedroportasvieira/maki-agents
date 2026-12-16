# Contributing

Keep the plugin focused on native interactive primary-agent selection.
Use the [Maki Lua API](https://maki.sh/docs/lua-api/),
[plugin guide](https://maki.sh/docs/plugins/) and
[package guide](https://maki.sh/docs/packages/) as the integration contracts.

- Use local variables, small modules and explicit error returns. Prefer
  standard Lua compatible with Luau; use the host's YAML, file and UI APIs.
- Check fallible host operations. Never log persona contents or secrets.
- Keep host-specific behavior separate from manifest and discovery logic.
- Request only necessary permissions; do not bypass native authorization.
- Add regression tests for changed behavior and maintain the smoke checklist.
- Keep user documentation accurate about what is implemented and verified.
- Keep commits scoped, open PRs for review, and do not claim live validation
  without evidence. Do not introduce project-specific personas or workflows.
- Increment `VERSION` using the [release policy](docs/releases.md) in every PR.
  CI validates PRs; merging to `main` authorizes automated tagging and publishing.

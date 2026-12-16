# Contributor instructions

Read README.md, docs/architecture.md and docs/validation.md before changing
the plugin. Follow CONTRIBUTING.md, including the mandatory branch naming
convention for all work, before creating any branch.

Use `<type>/<description>` with a lowercase kebab-case description. Allowed
types: `feature`, `bugfix`, `hotfix`, `chore`, `docs`, `refactor`, `test`.
Do not use aliases such as `feat`, `fix`, `ci`, or agent-specific prefixes.
Never push directly to main. The PR CI enforces branch names; do not bypass it.

Maintain generic primary-agent support, small Lua modules, native Maki APIs,
least privilege, and no model calls for catalogue management. Never hard-code
a consumer's agents or workflow. Preserve session identity and existing chats.
Do not simulate tool restrictions with instructions. Update documentation and
tests with behavior changes. Separate mocked tests from live Maki evidence;
report blockers honestly. Every PR must bump VERSION according to
docs/releases.md. Do not merge without
explicit maintainer approval; a merge authorizes the automated release. Do not
publish manual releases or move existing tags.

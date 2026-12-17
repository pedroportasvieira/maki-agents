# Versioning and releases

The project uses [Semantic Versioning](https://semver.org/). The root
`VERSION` file is the single source of truth for stable release numbers
(no leading `v`, prerelease suffix or build metadata).

## Pull requests

Every PR targeting `main` must increment `VERSION` relative to the target
branch. Increment exactly one component and reset lower components:

- **Patch**: backwards-compatible bug fixes, internal changes or documentation.
- **Minor**: backwards-compatible functionality; while the project is
  pre-1.0, use a minor increment for breaking API/manifest changes and document
  them clearly.
- **Major**: incompatible changes once the stable public API is established;
  use 1.0.0 to declare the first stable API.

For example, from 0.1.0 the next valid versions are 0.1.1, 0.2.0 or 1.0.0.
The initial version is 0.1.0. Refresh the branch and bump again if another
PR changes the base version before merge.

The CI workflow runs only on pull requests to main. It validates the [branch naming convention](../CONTRIBUTING.md#branch-naming-required),
the version increment, rejects an already existing tag, checks Lua syntax, and runs the
Lua and version-policy tests. It also collects Lua source line coverage from the
fake-host suite and publishes a summary/report artifact on PR runs. Require the `lua` CI check and up-to-date
branches before merging (repository protection settings are managed
separately). Use PRs for all changes; do not bypass CI with direct pushes.

## Main branch

Every push to main triggers the release workflow, including a PR merge.
It reads VERSION from the exact merged commit and publishes a Git tag
`vMAJOR.MINOR.PATCH` and a GitHub Release with generated release notes.
It does not rerun the test suite or build a package: Maki installs the
tagged source directly. The workflow never moves an existing tag. Rerunning
for the same commit is safe: if the tag exists but the release failed,
it can finish publishing; if both exist, it leaves them unchanged.

The release job needs the repository's GitHub Actions token to have
contents: write permission; no additional secret is required. Tag rules
or organization policies may restrict publishing.

A release identifies a source revision, not a claim that every Maki
version has passed live validation. See [validation](validation.md).
While the plugin is pre-1.0, its interface can change.

## Installed packages

To track merged changes, use `version = "main"` in the global Maki
configuration and run `/packupdate maki-agents` inside Maki.
To pin a release, specify its exact tag (e.g. `version = "v0.1.0"`).
Maki records a commit in `pack-lock.json`; changing the configuration
alone does not replace a locked revision. To move a pinned package to a
different tag, change the version, remove only that package's entry
from the lockfile, and restart Maki, as described in the
[package documentation](https://maki.sh/docs/packages/).
Review update and permission prompts before accepting.

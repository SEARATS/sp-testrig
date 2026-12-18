# Releasing SeaPowerTestRig

For ordinary PRs, add user-facing changes under `## Unreleased` in the changelog. When the team chooses a version, one maintainer owns the release. [SEARATS release conventions](https://github.com/SEARATS/sp-rats-keel/blob/main/docs/community/releases.md)

1. **Prepare the release PR.** Date the version heading in the [changelog](../CHANGELOG.md), moving the `Unreleased` entries under it. Draft `docs/releases/vX.Y.Z.md` from those entries. The [README](../README.md) points to GitHub's `releases/latest` page. In the release notes, use the upstream tag in guide links so readers see the instructions for their download. [Example release notes](releases/v1.0.0.md)

   If rig behavior has changed since the last test, retest the affected setups using the [mission checklist](testing.md). Create one report per release at `tests/results/vX.Y.Z.md`. Record the host OS, GPU, guest OS, checks performed, and actual outcomes there. Identify earlier runs separately. In the release notes, link to the report at the upstream tag. In the changelog entry for that version, use a relative link to the same file. [Example test report](../tests/results/v1.0.0.md)

2. **Tag the reviewed commit upstream.** After the release PR is approved and merged into `SEARATS/sp-testrig` on `main`, copy the resulting commit SHA from the merged PR. Run `git remote -v` to identify the remote for that repository. In a fork checkout, `origin` often points to the fork.

   If the organization remote is named `upstream`, use the commands below. Substitute the release version, the merged commit SHA, and your remote name as appropriate.

   ```text
   git fetch upstream
   git tag -a vX.Y.Z <merged-commit-sha> -m "Release vX.Y.Z"
   git push upstream tag vX.Y.Z
   ```

3. **Publish and verify the GitHub Release.** On the upstream Releases page, draft a release, select the existing tag, and use the reviewed release notes for the title and body. Publish it. GitHub supplies **Source code (zip)** and **Source code (tar.gz)** from the tag. Extract each archive and check that the README, the three documented entry-point scripts, and the shared `hyper-v/` helpers are present. Open the guides and test report from the published release. [Upstream Releases](https://github.com/SEARATS/sp-testrig/releases)

4. **Open the next changelog section.** Add a fresh `## Unreleased` heading above the released version on `main` for subsequent PRs.

# 022 — One-click release from the Actions tab

Status: implemented (first dry-run dispatch possible once release.yml is on main)
Type: feature (CI/tooling)
Version impact: none — CI/tooling only (`docs/ai/versioning.md`: "Docs/CI/test-only changes need no release"). Nothing is tagged or released by this plan.

## Goal
"Run workflow" on the Release workflow takes a version and a mode. In `release` mode it checks that the run is on `main`, that the version equals `VERSION`, that `CHANGELOG.md` has the version's section (final releases) and that the tag does not exist yet, then tests, builds, verifies, creates the tag on exactly the built commit and publishes the GitHub release in the same run. No tag push from a clone is needed. Pushing a tag keeps working as before. The button does not bump `VERSION` or edit the changelog (D1): it releases a commit already prepared on `main` by `versioning.md` §Release steps 3–5.
Out of scope: automatic version bump or release PR, release branches, GitHub environments with reviewers, provenance attestations, checking that a pushed tag lies on `main` (007 follow-up).

## Reuse
- `.github/workflows/release.yml` (plan 007): test → read-only build → write-only publish, artifact hand-over, `env:`-only expression passing. Extended, not replaced.
- `tools/release_check.py` `tag` (format + equals `VERSION`) and `notes` (final release needs its changelog section) — reused unchanged for the dispatch input.
- `tests/test_workflows.py` — extended.
- Verified GitHub behaviour (docs "Triggering a workflow", "GITHUB_TOKEN"): events caused by `GITHUB_TOKEN`, except `workflow_dispatch` and `repository_dispatch`, do not create new workflow runs. So the tag that the publish job creates does not start a second release run (good: no double publish), and the dispatch run must build and publish itself (it does).

## Code layout
- `.github/workflows/release.yml` — `workflow_dispatch` inputs, release-ref and tag-absent checks in `build`, publish for both events.
- `tests/test_workflows.py` — pins the new structure.
- `README.md` — "Releasing" paragraph under "Development".
- `docs/ai/versioning.md` — only if D3 = a.
- `CHANGELOG.md` — `[Unreleased]` → `Added`.
`tools/release_check.py` and `scripts/release_dry_run.sh` stay unchanged.

## Data
None.

## Interfaces
`release.yml`:
- `on.workflow_dispatch.inputs`:
  - `version`: `type: string`, `required: true`, description "Version to release, without v (must equal VERSION)".
  - `mode`: `type: choice`, `options: [dry-run, release]`, `default: dry-run` (D2), description "dry-run builds and verifies only; release creates the tag and the GitHub release".
- `on.push.tags`: unchanged (two patterns).
- `concurrency.group`: `release-${{ inputs.version || github.ref_name }}`, `cancel-in-progress: false` (a dispatch and a tag push of the same version queue instead of racing).
- `build` (still `permissions: {contents: read}`), outputs add `sha: ${{ github.sha }}` and `tag: ${{ steps.tag.outputs.tag }}`. Steps, in order:
  1. checkout, setup-python (unchanged).
  2. `Check tag against VERSION` (`id: tag`): env `EVENT`, `REF_NAME`, `INPUT_VERSION: ${{ inputs.version }}`. `TAG="v$INPUT_VERSION"` for `workflow_dispatch`, else `$REF_NAME`. `python tools/release_check.py tag "$TAG" >> "$GITHUB_OUTPUT"` then `echo "tag=$TAG" >> "$GITHUB_OUTPUT"` (after the check passed, so only a validated tag is output).
  3. new `Check release target` — only `if: github.event_name == 'workflow_dispatch' && inputs.mode == 'release'`: env `REF: ${{ github.ref }}`, `TAG: ${{ steps.tag.outputs.tag }}`. Fails with `::error::` when `REF != refs/heads/main` ("Run the release from main"). Fails when `git ls-remote --exit-code --tags origin "refs/tags/$TAG"` finds the tag ("tag $TAG already exists"); exit code 2 (not found) is the pass case, any other non-zero code fails.
  4. `Build`, `Verify artifacts`, `Release notes`, `Upload release files` — unchanged (notes uses `steps.tag.outputs.version`).
- `publish` (still `permissions: {contents: write}`, no checkout, no Python):
  - `if: (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) || (github.event_name == 'workflow_dispatch' && inputs.mode == 'release' && github.ref == 'refs/heads/main')`.
  - Steps: download artifact (unchanged); `Create GitHub release`: env `GH_TOKEN`, `GH_REPO`, `EVENT`, `TAG: ${{ needs.build.outputs.tag }}`, `SHA: ${{ needs.build.outputs.sha }}`, `VERSION`, `PRERELEASE`. Build `ARGS=(--title "$TAG")`; push → `ARGS+=(--verify-tag)`; dispatch → first re-check `gh api "repos/$GH_REPO/git/ref/tags/$TAG"` must fail (tag still absent, guards the gap between build and publish), then `ARGS+=(--target "$SHA")` so `gh release create` creates the tag on exactly the built and tested commit even if `main` moved meanwhile. Prerelease and notes handling unchanged; same three files.
- Pre-release versions (`X.Y.Z-prN`) work the same way; `notes` allows an empty section for them (007 D4).

## Security and user data
- No new secret: `GITHUB_TOKEN` only. Least privilege unchanged: workflow and `build` `contents: read`; only `publish` has `contents: write` and runs no repository code. No PAT (a PAT would make the tag trigger a second run and widen access).
- `inputs.version` is user input: it reaches shell only through `env:` and is validated by `release_check.py tag` (`build.check_version`) before it becomes the `tag` output; `run:` blocks contain no `${{ … }}` expressions (pinned by a test).
- Who can release: anyone who can run workflows (write access). Pressing the button with mode `release` is the programmer's explicit release decision (CLAUDE.md §8); the AI may trigger it (`gh workflow run release.yml --ref main -f version=X.Y.Z -f mode=release`) only on an explicit release instruction in the current conversation.

## UI
GitHub Actions "Run workflow" form: version text field, mode dropdown (default `dry-run`).

## Steps
1. Edit `.github/workflows/release.yml` as in Interfaces. Header comment: replace the "Pushing the tag IS the release decision" block with: a release starts either by pushing a version tag or by "Run workflow" with mode `release` on `main`; both are the programmer's release decision; a `dry-run` dispatch never publishes; the tag created by the dispatch run uses `GITHUB_TOKEN` and therefore does not start this workflow again.
2. Update `tests/test_workflows.py` (see Tests). Keep the existing tests; change `test_publish_only_runs_for_pushed_tags_and_runs_no_repository_code` to the two allowed events.
3. README "Development": add a "Releasing" paragraph: prepare the release commit on `main` per `docs/ai/versioning.md` §Release steps 3–5 (VERSION, changelog section, merged PR with green CI); then Actions → Release → Run workflow on `main`, version without `v`, mode `release`. A `dry-run` checks the same without publishing; `bash scripts/release_dry_run.sh` does it locally. Pushing `vX.Y.Z` still works.
4. D3 = a only: `docs/ai/versioning.md` §Release step 6 becomes "Start the release: Actions → Release → Run workflow on `main` with the version and mode `release` (or `gh workflow run release.yml --ref main -f version=X.Y.Z -f mode=release`). Fallback: tag the commit and push the tag."; CI table row `release.yml` trigger: "push of a `vX.Y.Z[-prN]` tag, or Run workflow (mode release)".
5. `CHANGELOG.md` `[Unreleased]` → `### Added`: "Release workflow can be started from the Actions tab with a version: it checks VERSION and the changelog, then creates the tag and the GitHub release itself."
6. Verify: `ruff check .`, `pytest`, `bash scripts/release_dry_run.sh` (unchanged behaviour). After merge the programmer may run one `dry-run` dispatch on `main` to see the form; never run mode `release`, `git tag`, `git push --tags` or `gh release` in this plan.

## Tests
`tests/test_workflows.py`:
- triggers still `{"push", "workflow_dispatch"}`; push tags unchanged; `workflow_dispatch.inputs.version` is a required string; `inputs.mode` is a `choice` with options `["dry-run", "release"]` and default `"dry-run"`.
- permissions unchanged (workflow/build read, publish write); job chain unchanged.
- publish `if` contains `github.event_name == 'push'`, `inputs.mode == 'release'` and `github.ref == 'refs/heads/main'`; publish has no checkout and no `python`.
- build step order: `Check tag against VERSION` < `Check release target` < `Build` < `Verify artifacts` < `Release notes` < `Upload release files`; `Check release target` has an `if` with `inputs.mode == 'release'` and its `run` contains `refs/heads/main` and `git ls-remote`.
- publish `run` contains `--verify-tag`, `--target "$SHA"`, `gh api`, and the three file paths; `build.outputs` has `sha` and `tag`.
- no `run:` in any job contains `${{` (injection guard; all values go through `env:`).
- `concurrency.group` mentions `inputs.version`.

## Decisions for the programmer
Resolved 2026-11-29: the programmer accepted every recommendation below. D3 explicitly approved: edit docs/ai/versioning.md §Release (button first, tag push as fallback).
- **D1 What the button does** (release process) — (a) release an already prepared commit only: `VERSION` and the changelog section are set by a normal PR beforehand; the button checks them. (b) The button also bumps `VERSION` and renames `[Unreleased]`: needs `contents: write` while repository code runs, pushes a commit to `main` without PR/CI (fails if `main` is protected), and CI would not run on that commit because it is pushed with `GITHUB_TOKEN`. (c) A separate "Prepare release" workflow that opens a `release/vX.Y.Z` PR: not requested; PRs opened with `GITHUB_TOKEN` get approval-gated CI runs. Recommend (a).
- **D2 Default mode** — (a) `mode` choice defaulting to `dry-run`: a stray click only builds; releasing needs version + "release". (b) Default `release` (true one-click). (c) No mode input; dispatch always releases and the dry run is local only. Recommend (a).
- **D3 Release procedure text** — (a) amend `docs/ai/versioning.md` §Release step 6 and the CI table so agents use the button and the tag push is the fallback (a change to the shared AI guideline file, so only with your approval). (b) Leave `docs/ai/` unchanged (as plan 007 did); README and the workflow header document the button, and agents keep pushing tags. Recommend (a): the tag push from a clone is what tripped up 0.3.0 and 0.3.1.
- **D4 Tag type** — the dispatch tag is created through the releases API and is a lightweight tag, while `versioning.md` step 6 uses `git tag -a` (annotated). (a) Accept lightweight tags for button releases (nothing in the repo reads tag annotations; `build.py` reads `VERSION`). (b) Create an annotated tag via `gh api` (`git/tags` + `git/refs`) before `gh release create --verify-tag`: two more API calls in the write job. Recommend (a).

## Risks / follow-ups
- `workflow_dispatch` inputs appear in the Actions UI only once this `release.yml` is on the default branch; until then only the local dry run exists.
- A dispatch run that fails before `gh release create` leaves no tag, so it can simply be started again. If `gh release create` fails after the tag was created, the tag stays without a release and a new dispatch stops at the tag-absent check. Per `versioning.md` the tag is not deleted or moved without asking: report it; the programmer either creates the release by hand for the existing tag or approves deleting the tag.
- Anyone with write access can press the button; an environment with required reviewers would restrict it, but needs a paid plan on private repos. Not added.
- `github.sha` of a dispatch is `main`'s head at dispatch time; a commit merged during the run is not released (by design, `--target "$SHA"`).
- Review fix: the concurrency group is `release-v<version>` for both a dispatch and a tag push, so the two queue. With `cancel-in-progress: false` a third run of the same version replaces the pending second one; the tag-absent checks still stop a double release.
- Accepted minor review notes: the Python mirror of the group expression only restates it (the exact-string assertion is the real pin); the publish and release-target tests check substrings, not the branch order or the exit-code-2 case; the not-found check depends on the `gh` CLI's "HTTP 404" wording and fails safe.

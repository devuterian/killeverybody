# LOG-20261225-001: Separate branch checks from tag releases

Opened: 2026-12-25 22-58-16 KST
Recorded by agent: ci-worker

## Metadata

- Run type: worker
- Related runs: 51782642391, 51782644587, 51782644607

## Task

Reduce redundant macOS jobs after two smoke checks failed before runner assignment.

## Scope

- Three Actions workflows and commit validation scripts. No release or tag changes.

## Entry 2026-12-25 23-00-54 KST

- Action: exclude tags from branch checks, move macOS builds to the current image, update Node actions, enable manual smoke checks and validate ordinary Git merges.
- Checks: actionlint 1.7.12, isolated commit ranges, Swift type checks, Xcode 27.2 Debug and Release app and CLI builds, Sparkle 2.11.1 embedding, CLI dry runs and local HFS+ DMG verification passed.
- Limitations: hosted runner availability is external. The local system warned that hdiutil create is deprecated. No signing key or release upload was used.

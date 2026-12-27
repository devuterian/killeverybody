# LOG-20261227-001: Process safety, policy round trips and blank app names

Opened: 2026-12-27 02-58-00 KST
Recorded by agent: killeverybody-bugs-ui

## Metadata

- Run type: worker
- Base: b377e8e

## Task

Reproduce process selection, relaunch control, policy and UI defects without terminating user processes.

## Scope

- App and CLI shared helpers, app catalog and standalone Swift regression checks.
- Keep the login-item API, prompt flow, localization, assets and Sparkle settings unchanged.

## Entry 2026-12-27 03-07-53 KST

- Process enumeration: forced the executable-path lookup to return nil in temporary builds of the base and working sources. The test executable had a space in its name. Comparing the fallback path from the real ps output against its actual path changed from false to true.
- Plists: a string LSUIElement value of "1" was treated as unprotected. Four installed bundles use this representation. The same sample now returns true and the fixture suite covers eight flag variants.
- LaunchAgent: a fake Process with a matching label and a different loaded program recorded print and bootout before the fix, then only print. The matching control still recorded both actions. Read-only checks on this Mac found the top-level program field in ten loaded third-party services. No live service was unloaded.
- Policy: 25,000 IDs imported in 2,013,956 bytes expanded to 2,138,979 on export and failed to reopen. Compact fallback restored the original size and all IDs. An oversized compact export now throws tooLarge.
- UI: MediaRemoteUIService supplied only U+200E as its display name. The same Korean search now shows the app filename. Inspected Korean, English and Japanese main prompts and exception lists plus English and Japanese advanced settings. No layout or translation changes.
- Checks: ran the Swift commands in scripts/regression-check.swift, ./scripts/smoke-check.sh, both Debug schemes with Xcode 27.2, codesign --verify and CLI --dry-run --json. Moderate and aggressive returned 158 and 351 unique PIDs respectively. Exempting 22 observed bundle IDs left zero moderate candidates. A version 2 file returned exit 2.
- Limitations: a locally signed Debug build failed Team ID validation loading its debug dylib. UI inspection used a separate Debug copy with hardened runtime disabled only for that build, isolated preferences, inert signal and bootout methods and foreground activation suppressed. No real kill, resume, admin retry or bootout was attempted.

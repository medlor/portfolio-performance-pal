# Validate Local Updates Before Processing

Before preview/import, check for the latest stable Portfolio Performance and released wrapper versions, build changed candidates locally, and activate the pair only after validation of a disposable local copy of the selected portfolio passes (plus every fixture check for unpublished pairs or on request). This reduces manual upgrade work while avoiding container publication, at the cost of network/build dependencies before processing; failed checks stop the command instead of continuing with the previous image. Pin the validated pair for each invocation, retain the previous pair on update failure, and leave the original portfolio unchanged during updates.

A successful check is reused for up to 24 hours while the active pair is unchanged and the selected file declares no newer XML model version, keeping repeated invocations within GitHub's unauthenticated rate limit; `--update` always checks.

Published wrapper releases are trusted: they passed the full suite before tagging, so the updater does not repeat the fixture gates for them (the selected-portfolio validation still runs, since no release test covers the owner's file). `--update --qualify` runs them on request. Unpublished local upgrades always run every gate.

Local agent upgrades for unsupported upstream releases: see [ADR 0006](0006-agent-local-upgrades.md).

Wrapper release tags equal the Portfolio Performance tag they support (for example `0.88.0`; wrapper fixes `0.88.0-2`, …), and the updater refuses releases tagged otherwise; see [release tags](../local-updater.md#release-tags).

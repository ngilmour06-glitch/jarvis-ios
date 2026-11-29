# JARVIS Development Status

Branch: `jarvis-dev`. Plan: JARVIS_MASTER_PLAN.md.

## How work is verified

The development environment is Linux, so Swift code is compiled and run by the
GitHub Actions macOS job on every push. A change counts as verified only when
that job passes. Things only a real iPhone can prove (microphone, speech,
Safari extension on device, TestFlight install) are marked "needs device".

## Log

### 2026-11-28
- Audited repo at 191ae9a. Last CI run on main: success (simulator build and
  launch screenshot).
- Created this file and the master plan on `jarvis-dev`.

## Blockers
- `safari-copilot` repo not yet shared with Claude (blocks 15-17).
- Team ID and App Store Connect API key secrets not yet set (blocks 21-22).
- No deployed backend (blocks end-to-end chat testing on device).

## Next
- P0 items 2 and 3: test targets and CI test steps.

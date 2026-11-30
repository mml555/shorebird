<!-- cspell:words sbsy SBSY zizmor subosito precache TFA -->
# Upstream triage: v1.6.149 (2026-11-29)

Triage only, nothing ported. Base: fork/main (CLI `1.6.144+selfhost.1`, `20187589`).
Merge base with origin/main: `941b67740` (#4490, Android release supplement). 57 upstream commits
(all non-merge) in `fork/main..origin/main`. `git cherry` finds 0 already cherry-picked, so all 57 are new to us.

Classes: TAKE (clean or near-clean), ADAPT (relevant, collides with fork work), SKIP (hosted-only or superseded),
NEEDS-OWNER (product decision). Groups name the proposed PR (see the plan below).

| # | Commit | Subject | Class | Group | Note |
|---|---|---|---|---|---|
| 1 | 7b7d8bba8 | release 1.6.145 | SKIP | - | Version bump and flutter.version; the fork keeps its own pin and `+selfhost.N`. Release notes are taken once, in PR 9. |
| 2 | b8db3fe89 | elf: non-SHF_ALLOC sections safe | TAKE | A | packages/elf only |
| 3 | 16f80d80c | macho: GOT loads / Swift type refs by symbol | TAKE | A | packages/macho only |
| 4 | d30cd648f | flavored add-to-app module uses flavor app ID | TAKE | B | e2e.yaml hunk collides (fork dropped upstream's android_module job): drop that hunk |
| 5 | 2c25bd3b5 | `apps archive` / `unarchive` | NEEDS-OWNER | O1 | Calls `POST /apps/{id}/archive` and `/unarchive`; our server has neither route |
| 6 | 011525a20 | protocol: drop update-user overage limit | SKIP | - | Hosted billing |
| 7 | 7b2309a6b | `apps list --include-archived` | NEEDS-OWNER | O1 | Sends `include_archived`; server ignores it today, harmless but dead without 5 |
| 8 | d133c9dce | release 1.6.146 | SKIP | - | Version bump; notes: Flutter 3.50.1 support |
| 9 | be7478589 | macho: skip 0xff padding | TAKE | A | |
| 10 | ce34eb096 | `usage` line for other orgs sharing the plan | SKIP | - | Hosted billing/plan |
| 11 | e86bb2084 | gh-deps bump (3 dirs) | ADAPT | I | Workflow files conflict (fork runs self-hosted runners); redo as a fork dependabot bump |
| 12 | f12505c7f | count patch upload in build history timing | TAKE | B | patch_command.dart conflicts mechanically (fork: withdrawn-engine refusal, public-key mismatch refusal, trace window) |
| 13 | b54debd35 | agent-verify prints the format fix command | TAKE | C | tool/ |
| 14 | a32c166af | release 1.6.147 | SKIP | - | Version bump |
| 15 | a68bd6a45 | refuse `--no-codesign` on macOS release/patch | TAKE | B | Touches patch_command.dart and macos releaser/patcher |
| 16 | a6dde8495 | trace: fold precache download spans | TAKE | D | packages/shorebird_build_trace + cli |
| 17 | 98b8adfc8 | trace summary cold/warm | TAKE | D | |
| 18 | 0bb31890e | Flutter startup counted as Flutter build | TAKE | D | |
| 19 | 64db749d7 | `shorebird flutter precache` | ADAPT | F | Collides with fork's shorebird_flutter.dart; its downloads must go through the owned mirror (sealed cold builder rule in TOOLCHAIN_PROMOTION.md) |
| 20 | c882e2957 | shorebird_ci: no subosito/flutter-action | ADAPT | I | generate_command.dart conflicts (fork: self-hosted runners, GitHub-hosted gate) |
| 21 | 3b394bc4e | ps1: compare PowerShell version as version | TAKE | E | bin/shorebird.ps1 |
| 22 | 129e89689 | launcher setup output to stderr | TAKE | E | bin/shorebird, ps1, shared.sh |
| 23 | e4d58737d | `shorebird flutter path` | ADAPT | F | shorebird_flutter.dart conflict |
| 24 | b4eabc545 | shorebird_ci 0.3.2 | ADAPT | I | Package version, CHANGELOG |
| 25 | bf7755bb8 | carry App.pool.link from iOS supplement to patch | ADAPT | G | apple.dart; needs the engine to emit App.pool.link (shorebird-flutter 3.50 fork: verify it does); Route B iOS path |
| 26 | cfbd5a93c | release 1.6.148 | SKIP | - | Version bump |
| 27 | 5ac19ccd7 | shorebird_ci: integration tests only with a device | ADAPT | I | |
| 28 | fe92a8d84 | Apple patches against the release's TFA facts | ADAPT | G | Collides with apple_patcher_mixin.dart (conflict), ios_patcher, route_b files; relies on an engine/linker emitting TFA facts. Highest risk row |
| 29 | 4ab081be0 | shorebird_ci: desktop integration tests | ADAPT | I | |
| 30 | 395cd6ee9 | shorebird_ci 0.3.3 | ADAPT | I | |
| 31 | e305abdeb | publish CLI to download.shorebird.dev | SKIP | - | Hosted distribution |
| 32 | 4ff638e14 | BuildTraceSummary regression fixtures | TAKE | D | |
| 33 | 40d3623c3 | install pinned Flutter only when a command uses it | ADAPT | F | shorebird_flutter.dart, several commands, bin; interacts with our cold-bootstrap closure |
| 34 | 3cfa5d327 | install prebuilt CLI for a release commit | SKIP | - | Downloads from download.shorebird.dev; we build the CLI from the pinned commit (see owner Q O3) |
| 35 | b0b182530 | shorebird_ci zizmor lint | ADAPT | I | |
| 36 | c9557a80d | zizmor fixes in hand-written workflows | ADAPT | I | Conflicts: actionlint.yaml, main.yaml, e2e.yaml, triage.yaml (fork rewrote these) |
| 37 | c4b81b20a | find_dart SDK-cache lock | TAKE | C | tool/ |
| 38 | ad2021c88 | shorebird_ci 0.3.4 | ADAPT | I | |
| 39 | 4280c4584 | bump shorebird_ci, regenerate workflows | ADAPT | I | Generated files conflict with fork's runner config |
| 40 | 5c3377bdc | release 1.6.149 | SKIP | - | Version/notes handled in PR 9 |
| 41 | 2c2869e8c | test prebuilt CLI install | SKIP | - | With 34 |
| 42 | 84dbc731b | verify_cache descriptor leak | TAKE | C | |
| 43 | 758eed12c | verify_cache slot on error paths | TAKE | C | |
| 44 | 3edf664a0 | e2e: Dart from `shorebird flutter path` | ADAPT | F | Needs 23; e2e.yaml diverged |
| 45 | 307134434 | pinned-Flutter install output to stderr | ADAPT | F | Needs 33 |
| 46 | 1db6e2bde | `flutter path` reports missing instead of installing | ADAPT | F | Needs 23 |
| 47 | 38ac9b1a9 | ensure_build test JIT | TAKE | C | tests |
| 48 | ceb974f6f | shorebird_ci cspell dot dirs | ADAPT | I | |
| 49 | 1e34cccbf | verify_cache hashes dir plus inner path | TAKE | C | |
| 50 | 42058e039 | stage preview downloads before caching | TAKE | B | cache.dart, preview_command.dart |
| 51 | 927b08e0f | upload SBSY v1 symbols on release and patch | ADAPT | H | Conflicts bin/shorebird.dart, wrapper, patchers. Upload is best-effort (failure logged, "Skipped"), so it works against our server without routes; the server needs `POST .../symbols` only if the owner wants symbols stored (O2) |
| 52 | 387c4f4a9 | extract flutter_assets, plan asset patches | TAKE | H | New files plus a bin/shorebird.dart registration; inert until a patch path uses it |
| 53 | 88d23e6e2 | bump actions/setup-java | ADAPT | I | Workflow conflicts |
| 54 | 48c86ab2a | protocol: patch link fields, platforms, `patch_platforms_differ` | ADAPT | J | Regenerated models and openapi.yaml; server must tolerate or implement (see Protocol) |
| 55 | 8f9085f1d | link each platform's patch by commit or `--patch-key` | NEEDS-OWNER | O4 | Sends `link_key`, `git_sha`, `git_dirty` and `platform` on create-patch; conflicts patch_command, patcher, wrapper, tests |
| 56 | ddb0febc0 | `--platforms` on patches lifecycle commands | NEEDS-OWNER | O4 | Needs per-platform patch state on rollback/rollforward |
| 57 | b195cfa22 | `--platforms` on patches rollout | NEEDS-OWNER | O4 | Same |

## Counts

TAKE 20, ADAPT 22, SKIP 10, NEEDS-OWNER 5 (total 57).

## Protocol and server compatibility

Our `packages/code_push_server` routes (api.dart): no `symbols`, `archive`, `unarchive` route, no `link_key` or patch-platform handling.
Upstream protocol changes since the merge base:

- `POST /apps/{id}/archive`, `/unarchive`, `include_archived` on app list (#4494, #4499): new routes.
- `POST /apps/{id}/releases/{rid}/symbols` and `/patches/{pid}/symbols` (#4502, `CreateSymbolsRequest/Response`, SBSY formats and compressions): new routes. CLI treats failure as non-fatal.
- Patch linking (#4409, #4484): create-patch gains `link_key`, `git_sha`, `git_dirty`, per-platform `platform`; `ReleasePatch` gains link/platform data; patches of different platforms with the same key share a number. Server must implement to get shared numbers; unknown fields are likely ignored today (verify in `_createPatch`), so patches would just get separate numbers and the CLI's `--platforms` commands would have nothing to select.
- Rollback/rollforward/rollout/promote requests gain `platforms` (#4485, #4487): new optional field, server ignores until implemented.
- `GetPatchAdoptionResponse`/`PatchAdoptionEntry`, `AppMetadata` gain fields (hosted metrics): not needed.
- `UpdateUserRequest` overage limit removed (#4495): hosted billing, irrelevant.

Hosted-only, nothing for the server: billing/plan/usage rows, `download.shorebird.dev` publishing.

## Trial merge

`git merge --no-commit --no-ff origin/main` on the worktree branch, then `git merge --abort` (tree clean afterwards).
26 conflicted files:

```
.github/actionlint.yaml
.github/workflows/_shorebird_ci_dart.yaml
.github/workflows/e2e.yaml
.github/workflows/main.yaml
.github/workflows/shorebird_ci.yaml
.github/workflows/triage.yaml
RELEASE_NOTES.md
bin/internal/flutter.version
cspell.config.yaml
packages/shorebird_ci/lib/src/commands/generate_command.dart
packages/shorebird_cli/bin/shorebird.dart
packages/shorebird_cli/lib/src/code_push_client_wrapper.dart
packages/shorebird_cli/lib/src/commands/patch/apple_patcher_mixin.dart
packages/shorebird_cli/lib/src/commands/patch/patch_command.dart
packages/shorebird_cli/lib/src/commands/patch/patcher.dart
packages/shorebird_cli/lib/src/commands/release/apple_releaser_mixin.dart
packages/shorebird_cli/lib/src/commands/release/release_command.dart
packages/shorebird_cli/lib/src/shorebird_flutter.dart
packages/shorebird_cli/lib/src/version.dart
packages/shorebird_cli/pubspec.yaml
packages/shorebird_cli/test/src/code_push_client_wrapper_test.dart
packages/shorebird_cli/test/src/commands/patch/patch_command_test.dart
packages/shorebird_cli/test/src/commands/patch/patcher_test.dart
packages/shorebird_cli/test/src/mocks.dart
packages/shorebird_cli/test/src/shorebird_flutter_test.dart
```

Fork work they collide with: `release_command.dart` (signing refusal #327, withdrawn-engine refusal),
`patch_command.dart` (withdrawn/superseded engine refusal, public-key mismatch refusal, key check, trace window),
`patcher.dart` and `apple_patcher_mixin.dart` (Route B analysis gates, Dart SDK/engine tree check, hot selector policy),
`shorebird_flutter.dart` and `bin/shorebird.dart` (fvm/system flutter-version, Route B refs registration, selfhost mirror),
`bin/internal/flutter.version` (fork pin `38eec048` vs upstream `dacfe2e5`: always keep ours),
workflows (self-hosted runners, dropped android_module job, R12 gates), `version.dart`/`pubspec.yaml` (keep `+selfhost.N`).

## Flutter and updater

- Flutter stable: 3.50.1 (Dart 3.14.0, 2026-11-20), tag `ae9b586f`. Flutter beta: 3.51.0-0.2.pre (Dart 3.15.0, 2026-11-19), tag `8f89a71e`. Verified against `git ls-remote` tags.
- Our base: Flutter 3.50 via mml555/shorebird-flutter `38eec048` (engine `93adf4fb`, branch selfhost/3.50-up). Whether our base is 3.50.0 or 3.50.1 was not verified here; check `git -C shorebird-flutter describe` before PR 9.
- Upstream Shorebird pins: 1.6.144 had `c0d1d0e3` (3.50.0); from 1.6.146 it pins `dacfe2e5` (Flutter 3.50.1 / Dart 3.14.0). Both SKIP for us.
- Upstream `shorebirdtech/flutter` release branches: newest `flutter_release/3.50.1` (also 3.50.0, 3.47.9-sb.1). No `flutter_release` branch for anything newer than 3.50; no 3.51 branch. `shorebird/dev` is at `941c267c` (2026-11-26) and a candidate branch `flutter-3.50-candidate.0` exists.
- Updater: ours `64a458f0`; upstream main `0f83ed6f` (2026-11-27), tags `patch-v0.3.0`, `shorebird_code_push-v2.0.7`. Release notes mention updater fixes (client ID kept when state file is damaged, #4496 notes) and large-patch linking changes "for releases made with this version" (iOS 1.6.145, Android 1.6.146). Those need engine/updater changes that the CLI rows 25, 28, 51 assume; engine and updater drift is a separate triage (not diffed here).

## NEEDS-OWNER

- O1 apps archive/unarchive (#4494, #4499): add server routes and `archived` state, or skip?
- O2 symbol storage (#4502): CLI uploads SBSY symbols best-effort; add server routes to store them, or leave the 404 as a logged skip?
- O3 prebuilt CLI install (#4529, #4537): upstream installs a prebuilt CLI from download.shorebird.dev; do we want our own prebuilt distribution from selfhost releases, or keep building from the pinned commit?
- O4 cross-platform patch linking (#4409, #4484, #4485, #4487): shared patch numbers across platforms and `--platforms` lifecycle commands need server-side data-model work. Take the CLI side only with the server, or skip and keep one patch per platform?

## PR plan (ordered; each independent unless noted; estimates for a port plus its single-file tests)

| PR | Content | Rows | Est. |
|---|---|---|---|
| A | elf and macho differ fixes | 2, 3, 9 | 0.5 h, clean cherry-picks |
| B | CLI small fixes: flavored add-to-app, patch upload timing, refuse macOS `--no-codesign`, preview staging | 4, 12, 15, 50 | 1.5 h; patch_command.dart hand-merge |
| C | tool and verify_cache fixes, ensure_build test | 13, 37, 42, 43, 47, 49 | 1 h, clean |
| D | build trace group | 16, 17, 18, 32 | 1.5 h; trace fixtures large |
| E | launcher scripts: ps1 version compare, stderr setup output | 21, 22 | 1 h; check against fork's bin/ |
| F | Flutter pin handling: `flutter path`, `flutter precache`, lazy pinned-Flutter install, stderr, e2e use | 19, 23, 33, 44, 45, 46 | 4-5 h; shorebird_flutter.dart merge, mirror-closure check, needs the owner's cold-builder review |
| G | Apple patch plumbing: App.pool.link, TFA facts | 25, 28 | 5-8 h, high risk; needs iPhone run and engine check; do after the engine question is answered |
| H | assets planner and SBSY symbols upload | 51, 52 | 2-3 h (+ server routes if O2 yes: 2 h) |
| I | CI: shorebird_ci 0.3.2 to 0.3.4, zizmor fixes, dependency bumps | 11, 20, 24, 27, 29, 30, 35, 36, 38, 39, 48, 53 | 3-4 h; mostly re-generating against the fork's workflows, not merging |
| J | Protocol package sync (patch link, symbols, archive models) plus server tolerance tests | 54 | 2 h, only after O1/O2/O4 |
| K | Owner-gated: archive (5, 7), patch linking and `--platforms` (55-57) with server work | 5, 7, 55, 56, 57 | 1-2 days with server |
| 9 | Final: take version `1.6.149+selfhost.1` and RELEASE_NOTES, update compatibility.yaml CLI revision (promotion process applies: not SUPPORTED until the suite passes) | 1, 8, 14, 26, 40 | 1 h plus promotion chain |

Order: A, C, B, E, D, I (parallel), F, H, then G, J, K after owner answers, then 9. Do not merge origin/main wholesale: 26 conflicts, mostly workflows and fork-owned CLI files; cherry-pick by group.

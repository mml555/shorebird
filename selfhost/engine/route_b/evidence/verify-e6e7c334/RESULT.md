# Cell e6e7c334: `verify_supported_state.sh` and the compiler audit (2026-12-01): PASS

**Result: a clean bootstrap from the `selfhost-v3.1.0` tag reached `SUPPORTED STATE VERIFIED` (35 checks, 0 failed), and `audit_route_b_compiler.sh --hash e6e7c334...` printed `AUDIT CLEAN`.** These are the two checks the promotion record ([`PROMOTION_e6e7c334.md`](../r12-linux-ci/PROMOTION_e6e7c334.md)) and `SUPPORTED_STATE.yaml` listed as not run for this cell.

## What ran

All of it ran on the owner's Mac (macOS, arm64), from a directory that held nothing of this stack before (`~/Developer/shorebird-wt/clean-v310`).

1. `bootstrap_selfhost.sh --root ~/Developer/shorebird-wt/clean-v310 --ref selfhost-v3.1.0 --start-mirror`. The script itself was the one at the tag (`git show selfhost-v3.1.0:selfhost/scripts/bootstrap_selfhost.sh`). Output: [`bootstrap.log`](bootstrap.log), exit 0, 3 min 32 s. It:
   - cloned `mml555/shorebird` at `selfhost-v3.1.0` (`f6f6e2bb`) and made the runtime checkout at the recorded `cli_revision` `4a1ee69a`;
   - downloaded the cell distribution from the `cell-e6e7c334` release: the bundle and the host extras matched the digests committed in the record, and 30 of 30 members hydrated and verified;
   - served the overlay with the mirror in `selfhost/cdn` (Docker, `http://127.0.0.1:8085`), and the CLI bootstrapped through it to Flutter `a80b03bc` and engine `e6e7c334`;
   - ran `verify_supported_state.sh` (its step 8): `SUPPORTED STATE VERIFIED`.
2. The two checks again on their own, from the clone, so their full output is kept:
   - `SHOREBIRD_ROOT=<clean-v310>/runtime selfhost/engine/route_b/verify_supported_state.sh`: [`verify.log`](verify.log), 35 `ok`, 0 `FAILED`, exit 0. The one `--` line says the analyzer was not resolved into the runtime cache; the script checks the published archive's analyzer first and only that is required.
   - `selfhost/engine/route_b/audit_route_b_compiler.sh --hash e6e7c33421330e22480048899a7bb83d2bf7305f` (default overlay: the clone's hydrated `selfhost/cdn/overlay`): [`audit_compiler.log`](audit_compiler.log), `AUDIT CLEAN — this compiler cell is reconstructible`, exit 0. It ran the capability probe (this host is darwin-arm64, the compiler's own platform).

The mirror was stopped afterwards (`docker compose -f docker-compose.cdn.yaml down`).

## What it covers

What `verify_supported_state.sh` reads, by its header: the CLI revision and ancestry, the selector chain, the cell address, the compiler archive digest and size, the analyzer digest from the published archive, the producer, Dart and fallback engine revisions, the updater revision against `compatibility.yaml`, every cell member against the served bytes, and the compiler audit. It does not cover the construct lists, the operational requirements or the device runs (see its `NOT COVERED`).

## Limits

- One machine and one run. The bytes checked are the ones downloaded from the `cell-e6e7c334` release, not the copy installed on ci-build's mirror.
- The bundle and host extras were downloaded and hashed; the release's `.part-*` files were not.
- `bootstrap.log` step 4 contains git's detached-HEAD advice from checking out the tag; it is noise.
- Logs are copied with home paths replaced by `~`.

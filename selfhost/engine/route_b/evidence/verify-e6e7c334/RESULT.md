# Cell e6e7c334: `verify_supported_state.sh` and the compiler audit (2026-12-01): PASS

**Result: a clean bootstrap from the `selfhost-v3.1.0` tag reached `SUPPORTED STATE VERIFIED` (35 checks `ok`, 0 failed; one `--` line, an optional check that was skipped), and `audit_route_b_compiler.sh --hash e6e7c334...` printed `AUDIT CLEAN`.** These are the two checks the promotion record ([`PROMOTION_e6e7c334.md`](../../../evidence/r12-linux-ci/PROMOTION_e6e7c334.md)) and `SUPPORTED_STATE.yaml` listed as not run for this cell.

## What ran

It ran on the owner's Mac (darwin-arm64: the audit ran the compiler's capability probe, which it only does on the compiler's own platform) into `~/Developer/shorebird-wt/clean-v310`, a new directory made for this run.

1. `bootstrap_selfhost.sh --root ~/Developer/shorebird-wt/clean-v310 --ref selfhost-v3.1.0 --start-mirror`. The script was the tag's own copy, saved with `git show selfhost-v3.1.0:selfhost/scripts/bootstrap_selfhost.sh > tmp/bootstrap_v310.sh` (the name on the log's last line; `cmp` against the tag's blob: identical). Output: [`bootstrap.log`](bootstrap.log), exit 0, 3 min 32 s. It:
   - cloned `mml555/shorebird` at `selfhost-v3.1.0` (`f6f6e2bb`) and made the runtime checkout at the recorded `cli_revision` `4a1ee69a`;
   - downloaded the cell distribution from the `cell-e6e7c334` release: the bundle and the host extras matched the digests committed in the record, and 30 of 30 members hydrated and verified;
   - served the overlay with the mirror in `selfhost/cdn` (Docker, `http://127.0.0.1:8085`), and the CLI bootstrapped through it to Flutter `a80b03bc` and engine `e6e7c334`;
   - ran `verify_supported_state.sh` (its step 8): `SUPPORTED STATE VERIFIED`.
2. The two checks again on their own, from the clone, so their full output is kept:
   - `SHOREBIRD_ROOT=<clean-v310>/runtime selfhost/engine/route_b/verify_supported_state.sh`: [`verify.log`](verify.log), 35 `ok`, 0 `FAILED`, exit 0. The one `--` line says the analyzer was not resolved into the runtime cache; the script checks the published archive's analyzer first and only that is required.
   - `selfhost/engine/route_b/audit_route_b_compiler.sh --hash e6e7c33421330e22480048899a7bb83d2bf7305f` (default overlay: the clone's hydrated `selfhost/cdn/overlay`): [`audit_compiler.log`](audit_compiler.log), `AUDIT CLEAN — this compiler cell is reconstructible`, exit 0, with the capability probe run. `verify_supported_state.sh` runs this same audit as its last check and keeps only the verdict; this run keeps the output. It is the same script over the same overlay, not an independent check.
   - The verify once more with `STATE=` set to this PR's edited `SUPPORTED_STATE.yaml`, so the record as merged is the one checked: [`verify_pr_record.log`](verify_pr_record.log), 35 `ok`, 0 `FAILED`, exit 0.

The mirror was then stopped with `docker compose -f docker-compose.cdn.yaml down` (not in the logs).

## What it covers

What `verify_supported_state.sh` reads, by its header: the CLI revision and ancestry, the selector chain, the cell address, the compiler archive digest and size, the analyzer digest from the published archive, the producer, Dart and fallback engine revisions, the updater revision against `compatibility.yaml`, every cell member against the served bytes, and the compiler audit. It does not cover the construct lists, the operational requirements or the device runs (see its `NOT COVERED`).

## Limits

- One machine and one run. The bytes checked are the ones downloaded from the `cell-e6e7c334` release, not the copy installed on ci-build's mirror.
- The bundle and host extras were downloaded and hashed; the release's `.part-*` files were not.
- `bootstrap.log` step 4 contains git's detached-HEAD advice from checking out the tag; it is noise.
- Logs are copied with home paths replaced by `~`.

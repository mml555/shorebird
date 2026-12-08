<!-- cspell:words ARMB -->
# Cell 314f80c5 with CLI f4039ac5: the Linux promotion chain, re-run on ci-build

This re-checks an existing cell against a newer CLI. Nothing was minted or published: no release, tag or cell asset. Dates are 2026-12-08, UTC.

## What was under test

- CLI revision `f4039ac5bdea8947bcdabbf09be02f905a9484a6` (fork/main, the merge of PR #441). `git rev-parse f4039ac5:packages/shorebird_cli` is `370415b701f46cbcb7af1bf1c7db183d33be01d5`. The chain ran it as `R12_REPO_SHA`: the arms clone the owned repository at that sha.
- Cell unchanged: `314f80c580a9029cbe0c558eaad58602eca926c1` (engine `8aaf1a53`, Flutter selector `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3`, Dart `07733a14`, updater `bbe1111c`). `bin/internal/flutter.version` at `f4039ac5` is `928dcecd...`.
- Previous pin `199f9986`; the last chain record is [`PROMOTION_314f80c5.md`](PROMOTION_314f80c5.md), which ran `8b642270`.

## Where and how

Workspace `/srv/ci-cache/shorebird-engine/promo-314f80c5-cli-f4039ac5` on ci-build, copied from `promo-314f80c5` (which was only read). `promo_clone.sh` could not be used: it always names the workspace `promo-<8 hex of the cell>`, which exists and is never overwritten. The copy was done by hand with the same steps: bin, tls, compose, env.r12, rename.sh and mirrors copied; the workspace path and the repo sha (`8b642270...` to `f4039ac5...`) rewritten in `env.r12`, `compose.cold.yaml` and `bin/*.sh`; `selfhost/ci` extracted from `git archive f4039ac5`. The donor's `chain.sh` already gated step 7 on `check_rp_arms.sh`.

The chain was started with `bin/bg.sh chain bin/chain.sh` and arm B with `bin/bg.sh armB bin/armB_go.sh`, as before.

## What did not go straight through

The first run (`logs/chain_first_watchdog_killed.log`) passed steps 1 to 6, then its stall watchdog (`bin/watch.sh`, 15 minutes with no log growth in the logs directory) killed it during step 7's first iteration, while the harness was still building in its container on a loaded host. I raised the workspace's watchdog to 90 minutes, built `bin/chain7.sh` (the header of `chain.sh` plus step 7 to the end, unchanged), and ran that. Steps 1 to 6 were not repeated: their evidence is from the first run only (the process the watchdog killed), and steps 7 to 8b are from the second process (`chain7.sh`). Step 7's passing evidence is from that second attempt only; the first run's step 7 output (`rp_first_watchdog_killed.log`) is the killed attempt. The first attempt at `chain7.sh` failed at once with "Permission denied" (missing `chmod +x`) and was started again. No script other than the watchdog threshold differs from the donor's.

## Gates

| # | Gate | Result | Where |
|---|---|---|---|
| 1-2 | mirror serves `928dcecd` at `refs/heads/selfhost/3.50.1-cell-314f80c5` | passed (chain continued; `chain.log`) | `promo-314f80c5-cli-f4039ac5/chain.log` |
| 3 | sealed cold bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions` | `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | 2 rows: `dart-sdk-linux-x64.zip` 227535394 B sha `f61f8010...`, `engine_stamp.json` 246 B sha `969c1515...` (same as `PROMOTION_314f80c5.md`) | `promo-314f80c5-cli-f4039ac5/bootstrap_closure.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 928dcecd... -> 314f80c5... (2 artifacts, size + sha256 verified)` | `promo-314f80c5-cli-f4039ac5/guard_candidate.log` |
| 6 | fresh sealed cold bootstrap (arm BOOT1) | PASS: `arm BOOT1 exit 0` | `promo-314f80c5-cli-f4039ac5/chain.log`; `boot1_access.txt` stays on ci-build |
| 7 | sealed release/patch discovery | `check_rp_arms: ok (arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0)`. The harness's own verdict is `FAIL - 1 check(s) failed`, the same single failed check as for `314f80c5` | `promo-314f80c5-cli-f4039ac5/rp_arms.txt` (`release_patch_discovery.log` stays on ci-build) |
| 8 | R12 arm A | PASS: `arm A exit 0`; arm 3 `refused the CHOOSER by name (exit 64)`. `CHAIN_DONE` 06:23:07Z | `promo-314f80c5-cli-f4039ac5/chain7.log`; `armA.log` stays on ci-build |
| 8b | R12 arm B | PASS: container `exit=0 oomkilled=false`, `arm B exit 0`, `ARMB_DONE` 06:49:06Z | `armB.log` (stays on ci-build) |

Request counts (`handled request` lines of the sealed mirror's access logs): boot 7 (200: 5, 502: 2), discovery 36 (35, 1), arm A 39 (37, 2), arm B 39 (37, 2). `/gcs/` requests: 0 in all four. These equal the counts in `PROMOTION_314f80c5.md`.

## Evidence in the repo

Small excerpts are copied to [`promo-314f80c5-cli-f4039ac5/`](promo-314f80c5-cli-f4039ac5/): `chain.log` and `chain_first_watchdog_killed.log` (the first run, identical, ending at the kill), `rp_first_watchdog_killed.log`, `chain7.log` (the re-run, steps 7 to 8), `rp_arms.txt` (the `check_rp_arms` line), `promo-314f80c5-cli-f4039ac5/guard_candidate.log` (CLOSURE OK), `promo-314f80c5-cli-f4039ac5/bootstrap_closure.tsv`, and `request_counts.txt` (`handled request` lines counted in each sealed access log: boot 7, discovery 36, arm A 39, arm B 39). The multi-MB access logs, `armA.log` and `armB.log` stay in `/srv/ci-cache/shorebird-engine/promo-314f80c5-cli-f4039ac5/` on ci-build; the arm A and arm B verdict lines are therefore not checkable from the repo, and neither is the `/gcs/` count of 0.

## Not done

- `verify_supported_state.sh` and `audit_route_b_compiler.sh` were not run, and the release parts were not downloaded and hashed (as in `PROMOTION_314f80c5.md`). `tool/check_supported_state_record.sh` was run on the final text of the pin change, not on this record by itself.
- The chain does not run the darwin compiler archive, a device, asset patching or the updater's crash reporting and TLS; it shows the CLI at `f4039ac5` runs the Linux release and patch flow against the unchanged cell.
- Step 7's harness verdict is FAIL by design (one release in the discovery control plane); only `check_rp_arms.sh` is the gate.

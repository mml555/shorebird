<!-- cspell:words srvproxy faultproxy cpsdev -->
# Asset patching on Android with the S3 backend, cell 314f80c5 (2026-12-07)

**Result: patched assets reach the app when the server serves them from an S3-compatible store, and a corrupted blob is refused.** On a physical OnePlus CPH2551 (Android 16, arm64), through cell `314f80c580a9029cbe0c558eaad58602eca926c1` (Flutter `928dcecd`, engine `8aaf1a53`, updater `bbe1111c`), with `code_push_server` on the S3 storage backend, the same release and patches as [`asset-patching-android-314f80c5`](../asset-patching-android-314f80c5/RESULT.md) were published and run:
- Patch 1 (text asset) and patch 2 (binary asset) ran as before: `C2` with `hello from patch a1`, then `C3` with the 384 KiB blob (`393216 55390ba669f6594a`). Rolling patch 2 back put the next launches on patch 1 (`C2`, release binary asset `262144 20d3effbc34432ed`).
- **The presigned redirect was used.** For each patch the device asked the server for the blob (`GET /api/v1/patch-assets/.../blobs/<hash>`, a 302 in `srvproxy.jsonl`), then fetched it from the object store at the presigned URL on `S3_PUBLIC_ENDPOINT` (`s3proxy.jsonl`: `Host: 10.0.0.115:9001`, `X-Amz-*` query, 200). The manifest came straight from a presigned object URL. The blob bytes never went through the server.
- **A corrupted blob was refused.** Patch 4's blob came back from the store with one byte flipped (same length). The updater downloaded it, logged `Update rejected: hash mismatch ... Downloaded patch was invalid`, marked patch 4 known bad, and the app kept running patch 3 (`C4`, `393216 55390ba669f6594a`) on every later launch (`Patch 4 is known bad, skipping.`).
- **A blob cut short was refused and retried.** Patch 5's blob was cut after 20,000 of 131,072 bytes. The updater logged `Update failed: Network request failed`, kept running patch 3, and retried the download on the next launch (the same cut again). It did not mark patch 5 bad.
- **The next good patch installs after refused ones.** Patch 6, with no faults, downloaded in one launch and ran in the next: `C7`, `hello from patch a6`, `131072 4685dd2fdbd28c6a`.

**Not shown:** a Range request. The updater sends `Range` only to resume the code patch artifact (`updater.rs`, `DownloadAction::Resume`), never for an asset blob. In the one case where the patch artifact download was cut mid-body, the retry was a fresh full GET with no `Range` header. So the Range path was **not** exercised on a device. See Limits.

**Not decided here:** whether `928dcecd` goes into `PATCH_ASSET_FLUTTER_REVISIONS` (this run set it for the local server only).

## What ran

- **App:** `dev.selfhost.assets.s3`, the same two-asset `flutter create` app as the filesystem record (`harness/app/write.py` writes `lib/main.dart` and the assets; `main.dart` logs `shape:code`, `shape:asset`, `shape:blob`). Release `1.0.0+1`, installed over adb. `release.apk` (not kept here) sha256 `1d483fc29cd0b4e248ee0e6fd74ff07933cbea934dc446ae6d30beae8a9c089e`.
- **Revisions:** `bootstrap.log` prints the engine as `314f80c5...`. The server recorded the release's `flutter_revision` as `928dcecd...` (`releases.json`). The CLI was fork/main `22ed9b999` (the merge of #427).
- **Object store:** SeaweedFS `chrislusf/seaweedfs:4.52@sha256:57877e32...` in a docker container on the Mac, the store the supported scale compose file uses (`docker-compose.prod.yaml`). **MinIO was not used:** Docker Hub no longer serves `minio/minio` (`pull access denied`) and quay.io refused the pull. The container listened on `127.0.0.1:19000` only, with throwaway local credentials (not kept).
- **Server:** run locally from `packages/code_push_server` with `STORAGE_BACKEND` selected by `S3_ENDPOINT=http://127.0.0.1:19000` and `S3_PUBLIC_ENDPOINT=http://10.0.0.115:9001`, `PATCH_ASSET_FLUTTER_REVISIONS=928dcecd...`. The database stayed SQLite (`DATABASE_URL` unset), so this is S3 storage with the single-container database, not the full `--scale` stack (no Postgres). The server refuses a loopback `S3_PUBLIC_ENDPOINT` while asset patching is on, so the phone could not use `adb reverse` for the store: it used the Mac's LAN address `10.0.0.115` (the phone is on the same `10.0.0.0/24` Wi-Fi). The server printed its two startup warnings (plain http, private address); both are expected here.
- **Recording proxies** (`harness/bin/faultproxy.py`, in front of both the store and the server; they keep the client's `Host` header, which the presigned signature covers, and log method, path, query key names, `Range`, status and bytes sent). The phone reached the store through the proxy on `10.0.0.115:9001`, and the server through `adb reverse tcp:18290 tcp:18291` and the proxy on `18291`. Each proxy re-reads a rules file per request and can cut a response short or flip one byte; those rules are how the faults below were made, and every injected fault is marked in the proxy logs (`fault` field). Nothing is injected in the standard steps.
- **Signing:** a fresh RSA-2048 key pair for this run. Only `public.pem` is kept (sha256 `df6c0a50af3d857de1b1b8cbf3129cd08c8c13cc556daaeb218342f1bf353085`).
- **Steps:** `harness/bin/steps.sh` (release, patches 1 and 2, rollback of 2), then `steps_b.sh` (patches 3 and 4) and `steps_c.sh` (patches 5 and 6). Server patch numbers are in `patch_numbers.txt`. Patch artifact sizes: patch 1 arm64 5.03 KB, patch 2 1.73 KB, patch 3 4.43 KB, patch 4 2.45 KB, patch 5 4.86 KB, patch 6 512 B (`patch_aN_excerpt.txt`).
- **Logs:** `server.log` (498 lines, no 4xx or 5xx status, 11 `asset blob verified` lines), `s3proxy.jsonl` (17 requests to the store), `srvproxy.jsonl` (60 requests from the device to the server), `origin.jsonl` (the artifact origin proxy used for the engine download).

| Step | Logcat | Code | Text asset | Binary asset | What the logs show |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | release | 262144 `20d3effb...` | no active patch |
| patch 1 download, then 2 launches | `logcat_a1_*.txt` | **C2** | `hello from patch a1` | release | manifest and blob fetched from the store through the presigned URLs (`s3proxy.jsonl`, 14:35:58) |
| patch 2 download, then 2 launches | `logcat_a2_*.txt` | **C3** | patch a1 | **393216 `55390ba6...`** | blob 393,216 bytes from the store (14:37:44) |
| rollback of patch 2, 3 launches | `logcat_rb_*.txt` | **C2** | patch a1 | release | the learn launch still ran patch 2; the next two ran patch 1. Patch 1's manifest was fetched again, no blob |
| patch 3 (code C4, binary asset as patch 2), patch artifact cut at 1000 bytes of 4533 on the first GET | `logcat_a3_dl1.txt`, `a3_dl2`, `a3_dl3`, `a3_boot*` | C2 for two launches, then **C4** | `hello from patch a3` | 393216 `55390ba6...` | first GET cut: `Update failed: Network request failed`. Second launch: a full GET with no `Range`, 4533 bytes; the third launch ran patch 3 |
| patch 4, blob served with one flipped byte (`corrupt@100`) | `logcat_a4_corrupt1.txt`, `a4_corrupt2` | C4 | patch a3 | 393216 `55390ba6...` | `Update rejected: hash mismatch`; next launch `Patch 4 is known bad, skipping.` |
| patch 4 again, blob cut short | `logcat_a4_trunc*.txt` | C4 | patch a3 | same | `Patch 4 is known bad, skipping.` (no new download; this step tested nothing, see Limits) |
| faults removed, patch 4 | `logcat_a4_ok*.txt` | C4 | patch a3 | same | still `known bad`: a known-bad patch is not retried |
| patch 5, blob cut after 20,000 of 131,072 bytes | `logcat_a5_trunc1.txt`, `a5_trunc2` | C4 | patch a3 | same | `Update failed: Network request failed`; the same cut and failure on the next launch |
| patch 6, no faults | `logcat_a6_*.txt` | **C7** | `hello from patch a6` | **131072 `4685dd2f...`** | two launches: downloaded, then ran |

`a3_boot.png` is the app on patch 3 and `a6_boot.png` on patch 6, cropped to the app with the status bar removed.

## Other observations

- **The blob redirect is two hops from the device's view:** the updater calls the server's blob route, gets the 302, and follows it to the presigned object URL. `srvproxy.jsonl` shows the 302 and `s3proxy.jsonl` the 200 at the same second.
- **A hash mismatch is permanent, a short read is not.** The corrupted blob arrived in full with the wrong bytes: the updater rejected it by hash and marked the patch bad for good (steps `a4_trunc*` and `a4_ok*` never went to the network). The short blob failed as a network error, so the patch stayed eligible and was retried every launch. Both kept the device on its last good patch.
- **The rollback re-download remains,** as in the filesystem record.
- **The patch artifact stays on the server's own `/download/<token>` route,** even on the S3 backend: only the asset manifest and blobs are presigned (`api.dart`, the patch-assets route).

## Limits

- **Range was not exercised.** No request in `s3proxy.jsonl` or `srvproxy.jsonl` carries a `Range` header. The updater sends one only when it finds a partial code patch download to resume. The cut patch artifact download in step 3 left no partial to resume, so the retry started from byte 0. That shows the updater recovers from an interrupted download, not that it resumes one. The resume path has a unit test in the updater (`updater.rs`) and was not run on a device.
- **Steps `a4_trunc*` and `a4_ok*` tested nothing new:** patch 4 was already known bad after the corrupted blob, so the truncated-blob and recovery checks on that patch never reached the network. The truncated blob was tested on patch 5 and recovery on patch 6.
- **Faults were injected by a proxy on the Mac,** not by the store: the store served the right bytes and the proxy changed them in transit. A store that fails differently (for example a 5xx, an early close with a valid `Content-Length`, or an expired presigned URL) was not run.
- **SeaweedFS, not MinIO, and SQLite, not Postgres.** The store is the one the supported scale compose file ships; MinIO could not be pulled. The full `./setup.sh --scale` stack (Postgres, TLS, a public endpoint) was not run. The blob URL was plain http on a private address.
- **One arm64 device, one app, one Wi-Fi network.** No iPhone run. A device that cannot reach `S3_PUBLIC_ENDPOINT` was not tried.
- **How the logs were trimmed:** home paths are redacted to `~`; `logcat_*.txt` keep only the `flutter` and `shorebird` tags; text logs are cut at 600 columns with terminal escapes removed; `X-Amz-Signature` and `sig=` values are replaced with `<redacted>` (the presigned URLs had expired by then); `patch_aN_excerpt.txt` keep only the size, asset, upload and warning lines of each patch log; `release_log_excerpt.txt` holds the head, the identity lines and the tail of `release.log`. The private key, `secrets.sh` and the throwaway store credentials are not copied; `harness/env.sh` sources them. The credentials' access key id `cpsdev` appears in the logged URLs.

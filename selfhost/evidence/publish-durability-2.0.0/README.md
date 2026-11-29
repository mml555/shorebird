# Publish durability on code push server 2.0.0 (2026-11-29)

Re-run of the [1.4.0 vanished-publish check](../publish-durability-1.4.0/README.md)
(STATUS.md open item 3) against `ghcr.io/mml555/code-push-server:2.0.0`: image index
digest `sha256:7faa83b1e1f6c20d6aff8acdd2f9a79ea1c49ada614110c5d858bf02c5d64c8e`,
run as the arm64 variant `sha256:eb71b8aac804381fcde0aed6915443aabf3fd32cb6b4b3f6d29346a77f178d26`
(the amd64 variant, `47c9aa46...`, was not run). Same method as 1.4.0: publish through
the API with `drive.py`, then read the database file and the stored bytes back with
`verify.py` from a `docker cp` of `/data`, never the API.

Result: **440 releases, 439 patches and 439 promotes acknowledged, 0 missing** from the
database or from storage, in all six runs. `max(id) = count(*)` held in `releases`,
`patches` and `artifacts` in every run (verify.py checks it and exited 0).

| Run | Conditions | Acknowledged releases / patches / promotes | Missing |
|---|---|---|---|
| a | 2 workers, named volume | 6 / 6 / 6 | 0 |
| b1 | 16 concurrent workers, named volume | 160 / 160 / 160 | 0 |
| c1 | 8 workers, bind mount, 40% of multipart uploads aborted halfway then retried | 80 / 80 / 80 | 0 |
| d1 | 8 workers, resumable uploads (3 chunks) | 80 / 80 / 80 | 0 |
| e2 | 8 workers, aborted uploads, 3 SIGKILLs fired while 3 to 9 other requests were in flight, restart after each, final SIGKILL before reading | 66 / 65 / 65 (80 releases and 67 patches created) | 0 |
| f1 | 8 workers, container at 0.3 CPU and 256 MB, paused 3 s out of every 5 | 48 / 48 / 48 | 0 |

## The kill run (e2)

The first attempt at this re-run killed on a fixed clock (the 1.4.0 `kill.sh`), and the
whole run was so short that the kills probably hit an idle server; that run is not
reported. `kill.sh` here fires each SIGKILL only while the driver is still running and
`/metrics` reports at least 3 other requests in flight (`code_push_requests_in_flight`
minus the metrics request itself). Recorded in `kills-e2.txt`:

- kill 1: 3 requests in flight; kill 2: 9; kill 3: 9; the driver was running at all
  three; 3 of 3 kills done, so 3 restarts (the container was `docker start`ed again
  each time and answered `/healthz`). The in-flight number is sampled just before the
  SIGKILL, not at it, and says nothing about which operations they were.
- Consequences visible afterwards, as with 1.4.0 e1: 14 of the 80 created releases did
  not finish (the driver logged `upload_rel` 409 for the retries, which wait out the
  15-minute upload reclaim) and 15 artifacts were left `uploading`. 80 releases and 67
  patches exist in the database against 66 and 65 acknowledged complete sequences: the
  extra rows are creations whose sequence the kill interrupted (one patch was created
  but its response never arrived, so it is in the database and not in the acknowledged
  list). verify.py checks that every acknowledged creation exists, so none of those
  counts as lost, and an interrupted publish that the CLI saw fail is not a vanished
  one.
- The kills were not aligned to a particular step (commit, rename, status update);
  only that requests were in flight.

## What ran

Locally, one container at a time on port 18471 (published on `127.0.0.1` only), Docker
Desktop on an Apple silicon Mac, SQLite on a named volume (c1: bind mount). The six
runs took about 60 seconds of wall-clock time together (`time` of `all.sh`),
against minutes on ci-build for 1.4.0. Counts match the 1.4.0 runs except e2, which
is not the same shape as 1.4.0's e1 (that ran 73 releases with timed kills). Every
container and volume was removed afterwards; no network was created. Nothing ran on
ci-build.

Configuration: `PRODUCTION` unset (off), `API_KEY=sb_api_repro_<run name>` (a
throwaway derived from the run name, not random), `URL_SIGNING_SECRET` random per run,
`PUBLIC_BASE_URL` and `SHOREBIRD_JWT_ISSUER` `http://127.0.0.1:PORT`, no IdP,
`IDP_ISSUER` unset. 2.0.0 made `IDP_ISSUER` mandatory only in production with an IdP;
this harness uses neither, so it booted unchanged. The 1.4.0 harness used ci-build's
LAN address as `PUBLIC_BASE_URL`; on 2.0.0 without `PRODUCTION=true` that prints the
"not localhost but PRODUCTION is not true" warning, so the local address was used.

Server log check: `log_summary` counts lines of the server's text log format
`METHOD /path -> STATUS (Nms) [id]` (`observability.dart`). Positive control, in
`log-*.txt` per run: the same pattern matches every request (62 to 1602 lines per run,
two sample lines each), so "5xx in log: 0" is not vacuous. 5xx lines: 0 and `unhandled
request error`: 0 in all six runs, including e2 (the log of a SIGKILLed container
survives its restart).

## Files and re-running

Everything the runs need is in this directory (no 1.4.0 file is used). Changes from the
1.4.0 scripts:

- `drive.py`: the final summary print did `len()` of every value but `channel` is an int,
  so it raised after writing its acknowledged-ops file and `run.sh` stopped before
  `verify.py`. Fixed to print ints as they are; nothing else changed.
- `lib.sh`: the port guard uses `ss`, else `lsof`, and refuses to run if neither exists;
  the port is published as `127.0.0.1:PORT`; `HOST_IP` is `127.0.0.1`; the image is
  `ghcr.io/mml555/code-push-server:${IMAGE_TAG:-2.0.0}`; the work directory is this
  directory (`REPRO_DIR` overrides it); `read_back` and `log_summary` save their output (`verify-NAME.txt`, `log-NAME.txt`; `verify-all.txt` here is the six concatenated);
  the log check has the positive control.
- `kill.sh`: new, kills timed to in-flight requests (above); replaces the 1.4.0 one.
- `run.sh`, `pause.sh`: 1.4.0 files, comment lines only changed. `verify.py`,
  `cleanup.sh`: 1.4.0 files unchanged. `all.sh`: the six runs in order.

To re-run (needs docker, python3, curl, openssl, `ss` or `lsof`; pulls the image):

```sh
cd selfhost/evidence/publish-durability-2.0.0
bash all.sh 18471            # or one run: bash run.sh NAME PORT plain|interrupt|resumable PER WORKERS [BIND_SUBDIR]
                             #             bash kill.sh NAME PORT KILLS [MIN_IN_FLIGHT]   bash pause.sh NAME PORT
bash cleanup.sh NAME         # removes a run's container and volume (all.sh does it per run)
```

Raw output of the 2026-11-29 runs is committed: `all.log` (console), `out-*.json` (every
acknowledged operation), `verify-all.txt` (each run's verify.py output), `log-*.txt`, `drv-*.txt`, `kills-e2.txt`. Copied
database directories (`db-*`) are not (git-ignored). `all.log` shows e2's console, whose
`upload_rel` 409 lines are the unfinished uploads described above.

## Not shown

Everything the 1.4.0 README lists as not covered still holds: the real CLI (the driver
was not compared with captured CLI traffic), the iOS flow (only `android` with `aab` and
`aarch64`), user-OAuth or any IdP (the bootstrap API key was used), production mode,
anything time-driven (each run was read back at once, so the 15-minute upload reclaim
and retention sweeps were not seen, nor a restart hours later), large artifacts
(releases 1 to 200 KB, patches 0.5 to 50 KB), host power loss (only SIGKILL and
`docker pause`; the copy is read from the live page cache and WAL), the API read path
(nothing was read back through the API, where the original vanish was seen), same-version
retries, a proxy, Postgres and S3, and an upgrade from an older database (every run
started on an empty database, so the migrations an upgrade runs were not exercised).

Also: arm64 only (1.4.0 ran amd64); only three kills, with no control over which
operation they hit; the in-flight counts are samples taken just before the kill.

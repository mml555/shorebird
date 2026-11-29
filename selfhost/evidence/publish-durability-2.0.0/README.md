# Publish durability on code push server 2.0.0 (2026-11-29)

Re-run of the [1.4.0 vanished-publish check](../publish-durability-1.4.0/README.md)
(STATUS.md open item 3) against `ghcr.io/mml555/code-push-server:2.0.0`
(digest `sha256:7faa83b1e1f6c20d6aff8acdd2f9a79ea1c49ada614110c5d858bf02c5d64c8e`,
arm64 variant, pulled 2026-11-29). Same method: publish through the API with
`drive.py`, then read the database file and the stored bytes back with `verify.py`
from a `docker cp` of `/data`, never the API.

Result: 454 releases, 454 patches and 454 promotes acknowledged, **0 missing** from
the database or from storage, in all six runs. `max(id) = count(*)` held in
`releases`, `patches` and `artifacts` in every run (verify.py checks it and exited 0).

| Run | Conditions | Acknowledged releases / patches / promotes | Missing |
|---|---|---|---|
| a | 2 workers, named volume | 6 / 6 / 6 | 0 |
| b1 | 16 concurrent workers, named volume | 160 / 160 / 160 | 0 |
| c1 | 8 workers, bind mount, 40% of multipart uploads aborted halfway then retried | 80 / 80 / 80 | 0 |
| d1 | 8 workers, resumable uploads (3 chunks) | 80 / 80 / 80 | 0 |
| e1 | 8 workers, aborted uploads, `docker kill` (SIGKILL) and restart scheduled at 12 s, 24 s and 36 s, final SIGKILL before reading | 80 / 80 / 80 | 0 |
| f1 | 8 workers, container at 0.3 CPU and 256 MB, paused 3 s out of every 5 | 48 / 48 / 48 | 0 |

Run a was run twice (the first time its server-log line was overwritten in the
captured output); both gave 6 / 6 / 6, 0 missing. The driver reported 0 errors in
every run. Server log: 0 lines with a 5xx status and 0 `unhandled request error` in
runs a, b1, c1, d1 and f1 (checked, unlike on 1.4.0 where a, e1 and f1 were not).
Run e1's log was not checked: `kill.sh` does not summarise it, and the container
is removed afterwards.

## What ran

Everything ran locally on the owner's Mac (Apple silicon, Docker Desktop), one
container at a time, on port 18471, `127.0.0.1` URLs, SQLite on a named volume (c1:
bind mount). Whole sequence: about 80 seconds (15:38:53 to 15:40:15 EST), because the
Mac is faster than ci-build was; the shape and counts are the 1.4.0 ones except as
below. Every container and volume was removed afterwards; no network was created.
Nothing ran on ci-build.

Configuration: `PRODUCTION` unset (off), `API_KEY` a random per-run value,
`URL_SIGNING_SECRET` random, `PUBLIC_BASE_URL` and `SHOREBIRD_JWT_ISSUER`
`http://127.0.0.1:PORT`, no IdP, `IDP_ISSUER` unset. 2.0.0 made `IDP_ISSUER`
mandatory only in production with an IdP; this harness uses neither, so it booted
unchanged (the server starts without warning because `PUBLIC_BASE_URL` is local).
The 1.4.0 harness set `PUBLIC_BASE_URL` to ci-build's LAN address, which on 2.0.0
without `PRODUCTION=true` would print the "not localhost but PRODUCTION is not true"
warning, so the local address was used.

## Changes to the 1.4.0 scripts

- `drive.py` (copied here): the final summary line did `len()` of every value, but
  `channel` is an int, so the script raised after writing its acknowledged-ops file
  and `run.sh` stopped before `verify.py`. Fixed to print ints as they are. Nothing
  else changed.
- `lib.sh` (copied here): `ss` is not on macOS (port check now uses `lsof`);
  `HOST_IP` defaults to `127.0.0.1`; the image is
  `ghcr.io/mml555/code-push-server:${IMAGE_TAG:-2.0.0}`.
- `run.sh`, `kill.sh`, `pause.sh` (copied here, unchanged) because they source
  `lib.sh` from their own directory. `verify.py` and `cleanup.sh` are the 1.4.0 files,
  used by path. Work files (`drive.py`/`verify.py` links, `out-*.json`, copied
  databases) were kept in a scratch directory and are not committed.
- The runs were started with `REPRO_DIR=<scratch dir> bash run.sh NAME 18471 plain|interrupt|resumable PER WORKERS [BIND]`,
  `bash kill.sh e1 18471 12 3` and `bash pause.sh f1 18471`, with the parameters of
  the 1.4.0 runs, except that run e1 used 10 releases per worker and 8 workers as in
  `kill.sh` (80, not 73 completed as on 1.4.0).

## Not shown

Everything the 1.4.0 README lists as not covered still holds: the real CLI (the
driver was not compared with captured CLI traffic), the iOS flow (only `android` with
`aab` and `aarch64`), user-OAuth or any IdP (the bootstrap API key was used),
production mode, anything time-driven (each run was read back at once, so the
15-minute upload reclaim and retention sweeps were not seen, nor a restart hours
later), large artifacts (releases 1 to 200 KB, patches 0.5 to 50 KB), host power loss
(only SIGKILL and `docker pause`; the copy is read from the live page cache and WAL),
the API read path (nothing was read back through the API, where the original vanish
was seen), same-version retries, a proxy, Postgres and S3, and an upgrade from an
older database (the 21 and 22 schema migrations ran only on an empty database).

Also not shown in this run:

- That the kills in e1 happened. `kill.sh` schedules three SIGKILL and restarts, but
  prints nothing about them, and the driver retries refused connections silently.
  The run took about 43 seconds, long enough for them to have fired, but the restart
  count was not recorded. e1 left no unfinished uploads this time (the driver
  reported 0 errors), unlike 1.4.0, which suggests fewer or milder interruptions
  than before. Treat e1 as weaker evidence than 1.4.0's e1.
- arm64 versus amd64: 1.4.0 ran amd64 on ci-build; this ran the arm64 image on the
  Mac. A bug specific to the amd64 image would not show.
- Duration and volume are the same as before in count but the runs were much
  shorter in time, so slow-storage behaviour is less exercised.

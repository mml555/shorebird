# iPhone device run

These scripts rerun the on-device checks for Route B iOS code push. This is the
canonical copy. The copies under `evidence/ios-cell-*/` are the frozen record of
past runs; do not edit them.

A run builds a small test app (bundle id `dev.selfhost.untab`), installs it,
publishes patches built from edits to its code, and watches the phone's syslog
to see which patch ran.

## Prerequisites

- A Mac with Xcode, a signing identity and a provisioning profile for the bundle id.
- `ios-deploy` and the libimobiledevice tools (`idevicedebug`, `idevicesyslog`,
  `idevicescreenshot`). `devicectl` is not used.
- An iPhone on the same network as the Mac, trusted, with developer mode on.
- A checkout of this repo at `$CLI`, with the CLI built, at the revision named by
  `cli_revision` in `../SUPPORTED_STATE.yaml`.
- The supported cell: `ENGINE_REV` is `lineage.cell_address` and `FLUTTER_REV` is
  `lineage.flutter_selector` in `../SUPPORTED_STATE.yaml`.
- A reachable real artifact CDN that serves that cell (`ARTIFACT_UPSTREAM`).
- Python 3. The control-plane server (`packages/code_push_server`) is started by
  `up.sh`.

## Setup

```sh
cp env.example.sh env.sh      # fill in every REPLACE_ME
```

Releases and patches are signed. `release.sh` creates a key pair in `KEYS_DIR`
(default `$R/keys`) if none is there and reuses it otherwise. Keep `R` outside the
repo, and never commit `private.pem`.

Put `API_KEY` and `URL_SIGNING_SECRET` in a `secrets.sh` that exports them (the
path is `SECRETS_FILE`, default `$R/secrets.sh`). `env.sh` and `secrets.sh` are
git-ignored. Never commit them. A script stops with a message if a required
variable is missing. `DEVRUN_ENV` points the scripts at another env file.

## Scripts

All in `bin/`. Run them in this order.

1. `up.sh` starts the recording artifact origin (`origin.py`), the connection
   proxy (`connproxy.py`) that logs the hosts the Mac-side tooling (CLI, Flutter, Java)
   connects to; the phone does not use it, the syslog
   capture, and the control-plane server. It checks that the CLI resolves
   `ENGINE_REV`. It stops if `ORIGIN_PORT`, `PROXY_PORT` or `SERVER_PORT` is already in use:
   another server on `SERVER_PORT` would answer the readiness check and receive this run's
   app, release and patches. `run_up.sh` just calls it.
2. `release.sh` creates the test app, creates the app on the server, runs
   `shorebird release ios`, re-signs the build, and installs it on the phone.
3. `steps.sh` is the regression sequence: release boots, a combined patch, a
   four-edit patch (p03, p16, p29, p07), one patch that must be refused, then a rollback
   of the four-edit patch.
4. `steps2.sh` is the newer set. Run it after `steps.sh` or straight after `release.sh`: three
   edits that must publish, two that must be refused before upload, then a rollback of
   the newest patch.
5. `steps3.sh` is what analysis version 29 added: three patches (added code, changed
   values and members, deleted code), one that must be refused, then a rollback to the release.
6. `all.sh` runs `steps.sh`, `steps2.sh`, then `steps3.sh`.
7. `steps4.sh` is the `keep_flutter_widgets` setting, on a release of its own:
   `KEEP_WIDGETS=1 VERSION=<another version> release.sh` first, then `steps4.sh` with the
   same `VERSION`. Two patches that use widgets the app never names, then a rollback to the
   release. `all.sh` does not run it.
8. `forced_partial.sh` shows the all-or-nothing rollback: a patch built from two
   edits, then forged copies of it that must each be refused and rolled back. See
   [Forced partial patch](#forced-partial-patch-all-or-nothing-rollback).

`lib.sh` holds the shared helpers: `launch` (under the debugger), `boot` (detached, so a
crash leaves a crash report), `crash_reports` (fetches them) and `patch`. Logs go to `$R/logs`
and screenshots to `$R/shots`.

`shapes/` is the test app: `main.dart` and `tally.dart` are the base, and
`variants.py` applies one named edit (or several joined with `+`) to them.
The variant names are the keys of `V` in `variants.py`, plus `combo` and `base`.

## Rules

- Installs must be upgrade installs. Never uninstall the app. After an uninstall
  the Local Network prompt must be approved again on the phone.
- `release.sh` wipes `$R/work` and creates a new app on the server each time, so
  patch numbers restart. A refused patch takes no number, so `patch` records the
  number each patch got (empty when it did not publish) in `$R/work/patch_numbers.txt`,
  and the rollbacks look theirs up there. A rollback whose patch did not publish
  stops the steps. Rerun `release.sh` before rerunning the steps.
- `R` must be a dedicated directory. `release.sh` deletes `$R/work` and `$R/signed`.
- `up.sh` leaves its processes running. Stop them with the pids in `$R/*.pid`.

## Forced partial patch (all-or-nothing rollback)

`packages/shorebird_cli/tool/route_b_forge_partial_patch.dart` is a selfhost
test instrument, not part of the shipping CLI. It publishes a Route B patch
that is built to fail, to show the engine rolling back every target the launch
attached when one target fails. The CLI refuses such a patch before upload, so
this tool is the only way one reaches the server.

It takes the container a normal `shorebird patch` produced
(`<app>/build/route_b/patch.sbrbptch`), makes its last target fail (the modes are
below), signs the new bytes with the release's patch private key, checks the
signature against the public key, and publishes a NEW patch on the same
release. It refuses to run without `--i-know-this-is-a-test-patch`.

Limits to know first:

- It only works for customer-signed releases (the device-run setup, built with
  your own key). The server answers 400 to a client `hash_signature` on a
  managed-signing release.
- The container is re-serialized, so the additive `binding` header field a real
  patch carries is dropped. The device ignores it.
- The server does not record the release's build id, so the tool cannot check
  that the container belongs to the release. It prints the container's build
  id next to the release version before publishing; comparing them is the
  operator's check.
- `--channel` is required and must already exist; the tool never creates one.
  A channel named `stable` also needs `--allow-stable`.

```sh
# after a normal `shorebird patch` (the good case: it applies)
cd $CLI/packages/shorebird_cli
dart run tool/route_b_forge_partial_patch.dart --i-know-this-is-a-test-patch \
  --container <app>/build/route_b/patch.sbrbptch \
  --private-key <private.pem> --public-key <public.pem> \
  --app-id <app_id> --release-version "$VERSION" --channel <existing channel> \
  --dry-run    # forges and verifies, publishes nothing
```

The tool forges the last target in one of five ways (at most one flag):

| Mode | Last target | Newest engine | Older engines (each cell says which) |
| --- | --- | --- | --- |
| default (append) | a new target with a bogus selector and a copy of the first payload | `REFUSED (target-missing)` | up to 64abe347: crash |
| `--retarget-last` | the last real target, renamed to a bogus selector, with its own payload | `REFUSED (target-missing)` | `REFUSED (target-missing)` |
| `--reuse-first-payload` | the last real target, with its own selector and the first target's payload | `REFUSED (invalid-bytecode)`, after `ROUTEB: payload library <uri> is already loaded` | up to 64abe347: crash |
| `--bad-format-last` | the last real target, with its own selector, whose payload's bytecode format version word is `0xFFFFFFFF` | `REFUSED (invalid-bytecode)`, after `ROUTEB: payload does not load, refused: <reason>` (engines after 88a7bf8c) | up to 88a7bf8c: abort before main, `Unsupported Dart bytecode format version` |
| `--unresolve-last` | the last real target, with its own selector, whose payload's `dart:core` (`--unresolve-uri`) is `dart:cor_` | `REFUSED (invalid-bytecode)`, after `ROUTEB: payload does not load, refused: <reason>` (engines after 88a7bf8c) | up to 88a7bf8c: abort before main, `Unable to find library ...` |

The two load-failure modes need an engine whose Dart has
mml555/dart-sdk-shorebird-lineage#11; engines up to 88a7bf8c abort before main:

- `--bad-format-last` keeps the payload byte for byte except bytes 4 to 7, the
  uint32 format version after the magic. The Dart bytecode binary is
  little-endian (`Reader::ReadUInt32` in `runtime/vm/bytecode_reader.h`): magic
  `0x44424333` (bytes `33 43 42 44`), then the version, which the VM
  requires to be 3 (`KernelBytecode::kBytecodeFormatVersion`). The tool refuses
  to forge a payload that does not start with the magic.
- `--unresolve-last` reads the payload's string table (header word at byte 12
  is its offset; then the one-byte and two-byte string counts, one uint32 end
  offset per string, and the contents concatenated). Every one-byte string
  that equals the URI gets its last character replaced by `_` (`dart:core`
  becomes `dart:cor_`; `~` if the URI already ends in `_`), so lengths and
  offsets do not move. It refuses if no string equals the URI, if any other
  string contains it (for example `dart:core_patch`), or if the replacement
  string already exists. A raw byte search is not used: it would also hit
  strings that meet inside the concatenated contents. The tool proves only that
  the string is in the table, not that the payload reads it as a library
  reference; if it does not, the boot shows `applied N/N` and the run reports
  FAIL, never a false PASS. The unit tests build bytecode from the same layout
  the tool assumes; the check against a compiler-made payload is the device run.
- Both need two or more targets whose last payload differs from the first (the
  tool checks), keep every earlier target unchanged, and cannot be combined with
  `--retarget-last`, `--reuse-first-payload` or each other. `--bogus-selector`
  has no effect with them.

Engines up to 64abe347 (cell 97f91aff) load a target's payload before they look
up its selector. When the payload's library is already loaded, the app crashes
(a segfault in `Exceptions::JumpToFrame`) instead of rolling back. Later engines
look up the selector first and refuse an already-loaded library
(dart-sdk-shorebird-lineage#10). Only `--reuse-first-payload` reaches that
check. The append mode is refused earlier, at the selector.

`--retarget-last` and `--reuse-first-payload` need a patch built from two edits in
different functions, such as `p06_async_return+p03_setstate_closure`, whose last
payload differs from the first (the tool checks). In the forged patch, N in the
expected line below is the number of targets before the last one.

`bin/forced_partial.sh` runs the whole sequence: the patch built from
`p06_async_return+p03_setstate_closure` (3 targets in the shapes app), then each
mode in `FORGE_MODES` (default all three; use `FORGE_MODES=retarget-last` on
engines up to 64abe347). With that patch, the rollback reads 2/2 for
`--retarget-last` and `--reuse-first-payload` and 3/3 for the append mode. Each
forged patch is downloaded, booted, and booted again once the updater has marked
it bad. The script prints `PASS` or `FAIL` per mode, fails on any crash report the
phone wrote during the run, and exits 1 on a failure. Patches go to `stable`, the
channel the app polls. Logs go to `$R/logs/forced_partial`.

The forged container is always written to `<container>.partial` (or `--out`).
Drop `--dry-run` to publish; it needs `SHOREBIRD_TOKEN` and
`SHOREBIRD_HOSTED_URL` (what `env.sh` exports) and the engine `patch` tool
(`$CLI/bin/cache/artifacts/patch/patch`, or `--patch-tool`). `--bogus-selector`
overrides the fake name.

Expected device log. The normal patch applies and the app shows the patched
behaviour. The forced partial logs the forged target as `REFUSED (...)`, with the
reason the table gives, then

```
rolled back N/N attached targets, main runs the release code
```

where N is the number of real targets the patch attached: 1 for a one-target
patch. The app shows release behaviour, not the patched one. The updater then
marks the forged patch bad (`Patch <n> is known bad, skipping`), and the next
boot runs the previous patch again.

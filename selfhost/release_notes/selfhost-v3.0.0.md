# selfhost-v3.0.0

The annotated tag message and the GitHub release text for `selfhost-v3.0.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file, then create `selfhost-v3.0.0` on its merge
   commit (or a later `main` commit). The tag must contain CLI
   `cli_revision` `20187589`, which `main` has had since #327:

```sh
git tag -a selfhost-v3.0.0 -F selfhost/release_notes/selfhost-v3.0.0.md <merge sha>
```

No `code_push_server-v*` tag is needed: the server pin is still `2.0.0`, which is
published. A `selfhost-v*` tag does not create `:3.0.0` or move `:latest`; the
workflow only gives it a traceability image tag (`:selfhost-v3.0.0`) and
`:source-<sha>`. It is the ref `bootstrap_selfhost.sh` picks as the newest.

The version is 3.0.0 because upgrading from `selfhost-v2.1.0` can make something
that worked stop working without a change on your side: `shorebird release`
against a self-hosted server with no patch-signing key now refuses to build.
There is no written versioning policy for `selfhost-v*` tags; this follows
precedent. `code_push_server` went to 2.0.0, and `selfhost-v2.0.0` with it,
because a setting became mandatory. One smaller change can also need action:
`run_native.sh`'s `artifact_proxy` now listens on loopback only (upgrade step
5). Otherwise the server image pin (`2.0.0`), its `.env`, its compose files and
its database are unchanged, and the toolchain is the same Flutter 3.50 cell as
`selfhost-v2.1.0`.

## Pins

```
server image        ghcr.io/mml555/code-push-server:2.0.0 (both compose files; unchanged)
supported cell      e987fc45b94a695ca7033d2957064b5bb0ecb11a  (30 members, macos-ios-android; unchanged)
engine              93adf4fb25a26fe25e07bf953af33c0a48c435f2  (Dart e3f6fa90, Flutter 3.50; unchanged)
cli_revision        20187589813a58d670a5085fa44e367b938b9fb9  (1.6.144+selfhost.1)
flutter_selector    38eec0481707dd785befa219edf7fb1141df901e  (unchanged)
cell distribution   release cell-e987fc45 (unchanged)
```

The bootstrap installs the CLI at `cli_revision` above. It is the same version
(1.6.144+selfhost.1) as `selfhost-v2.1.0`'s, at a later commit (#327's merge of
`main`). Its `packages/shorebird_cli` differs from `7f14e427`'s only in
`releaser.dart`, `release_command.dart` and their tests; `bin/internal` is
unchanged, so the Flutter selector and the cell are the same.

## Qualification: read this before pinning

- The engine, cell, updater and compiler are the same as in `selfhost-v2.1.0`,
  so that release's qualification (Linux chain, iPhone and Android device runs,
  with the gaps it lists) carries over unchanged. Nothing was re-run for this
  release.
- The supported CLI `20187589` was not itself run through the chain or on a
  device. The refusal it adds fires only when no key is given; a release with a
  key takes the same path as before. `releaser_test.dart` and
  `release_command_test.dart` cover the refusal.
- `tool/check_supported_state_record.sh` passes on `main`: CLI `20187589` selects
  selector `38eec048`, which selects cell `e987fc45`.

## What changed for users since selfhost-v2.1.0

- **A self-hosted release with no signing key is refused (#327).** On a
  self-hosted server, `shorebird release` with neither `--public-key-path` nor
  `--public-key-cmd` used to build unsigned. It now exits with code 64 before it
  builds, and the message names the key flags and `--no-patch-signing`. With a
  key, or with `--no-patch-signing`, nothing changes. On Shorebird's hosted
  service, which uses a managed key, nothing changes. The docs and the repository's
  own scripts that release against a self-hosted server now pass one or the
  other; `selfhost/SIGNING.md` and `selfhost/GETTING_STARTED.md` describe it.
- **`artifact_proxy` takes `BIND_ADDRESS` (#329).** An IP literal; a host name is
  refused. Unset keeps the old behavior (every interface), so the Docker mirror
  is unchanged.
- **`selfhost/cdn/run_native.sh` changed (#329)**. It is the way to run the
  mirror without Docker, and was already in `selfhost-v2.1.0` with
  `artifact_proxy` on every interface and its port fixed at 8081. It now binds
  `artifact_proxy` to `127.0.0.1` (Caddy still listens on every interface on
  `HTTP_PORT`), reads `PROXY_PORT` (default 8081), and, with
  `MIRROR_TTL=<seconds>` (default 0, never), stops Caddy and `artifact_proxy` on
  its own after that long if `stop` never ran. Set `MIRROR_TTL` a little above a
  CI job's timeout. `bootstrap_selfhost.sh --start-mirror` uses Docker and is
  not affected.
- **`run_native.sh stop` finds its processes however `--state` is written
  (#331).** Before, a relative `--state`, one with a trailing slash, or one
  reached through a symlink made `stop` delete the pid files and leave Caddy and
  `artifact_proxy` running, with no message. A pid file naming a process that
  isn't the mirror's is still left alone, and now `stop` says so.
- **Docs (#328).** `README.md` names server image `2.0.0` (amd64 and arm64), and
  `selfhost/STATUS.md` keeps one paragraph on withdrawn and superseded cells
  instead of three.
- `code_push_server` itself is unchanged: its `CHANGELOG.md` has an Unreleased
  entry for the docs and tools above, and no `code_push_server-v*` tag is needed.

## Upgrading from selfhost-v2.1.0

1. Server: nothing to do. Keep `ghcr.io/mml555/code-push-server:2.0.0`. There is
   no `.env`, compose, Caddyfile or migration change.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision`. The engine is the same as in `selfhost-v2.1.0`.
3. **Release scripts and CI jobs that run `shorebird release` against your
   server need one of these, or they will exit 64:**
   - Sign (recommended). Generate an RSA key pair once, with the commands the
     repository's own scripts use:

     ```sh
     openssl genrsa -out private.pem 2048
     openssl rsa -in private.pem -pubout -out public.pem
     ```

     Pass `--public-key-path public.pem` to `shorebird release`, and
     `--public-key-path public.pem --private-key-path private.pem` to every
     `shorebird patch` for that release. For a KMS or HSM use `--public-key-cmd`
     and `--sign-cmd` instead. Back the private key up, encrypted, off the
     signing machine: there is no rotation and no revocation, and a lost key
     means you cannot patch the releases built with it. See
     `selfhost/SIGNING.md`; `patch_verification: strict` in the checked-in
     `shorebird.yaml` makes the device re-check the signature on every boot.
   - Or keep releasing unsigned: add `--no-patch-signing` to
     `shorebird release`. Devices then accept whatever patch the server offers,
     with no signature check: anyone who controls or breaks into your server
     can ship code to every installed copy. It cannot be combined with a key.
4. Apps already released are not affected: the refusal applies only to cutting a
   new release. An app already released unsigned stays unsigned, and patching it
   needs no key.
5. If you run the mirror with `run_native.sh`: its proxy is now loopback only.
   Nothing on another machine can reach it directly; go through Caddy on
   `HTTP_PORT`.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.0.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```

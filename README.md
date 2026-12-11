## Shorebird — self-hosted fork 🐦

> **This is a self-hosted fork of [Shorebird](https://github.com/shorebirdtech/shorebird).**
> It adds a **self-hosted code-push control plane** so you can run Flutter
> over-the-air updates entirely on your own infrastructure. The unmodified,
> version-pinned Shorebird CLI and on-device updater talk to **your** server, so
> no runtime request depends on `api.shorebird.dev` — and there's no
> per-app/per-user pricing.
>
> **Start here → [`selfhost/GETTING_STARTED.md`](selfhost/GETTING_STARTED.md)**, from nothing to a patched app
> · self-host docs: [`selfhost/README.md`](selfhost/README.md)

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](./LICENSE-MIT)
[![License: Apache](https://img.shields.io/badge/license-Apache-orange.svg)](./LICENSE-APACHE)

## What this fork adds

Upstream Shorebird's CLI and updater point at Shorebird's hosted service
(`api.shorebird.dev`). This fork keeps the CLI and updater **unmodified and
version-pinned**, and adds a drop-in server they talk to instead:

- **[`packages/code_push_server`](packages/code_push_server/README.md)** — the
  self-hosted control plane. One command (`./setup.sh`) brings up releases,
  patches, channels, partial rollouts, multi-tenancy, IdP login, analytics, and
  ops on your own infra. Runs single-container (SQLite + local disk) by default,
  or Postgres + an S3-compatible store (SeaweedFS in compose) for scale.
- **[`selfhost/`](selfhost/README.md)** — the self-host documentation set:
  architecture, API reference, integration guide, iOS code signing, and the
  go-live runbook.

## Getting Started

Follow [`selfhost/GETTING_STARTED.md`](selfhost/GETTING_STARTED.md), pinned to a
`selfhost-v*` release tag rather than `main`. It installs this
fork's CLI, starts the artifact mirror the CLI needs and the server, then releases and
patches an app. Upstream's installer does not work here: it installs upstream's CLI,
whose engine is not this fork's.

The server alone is `packages/code_push_server/setup.sh`, which generates secrets, pulls
the prebuilt image (`ghcr.io/mml555/code-push-server:2.4.0`, amd64 and arm64), starts it and
prints the next steps; see [`packages/code_push_server/README.md`](packages/code_push_server/README.md).

For general code-push concepts, upstream's docs at https://docs.shorebird.dev still
apply: this fork keeps the CLI's wire contract.

## Packages

This repository is a monorepo. The package added by this fork is listed first,
then the one it modifies; the rest are inherited unchanged from upstream
Shorebird:

| Package                                                                         | Description                                                                             |
| ------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| [code_push_server](packages/code_push_server/README.md)                         | **This fork:** self-hosted Shorebird control plane (server)                             |
| [shorebird_cli](packages/shorebird_cli/README.md)                               | **Fork build** (`+selfhost.N`): command-line for interacting with Shorebird services    |
| [shorebird_code_push_client](packages/shorebird_code_push_client/README.md)     | Dart library which allows Dart applications to interact with the Shorebird CodePush API |
| [shorebird_code_push_protocol](packages/shorebird_code_push_protocol/README.md) | Dart library which contains common interfaces used by Shorebird CodePush                |
| [redis_client](packages/redis_client/README.md)                                 | Dart library for interacting with Redis                                                 |
| [scoped_deps](packages/scoped_deps/README.md)                                   | A simple dependency injection library built on Zones                                    |

For more information, please refer to the documentation for each package.

## Contributing

This is a self-hosted fork; contributions here concern the self-hosted server
and its docs. For upstream Shorebird itself, see the
[Shorebird Discord](https://discord.gg/shorebird). The developer setup below
applies to working in this repository.

### Environment setup

Working on Shorebird needs a Dart SDK of the version CI runs, the current
stable. The scripts below take one of that version from your PATH, including
the one inside a Flutter checkout, and otherwise fetch it from the Dart
archive into `~/.cache/shorebird-dart-sdks`.

`./scripts/bootstrap.sh` will run `pub get` all packages in the repository.

### Running tests

`./tool/agent-verify.sh` runs `shorebird_ci verify` and the same format, analyze and test steps CI runs,
over every workspace package, and skips each package whose inputs already
passed. A single package is `dart test` in that package's directory.

`code_push_server` is standalone — it has its own `pubspec.lock` and is not a
workspace member — so run its tests from its own directory:

```
cd packages/code_push_server && dart test -x integration
```

`-x integration` skips the tests that need a live Postgres/an S3 store.

To generate a coverage report, install `lcov` and `very_good_cli`:

```
brew install lcov
dart pub global activate very_good_cli
```

Then run tests with the `--coverage` flag, from the packages directory:

```
very_good test -r --coverage
genhtml coverage/lcov.info -o coverage
```

(If you run it in the root, it will find packages in bin/cache/flutter and try
to run tests there, some of which will fail.)

You can view the generated coverage report via:

```
open coverage/index.html
```

### Tracking coverage

The following command will generate a coverage report for the Dart packages:

```bash
dart test --coverage=coverage && dart pub global run coverage:format_coverage --lcov --in=coverage --out=coverage/lcov.info --packages=.dart_tool/package_config.json --check-ignore
```

## License

Shorebird projects are licensed for use under either Apache License, Version 2.0
(LICENSE-APACHE or http://www.apache.org/licenses/LICENSE-2.0) MIT license
(LICENSE-MIT or http://opensource.org/licenses/MIT) at your option.

See our license philosophy for more information on why we license files this
way:
https://handbook.shorebird.dev/engineering/#licensing-philosophy

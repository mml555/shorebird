# CLI c1f5afa0: the HCPP default in a real Android release build

2026-12-13, on the Mac. This was a build check, not a device run.

## Question

Upstream #4644, ported in #497, puts the cached Flutter checkout on a local `stable` branch. Before it, flutter_tools reported channel `[user-branch]` and took master defaults. In this Flutter that includes the Hybrid Composition++ platform-view mode (`hcpp` in `features.dart`: on for master and beta, off for stable). With no `--[no-]enable-hcpp`, `flutter_command.dart` `enableHcpp` takes the channel's value, and Gradle writes it into the merged manifest as `io.flutter.embedding.android.EnableHcpp`.

## What ran

[`run.sh`](run.sh) did the following:
1. It bootstrapped `fork/main` `19b80239` fresh ([`bootstrap.txt`](bootstrap.txt)). The CLI trees are the same as at `c1f5afa0`. It printed Flutter `0fcf42b4` and engine `213c9dfe`.
2. It created a fresh `flutter create` app and ran `flutter build apk --release` twice with the Flutter that the CLI installed:
   - first on the local `stable` branch that the CLI leaves;
   - then detached at the same revision, as the CLI left it before #4644.
3. It read the APK's `AndroidManifest.xml` with `aapt2 dump xmltree`.

Flutter's downloads went through the forwarding relay of the cell 213c9dfe Android run, because Gradle refuses a plain-http Maven repository off loopback.

## Result

| Checkout | `flutter --version` channel | `EnableHcpp` in the built APK |
| --- | --- | --- |
| local `stable` branch (CLI c1f5afa0) | `stable` | none ([`build_stable.txt`](build_stable.txt)) |
| detached (CLI before #4644) | `[user-branch]` | `true` ([`build_detached.txt`](build_detached.txt)) |

In engine `6940024c`, `FlutterEngineFlags.ENABLE_HCPP` passes `--enable-hcpp-and-surface-control` only when the entry is set. With no entry, HCPP is off.

So before the port, a release built through the CLI turned HCPP on in every Android app. It now stays off, as on upstream stable. The framework version is `3.50.2-0.0.pre-571` both ways.

Not checked: a patch built from such a release, and any app that sets `EnableHcpp` in its own manifest. The app's entry wins over the default in both cases.

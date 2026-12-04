# `shorebird releases production` against code_push_server, by hand

2026-12-04, on the Mac, by hand. Not on a device and not against a deployed server.

- **CLI:** `packages/shorebird_cli` at `193bb83c` (the #402 merge), compiled with `dart compile kernel`.
- **Server:** `packages/code_push_server` at `193bb83c`, run locally with `dart run bin/server.dart`.
- **Data:** a copy of the server data from the iOS run of cell 70f295fa ([`ios-cell-70f295fa`](../../engine/route_b/evidence/ios-cell-70f295fa/RESULT.md)). It has one iOS-only release, `1.0.0+83`. Only the data was copied; no device took part. Migration 27 applied to this existing sqlite database on start without error.

Each `--set` prints the server's answer to the `PUT`. A separate show (a `GET`) followed each set.

## Transcript

```text
$ shorebird releases production --release-version 1.0.0+83
Starting Fetching releases...
Done Fetching releases
Starting Fetching release production...
Done Fetching release production
ios:      not production (automatic)
exit=0
$ shorebird releases production --release-version 1.0.0+83 --platform ios --set production
Starting Fetching releases...
Done Fetching releases
Starting Setting the ios production setting to production...
Done Setting the ios production setting to production
Set the production setting of release "1.0.0+83" to production.
ios:      production (marked production)
exit=0
$ shorebird releases production --release-version 1.0.0+83
Starting Fetching releases...
Done Fetching releases
Starting Fetching release production...
Done Fetching release production
ios:      production (marked production)
exit=0
$ shorebird releases production --release-version 1.0.0+83 --platform ios --set not-production
Starting Fetching releases...
Done Fetching releases
Starting Setting the ios production setting to not_production...
Done Setting the ios production setting to not_production
Set the production setting of release "1.0.0+83" to not-production.
ios:      not production (marked not production)
exit=0
$ shorebird releases production --release-version 1.0.0+83 --platform ios
Starting Fetching releases...
Done Fetching releases
Starting Fetching release production...
Done Fetching release production
ios:      not production (marked not production)
exit=0
$ shorebird releases production --release-version 1.0.0+83 --platform ios --set automatic
Starting Fetching releases...
Done Fetching releases
Starting Setting the ios production setting to automatic...
Done Setting the ios production setting to automatic
Set the production setting of release "1.0.0+83" to automatic.
ios:      not production (automatic)
exit=0
$ shorebird releases production --release-version 1.0.0+83
Starting Fetching releases...
Done Fetching releases
Starting Fetching release production...
Done Fetching release production
ios:      not production (automatic)
exit=0
$ shorebird releases production --release-version 1.0.0+83 --platform android
Starting Fetching releases...
Done Fetching releases
Release "1.0.0+83" has no android platform.
Platforms on this release: ios
If you aren't sure why this command failed, re-run with the --verbose flag to see more information.
exit=64
$ shorebird releases production --release-version 9.9.9+1
Starting Fetching releases...
Done Fetching releases
No release with version "9.9.9+1" for app "fdab46b1-6d9b-61e2-fbda-1089634345fa".
Run "shorebird releases list --app-id fdab46b1-6d9b-61e2-fbda-1089634345fa" to see its release versions.
If you aren't sure why this command failed, re-run with the --verbose flag to see more information.
exit=64
```

## Not run

- An Android or a mixed Android and iOS release.
- `--json`.
- The path where one platform is set and the next fails.
- The server's own refusals: 400 for a bad platform or setting, 404 for a platform the release lacks. The CLI checks platforms before it calls the server, so it never meets them; `api_test.dart` covers them.
- A store source (`App Store`, `Google Play`): the server never sends one.
- A deployed server.

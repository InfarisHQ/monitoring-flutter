# Guard App Monitoring for Flutter

`infaris_monitoring_flutter` sends crashes, Flutter framework errors, logs and
breadcrumbs from a Flutter app (iOS, Android and web) to Guard by Infaris.
Every error carries the app version, build number, platform, OS version and
device model, and Guard computes crash-free sessions and users per release.

It builds on [`infaris_monitoring`](../dart) (pure Dart), which holds the
queue, offline buffer, retry and sampling.

Full guide: [Monitor a Flutter app](https://docs.infaris.com/en/pulseguard/app-monitoring-flutter)
on docs.infaris.com.

## Install

The package is not on pub.dev yet. Add it to `pubspec.yaml` as a git
dependency from the public mirror, pinned to the version Guard shows under
Install > Flutter, then run `flutter pub get`:

```yaml
dependencies:
  infaris_monitoring_flutter:
    git:
      url: https://github.com/InfarisHQ/monitoring-flutter.git
      path: flutter
      ref: v0.1.0
```

Create the key in Guard: App Monitoring > your app > Install > Flutter. Use
the environment's **browser key** (`pgmb_…`): an app binary can be unpacked,
so the SDK refuses server keys (`pgm_`, `pgme_`). A browser key can only add
error and log lines; it cannot read anything.

```dart
import 'package:flutter/material.dart';
import 'package:infaris_monitoring_flutter/infaris_monitoring_flutter.dart';

Future<void> main() => InfarisMonitoringFlutter.init(
      const InfarisMonitoringOptions(
        apiKey: String.fromEnvironment('GUARD_KEY'),
        environment: 'production',
        userIdSalt: 'shop-app', // any fixed value per app
      ),
      appRunner: () => runApp(const MyApp()),
    );
```

```bash
flutter run --dart-define=GUARD_KEY=pgmb_...
```

Call `init` first in `main` and do other start-up work (Firebase, dependency
injection) inside `appRunner`, so the binding and `runApp` share the guarded
zone. Apps that call `runApp` themselves use `InfarisMonitoringFlutter.setup`
and `guardZone: false`.

Add the navigator observer so errors are listed under the current screen and
navigation shows up as breadcrumbs:

```dart
MaterialApp(navigatorObservers: [InfarisNavigatorObserver()]);
```

Only route names are recorded, never route arguments.

## What is captured

| Source | Level in Guard | Counts as a crash |
| --- | --- | --- |
| `PlatformDispatcher.onError`, the guarded zone | `fatal` | yes |
| `FlutterError.onError` (build, layout and paint errors) | `error` | no |
| `InfarisMonitoring.captureException(e, stackTrace: s)` | `error` (`fatal: true` for a crash) | only with `fatal: true` |
| `InfarisMonitoring.log('…', level: 'warn')` | the level you pass | no |

Existing `FlutterError.onError` and `PlatformDispatcher.onError` handlers
(Crashlytics, your own) keep working: the SDK reports and then calls them.

Context on every line:

- **release** and **build number** from `pubspec.yaml` (`version: 2.4.0+112`),
  through `package_info_plus`; set `release`/`buildNumber` to override.
- **platform**, **OS version**, **device model** and manufacturer, through
  `device_info_plus`.
- **user**: `InfarisMonitoring.setUser(id)` sends only the first 32 hex
  characters of SHA-256 over `userIdSalt:id`. Guard counts distinct users with
  it; the id itself never leaves the device.
- **breadcrumbs**: the last 50 (`maxBreadcrumbs`), with navigation and
  lifecycle added automatically and your own through
  `InfarisMonitoring.addBreadcrumb('Tapped pay', category: 'ui')`.
- **tags**: `mobile`, `platform:<platform>` and anything from `setTag`.

## Sessions and crash-free rate

Each app run sends one `info` line (`source: mobile.session`) with a random run
id. A run that also sent a `fatal` line is a crashed session. Guard shows
crash-free sessions and crash-free users per release on the App Monitoring
page. A new run starts after 30 minutes in the background (`newRunAfter`).
Turn it off with `trackSessions: false`; the session lines count towards the
monthly log quota.

## Offline buffer, retry and sampling

- Entries are queued and sent every 10 seconds (`flushInterval`), at once for a
  crash, and when the app goes to the background.
- Without a connection, or on a 429 or 5xx, the queue is kept and retried with
  exponential back-off (at most 5 minutes; `Retry-After` is honoured). On iOS,
  Android and desktop the queue is also written to the application support
  directory, so a crash just before the app died is sent on the next start. On
  the web it lives in memory.
- At most `maxQueueSize` (200) entries are kept; the oldest go first.
- `sampleRate` (0..1) is decided once per run: a sampled run sends everything,
  an unsampled run nothing. The crash-free rate stays correct.
- `maxEventsPerMinute` (60) caps crash loops.
- `beforeSend` can change or drop any entry.

## Obfuscated and web builds

- **Flutter web** builds are JavaScript. Upload the `main.dart.js.map` from
  `flutter build web --source-maps` through Guard's existing source-map upload
  (`POST /api/app-monitoring/source-maps` with the monitor's server key, see
  `@infaris/monitoring`), with the same `release`, and Guard shows the Dart
  source lines. Guard accepts maps up to 2 MB; the map of a larger app is
  refused for now.
- **iOS and Android** release builds with `--obfuscate --split-debug-info`
  send obfuscated stacks. Guard groups them correctly (the frames are stable
  per build), but cannot de-obfuscate them yet: the symbol files are native
  ELF/dSYM files that Guard's source-map pipeline does not read. Keep the
  `--split-debug-info` folder per build and use `flutter symbolize` locally
  until Guard supports it. Without `--obfuscate`, stacks are readable as is.

## Development

```bash
flutter pub get
flutter test
```

`pubspec_overrides.yaml` points at `../dart` inside the monorepo; it is not
published (`.pubignore`).

## Publishing

Publish `../dart` first when it changed, then this package, from its folder:
`dart pub publish` (core) and `flutter pub publish` (this one). Bump `version`
in `pubspec.yaml` and `sdkVersion` in `../dart/lib/src/options.dart`, and add a
line to `CHANGELOG.md`.

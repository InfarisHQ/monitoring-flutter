# Guard App Monitoring for Dart

`infaris_monitoring` sends errors, crashes, log lines and breadcrumbs from a
Dart app to Guard by Infaris, with an offline buffer, retry with back-off,
per-run sampling and a hashed user id. It runs everywhere Dart runs (VM,
Flutter on iOS and Android, desktop and the web).

**Flutter apps** use [`infaris_monitoring_flutter`](../flutter), which builds
on this package and also hooks the framework's error handlers and reads the
app version and device model.

## Install

```bash
dart pub add infaris_monitoring
```

```dart
import 'package:infaris_monitoring/infaris_monitoring.dart';

Future<void> main() async {
  await InfarisMonitoring.init(const InfarisMonitoringOptions(
    apiKey: 'pgmb_...', // the environment's browser key
    release: '2.4.0',
    buildNumber: '112',
  ));

  InfarisMonitoring.runGuarded(() {
    // your app; uncaught async errors are reported as crashes
  });
}
```

Only the public browser key (`pgmb_…`) is accepted; server keys stay on the
server. The key is sent as `X-Api-Key` to
`POST https://api.infaris.com/api/app-monitoring/ingest`.

## API

| Call | What it does |
| --- | --- |
| `captureException(e, stackTrace: s, fatal: false)` | An error; `fatal: true` marks a crash |
| `log(message, level: 'warn')` | An application log line (`trace` … `fatal`) |
| `addBreadcrumb(message, category: 'ui')` | Context attached to the next errors |
| `setUser(id)` | Salted SHA-256 hash of the id on every line (`userIdSalt`) |
| `setRoute(name)` | The screen errors are listed under |
| `setTag(key, value)` | A low-cardinality tag `key:value` |
| `flush()` / `close()` | Send now / send and stop |

Options: see `InfarisMonitoringOptions` (`sampleRate`, `maxEventsPerMinute`,
`maxQueueSize`, `flushInterval`, `trackSessions`, `beforeSend`, …). Pass a
`FileOfflineStore` to `init` to keep unsent entries across restarts.

## Development

```bash
dart pub get
dart test
dart analyze
```

Publish with `dart pub publish` from this folder; bump `version` and
`sdkVersion` (`lib/src/options.dart`) together.

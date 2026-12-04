import 'dart:async';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:infaris_monitoring/infaris_monitoring.dart';

import 'platform_facts.dart';

/// Guard by Infaris App Monitoring for Flutter.
///
/// ```dart
/// Future<void> main() => InfarisMonitoringFlutter.init(
///       const InfarisMonitoringOptions(apiKey: 'pgmb_…'),
///       appRunner: () => runApp(const MyApp()),
///     );
/// ```
///
/// Reports Flutter framework errors (`FlutterError.onError`), uncaught
/// errors (`PlatformDispatcher.onError` and a guarded zone) and fills in
/// version, build number, platform, OS version and device model. Everything
/// else (`captureException`, `log`, `addBreadcrumb`, `setUser`) is on
/// [InfarisMonitoring].
abstract final class InfarisMonitoringFlutter {
  static _LifecycleWatcher? _lifecycle;
  static FlutterExceptionHandler? _previousFlutterHandler;
  static ErrorCallback? _previousPlatformHandler;
  static bool _hooked = false;

  /// Starts monitoring, then runs [appRunner].
  ///
  /// Call it first in `main`, and put other start-up work (Firebase, DI) in
  /// [appRunner]: with [guardZone] the binding and `runApp` must share one
  /// zone. [newRunAfter] starts a new session when the app returns after at
  /// least that long in the background.
  static Future<void> init(
    InfarisMonitoringOptions options, {
    required FutureOr<void> Function() appRunner,
    bool guardZone = true,
    bool reportFlutterErrors = true,
    Duration newRunAfter = const Duration(minutes: 30),
    DeviceContext? device,
    Transport? transport,
    OfflineStore? store,
  }) {
    Future<void> body() async {
      await setup(
        options,
        reportFlutterErrors: reportFlutterErrors,
        newRunAfter: newRunAfter,
        device: device,
        transport: transport,
        store: store,
      );
      await appRunner();
    }

    if (!guardZone) return body();
    final done = Completer<void>();
    runZonedGuarded(
      () => body().then(done.complete, onError: (Object e, StackTrace s) {
        _report(e, s, source: 'zone');
        if (!done.isCompleted) done.complete();
      }),
      (error, stack) => _report(error, stack, source: 'zone'),
    );
    return done.future;
  }

  /// [init] without running the app, for apps that call `runApp` themselves.
  static Future<MonitoringClient?> setup(
    InfarisMonitoringOptions options, {
    bool reportFlutterErrors = true,
    Duration newRunAfter = const Duration(minutes: 30),
    DeviceContext? device,
    Transport? transport,
    OfflineStore? store,
  }) async {
    final binding = WidgetsFlutterBinding.ensureInitialized();
    final app = await readAppFacts();
    final client = await InfarisMonitoring.init(
      options.withDefaults(
        serviceName: app.appId,
        release: app.version,
        buildNumber: app.buildNumber,
      ),
      device: device ?? await readDeviceContext(),
      transport: transport,
      store: store ?? await defaultOfflineStore(),
    );
    if (client == null) return null;
    if (reportFlutterErrors) _hookErrors();
    _lifecycle?.dispose();
    _lifecycle = _LifecycleWatcher(binding, newRunAfter)..attach();
    return client;
  }

  /// Unhooks the handlers and stops the client (tests, hot restart).
  static Future<void> close() async {
    _lifecycle?.dispose();
    _lifecycle = null;
    if (_hooked) {
      FlutterError.onError = _previousFlutterHandler;
      PlatformDispatcher.instance.onError = _previousPlatformHandler;
      _hooked = false;
    }
    await InfarisMonitoring.close();
  }

  static void _hookErrors() {
    if (_hooked) return;
    _hooked = true;
    _previousFlutterHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!details.silent) {
        InfarisMonitoring.captureException(
          details.exception,
          stackTrace: details.stack,
          source: 'FlutterError',
          properties: {
            if (details.library != null) 'library': details.library,
            if (details.context != null)
              'context': details.context!.toDescription(),
          },
        );
      }
      final previous = _previousFlutterHandler;
      if (previous != null) {
        previous(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    _previousPlatformHandler = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _report(error, stack, source: 'PlatformDispatcher');
      // Leave the outcome to the app's own handler, or the engine's default.
      return _previousPlatformHandler?.call(error, stack) ?? false;
    };
  }

  static void _report(Object error, StackTrace stack,
      {required String source}) {
    InfarisMonitoring.captureException(
      error,
      stackTrace: stack,
      fatal: true,
      source: source,
    );
  }
}

/// Flushes when the app goes to the background and starts a new run after
/// a long absence.
class _LifecycleWatcher with WidgetsBindingObserver {
  _LifecycleWatcher(this.binding, this.newRunAfter);

  final WidgetsBinding binding;
  final Duration newRunAfter;
  DateTime? _backgroundSince;

  void attach() => binding.addObserver(this);

  void dispose() => binding.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final client = InfarisMonitoring.client;
    if (client == null) return;
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _backgroundSince ??= DateTime.now();
        unawaited(client.flush());
      case AppLifecycleState.resumed:
        final since = _backgroundSince;
        _backgroundSince = null;
        if (since != null && DateTime.now().difference(since) >= newRunAfter) {
          client.startNewRun();
        } else {
          client.addBreadcrumb(
            Breadcrumb(message: 'App resumed', category: 'lifecycle'),
          );
        }
      case AppLifecycleState.inactive:
        break;
    }
  }
}

/// Exposed for tests.
@visibleForTesting
WidgetsBindingObserver? get debugLifecycleWatcher =>
    InfarisMonitoringFlutter._lifecycle;

import 'dart:async';

import 'breadcrumbs.dart';
import 'client.dart';
import 'device_context.dart';
import 'offline_store.dart';
import 'options.dart';
import 'transport.dart';

/// Guard by Infaris App Monitoring for Dart apps.
///
/// ```dart
/// await InfarisMonitoring.init(const InfarisMonitoringOptions(
///   apiKey: 'pgmb_…',
///   release: '2.4.0',
///   buildNumber: '112',
/// ));
/// InfarisMonitoring.captureException(error, stackTrace: stack);
/// ```
///
/// Flutter apps use `InfarisMonitoringFlutter.init` from
/// `package:infaris_monitoring_flutter`, which also hooks the framework's
/// error handlers and fills in the device model.
abstract final class InfarisMonitoring {
  static MonitoringClient? _client;

  /// The active client, or null before [init] (or after [close]).
  static MonitoringClient? get client => _client;

  /// Starts monitoring. Returns null and stays off when [options] carries no
  /// public `pgmb_` key. Calling it again replaces the previous client.
  static Future<MonitoringClient?> init(
    InfarisMonitoringOptions options, {
    DeviceContext? device,
    Transport? transport,
    OfflineStore? store,
    DateTime Function()? clock,
    double Function()? random,
  }) async {
    await _client?.close();
    _client = null;
    final client = MonitoringClient(
      options,
      device: device,
      transport: transport,
      store: store,
      clock: clock,
      random: random,
    );
    if (!client.enabled) return null;
    _client = client;
    await client.start();
    return client;
  }

  /// Reports an error. Use `fatal: true` for an unhandled error that ends
  /// the run; it counts as a crash in the crash-free rate.
  static bool captureException(
    Object error, {
    StackTrace? stackTrace,
    bool fatal = false,
    String? source,
    Map<String, Object?>? properties,
    List<String>? tags,
  }) =>
      _client?.captureException(
        error,
        stackTrace: stackTrace,
        fatal: fatal,
        source: source,
        properties: properties,
        tags: tags,
      ) ??
      false;

  /// Sends an application log line: `trace`, `debug`, `info`, `warn`,
  /// `error` or `fatal`.
  static bool log(
    String message, {
    String level = 'info',
    Map<String, Object?>? properties,
    List<String>? tags,
  }) =>
      _client?.log(message, level: level, properties: properties, tags: tags) ??
      false;

  static void addBreadcrumb(
    String message, {
    String category = 'app',
    String level = 'info',
    Map<String, Object?>? data,
  }) =>
      _client?.addBreadcrumb(Breadcrumb(
        message: message,
        category: category,
        level: level,
        data: data,
      ));

  /// Sets the signed-in user. Only a salted SHA-256 hash leaves the device.
  static void setUser(String? id) => _client?.setUser(id);

  static void setRoute(String? route) => _client?.setRoute(route);

  static void setTag(String key, String? value) => _client?.setTag(key, value);

  /// Runs [body] in a zone that reports uncaught asynchronous errors as
  /// crashes. Flutter: `runApp` inside it.
  static R? runGuarded<R>(R Function() body) => runZonedGuarded(
        body,
        (error, stack) => captureException(
          error,
          stackTrace: stack,
          fatal: true,
          source: 'zone',
        ),
      );

  static Future<void> flush() => _client?.flush() ?? Future.value();

  static Future<void> close() async {
    final client = _client;
    _client = null;
    await client?.close();
  }
}

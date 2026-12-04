import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'breadcrumbs.dart';
import 'device_context.dart';
import 'offline_store.dart';
import 'options.dart';
import 'transport.dart';
import 'user_hash.dart';

/// Levels Guard knows for an application line.
const _levels = {'trace', 'debug', 'info', 'warn', 'error', 'fatal'};

const _maxBackoff = Duration(minutes: 5);

/// Whether [apiKey] is an ingest-only key that may ship inside an app.
bool isPublicIngestKey(String? apiKey) {
  final trimmed = apiKey?.trim() ?? '';
  return trimmed.startsWith('pgmb_') && trimmed.length > 5;
}

/// The queue, sampling, offline buffer and sending behind
/// [InfarisMonitoring]. One per app; create it through `init`.
class MonitoringClient {
  MonitoringClient(
    this.options, {
    DeviceContext? device,
    Transport? transport,
    OfflineStore? store,
    DateTime Function()? clock,
    double Function()? random,
  })  : device = device ?? DeviceContext.detect(),
        _transport = transport ?? HttpTransport(),
        _store = store ?? MemoryOfflineStore(),
        _clock = clock ?? (() => DateTime.now().toUtc()),
        _random = random ?? Random().nextDouble,
        breadcrumbs = BreadcrumbBuffer(options.maxBreadcrumbs) {
    final key = options.apiKey.trim();
    if (!isPublicIngestKey(key)) {
      _disabledReason = key.isEmpty
          ? 'no apiKey'
          : 'refusing a non-public key (expected "pgmb_…")';
    }
    _ingestUrl = Uri.parse(
      '${options.endpoint.trim().replaceAll(RegExp(r'/+$'), '')}'
      '/api/app-monitoring/ingest',
    );
    sampled = _decideSample();
    runId = _newRunId();
  }

  final InfarisMonitoringOptions options;
  DeviceContext device;
  final BreadcrumbBuffer breadcrumbs;
  final Transport _transport;
  final OfflineStore _store;
  final DateTime Function() _clock;
  final double Function() _random;
  late final Uri _ingestUrl;

  /// Whether this run reports at all (see [InfarisMonitoringOptions.sampleRate]).
  late bool sampled;

  /// Id of this app run; Guard counts crash-free runs per release with it.
  late String runId;

  String? _userHash;
  String? _route;
  final Map<String, String> _tags = {};

  final List<String> _queue = [];
  String? _disabledReason;
  bool _closed = false;
  bool _runCrashed = false;
  int _consecutiveFailures = 0;
  DateTime? _backoffUntil;
  Future<void>? _inflight;
  Timer? _timer;
  DateTime _windowStart = DateTime.fromMillisecondsSinceEpoch(0);
  int _windowCount = 0;

  /// Entries dropped because the queue was full, the rate cap was hit or the
  /// key was refused.
  int dropped = 0;

  /// Entries Guard accepted.
  int sent = 0;

  /// Why the client is off, or null when it sends.
  String? get disabledReason => _disabledReason;

  bool get enabled => _disabledReason == null && !_closed;

  /// Entries waiting to be sent (newest last).
  List<String> get pending => List.unmodifiable(_queue);

  /// Restores entries a previous run could not send, records the run start
  /// and starts the flush timer.
  Future<void> start() async {
    if (!enabled) {
      _debug('disabled: $_disabledReason');
      return;
    }
    final restored = await _store.load();
    if (restored.isNotEmpty) {
      _queue.insertAll(0, restored);
      _trimQueue();
      _debug('restored ${restored.length} unsent entries');
    }
    _recordRunStart();
    _timer = Timer.periodic(options.flushInterval, (_) => flush());
  }

  /// Starts a new app run (a new session), e.g. when the app comes back
  /// after a long time in the background.
  void startNewRun() {
    runId = _newRunId();
    sampled = _decideSample();
    _runCrashed = false;
    breadcrumbs.clear();
    _recordRunStart();
  }

  /// Sets the user for the following entries; the id is hashed before it
  /// leaves the device. `null` clears it.
  void setUser(String? id) {
    _userHash = id == null || id.isEmpty
        ? null
        : hashUserId(id, salt: options.userIdSalt);
  }

  /// The current screen; errors are listed under it in Guard.
  void setRoute(String? route) {
    _route = route == null || route.isEmpty ? null : _cap(route, 200);
  }

  /// A low-cardinality label added to every entry, e.g. `flavor: beta`.
  void setTag(String key, String? value) {
    if (value == null) {
      _tags.remove(key);
    } else {
      _tags[_cap(key, 32)] = _cap(value, 32);
    }
  }

  void addBreadcrumb(Breadcrumb crumb) => breadcrumbs.add(crumb);

  /// Queues an error. [fatal] marks an unhandled error that ends the run
  /// (it counts as a crash). Returns whether it was queued.
  bool captureException(
    Object error, {
    StackTrace? stackTrace,
    bool fatal = false,
    String? source,
    String? path,
    Map<String, Object?>? properties,
    List<String>? tags,
  }) {
    final stack = stackTrace ??
        (error is Error ? error.stackTrace : null) ??
        StackTrace.current;
    final queued = _enqueue(
      level: fatal ? 'fatal' : 'error',
      message: _cap(_describe(error), 4000),
      stack: _cap(stack.toString(), 8000),
      source: source ?? 'captureException',
      path: path,
      properties: {
        'errorType': error.runtimeType.toString(),
        ...?properties,
      },
      tags: tags,
      withBreadcrumbs: true,
    );
    if (queued && fatal) {
      _runCrashed = true;
      // The app may be gone in a moment: keep it on disk, then try to send.
      unawaited(_persist().then((_) => flush()));
    }
    return queued;
  }

  /// Queues an application log line (`info`, `warn`, `error`, …).
  bool log(
    String message, {
    String level = 'info',
    String? source,
    String? path,
    Map<String, Object?>? properties,
    List<String>? tags,
  }) {
    final normalized = level.toLowerCase();
    return _enqueue(
      level: _levels.contains(normalized) ? normalized : 'info',
      message: _cap(message, 4000),
      source: source ?? 'log',
      path: path,
      properties: properties,
      tags: tags,
      withBreadcrumbs: normalized == 'error' || normalized == 'fatal',
    );
  }

  /// Sends what is queued. A call during a running send waits for it and
  /// then sends what was queued meanwhile.
  Future<void> flush() {
    final running = _inflight;
    if (running != null) {
      return running.then((_) => _queue.isEmpty ? null : flush());
    }
    final next = _flushOnce().whenComplete(() => _inflight = null);
    _inflight = next;
    return next;
  }

  /// Flushes once more and stops the timer.
  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    await flush();
    await _persist();
    _closed = true;
    _transport.close();
  }

  // ─── internals ──────────────────────────────────────────────────────

  bool _decideSample() {
    final rate =
        options.sampleRate.isFinite ? options.sampleRate.clamp(0.0, 1.0) : 1.0;
    if (rate <= 0) return false;
    if (rate >= 1) return true;
    return _random() < rate;
  }

  void _recordRunStart() {
    if (!options.trackSessions) return;
    _enqueue(
      level: 'info',
      message: 'App run started',
      source: 'mobile.session',
      path: 'session.start',
      properties: const {},
      withBreadcrumbs: false,
      countsTowardsCap: false,
    );
  }

  bool _enqueue({
    required String level,
    required String message,
    String? stack,
    required String source,
    String? path,
    Map<String, Object?>? properties,
    List<String>? tags,
    required bool withBreadcrumbs,
    bool countsTowardsCap = true,
  }) {
    if (!enabled || !sampled) return false;
    if (countsTowardsCap && !_withinRate()) {
      dropped++;
      return false;
    }
    final now = _clock();
    Map<String, Object?>? entry = {
      'timestamp': now.toIso8601String(),
      'method': 'APP_ERROR',
      'path': path ?? _route ?? source,
      'host': options.serviceName ?? 'app',
      'statusCode': 0,
      'duration': 0,
      'environment': options.environment,
      'errorMessage': message,
      if (stack != null && stack.isNotEmpty) 'errorStack': stack,
      'level': level,
      'source': source,
      if (options.serviceName != null) 'serviceName': options.serviceName,
      if (options.release != null) 'version': options.release,
      if (options.commitSha != null) 'commitSha': options.commitSha,
      'tags': [
        'mobile',
        'platform:${device.platform}',
        for (final e in _tags.entries) '${e.key}:${e.value}',
        ...?tags,
      ].take(30).toList(),
      'properties': {
        ...?properties,
        'mobile': _mobileContext(),
        if (withBreadcrumbs && breadcrumbs.length > 0)
          'breadcrumbs': [for (final b in breadcrumbs.snapshot()) b.toJson()],
        'sdk': 'dart/$sdkVersion',
      },
    };
    final hook = options.beforeSend;
    if (hook != null) {
      try {
        entry = hook(entry);
      } catch (e) {
        _debug('beforeSend threw: $e');
      }
      if (entry == null) return false;
    }
    final String encoded;
    try {
      encoded = jsonEncode(entry, toEncodable: (v) => v.toString());
    } catch (e) {
      _debug('entry not encodable: $e');
      return false;
    }
    _queue.add(encoded);
    _trimQueue();
    if (_queue.length >= options.maxBatchSize) unawaited(flush());
    return true;
  }

  Map<String, Object?> _mobileContext() => {
        ...device.toJson(),
        if (options.release != null) 'appVersion': options.release,
        if (options.buildNumber != null) 'buildNumber': options.buildNumber,
        'runId': runId,
        if (_userHash != null) 'userHash': _userHash,
        if (_runCrashed) 'afterCrash': true,
      };

  bool _withinRate() {
    final now = _clock();
    if (now.difference(_windowStart) >= const Duration(minutes: 1)) {
      _windowStart = now;
      _windowCount = 0;
    }
    _windowCount++;
    return _windowCount <= options.maxEventsPerMinute;
  }

  void _trimQueue() {
    final excess = _queue.length - options.maxQueueSize;
    if (excess > 0) {
      _queue.removeRange(0, excess);
      dropped += excess;
    }
  }

  Future<void> _flushOnce() async {
    if (_disabledReason != null || _queue.isEmpty) return;
    final until = _backoffUntil;
    if (until != null && _clock().isBefore(until)) return;

    final batch = _queue.take(options.maxBatchSize.clamp(1, 500)).toList();
    final body = '{"logs":[${batch.join(',')}]}';
    _queue.removeRange(0, batch.length);
    try {
      final res = await _transport.send(
        _ingestUrl,
        {
          'Content-Type': 'application/json',
          'X-Api-Key': options.apiKey.trim(),
        },
        body,
      );
      final status = res.statusCode;
      if (status >= 200 && status < 300) {
        sent += batch.length;
        _consecutiveFailures = 0;
        _backoffUntil = null;
        _debug('sent ${batch.length} entries');
        await _persist();
        return;
      }
      if (status == 401 || status == 403) {
        // The key will not fix itself: stop, and forget what is stored.
        _disabledReason = 'API key rejected ($status)';
        dropped += batch.length + _queue.length;
        _queue.clear();
        await _store.save(const []);
        _debug(_disabledReason!);
        return;
      }
      if (status == 429 || status >= 500) {
        _requeue(batch);
        _backoff(res.retryAfter);
        _debug('ingest answered $status; retrying later');
        await _persist();
        return;
      }
      // Another 4xx: the batch itself is wrong; retrying will not help.
      dropped += batch.length;
      _debug('ingest refused the batch ($status); dropped');
      await _persist();
    } catch (e) {
      // Offline, DNS, timeout: keep everything for later.
      _requeue(batch);
      _backoff(null);
      _debug('send failed ($e); retrying later');
      await _persist();
    }
  }

  void _requeue(List<String> batch) {
    _queue.insertAll(0, batch);
    _trimQueue();
  }

  void _backoff(Duration? retryAfter) {
    _consecutiveFailures++;
    final exp = Duration(
      milliseconds: min(
        _maxBackoff.inMilliseconds,
        1000 * pow(2, min(_consecutiveFailures, 16)).toInt(),
      ),
    );
    final wait = retryAfter ?? exp;
    _backoffUntil = _clock().add(wait > _maxBackoff ? _maxBackoff : wait);
  }

  Future<void> _persist() => _store.save(List.of(_queue));

  String _newRunId() {
    final rnd = Random.secure();
    return List.generate(16, (_) => rnd.nextInt(16).toRadixString(16)).join();
  }

  void _debug(String message) {
    if (options.debug) developer.log(message, name: 'guard.monitoring');
  }
}

String _describe(Object error) {
  try {
    return error.toString();
  } catch (_) {
    return error.runtimeType.toString();
  }
}

String _cap(String value, int max) =>
    value.length <= max ? value : value.substring(0, max);

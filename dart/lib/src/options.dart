/// Default Guard API base URL (without `/api`).
const String defaultEndpoint = 'https://api.infaris.com';

/// Version of this SDK, sent with every batch as `sdk` in the properties.
const String sdkVersion = '0.1.0';

/// Changes or drops one entry right before it is queued. Return `null` to
/// drop it. The map is the JSON line that Guard receives.
typedef BeforeSend = Map<String, Object?>? Function(Map<String, Object?> entry);

/// Settings for [InfarisMonitoring.init].
class InfarisMonitoringOptions {
  const InfarisMonitoringOptions({
    required this.apiKey,
    this.endpoint = defaultEndpoint,
    this.environment = 'production',
    this.serviceName,
    this.release,
    this.buildNumber,
    this.commitSha,
    this.sampleRate = 1.0,
    this.maxEventsPerMinute = 60,
    this.maxBreadcrumbs = 50,
    this.maxQueueSize = 200,
    this.maxBatchSize = 50,
    this.flushInterval = const Duration(seconds: 10),
    this.trackSessions = true,
    this.userIdSalt,
    this.debug = false,
    this.beforeSend,
  });

  /// Public ingest key of an App Monitoring environment (`pgmb_…`). An app
  /// binary can be unpacked, so only this ingest-only key is accepted; server
  /// keys (`pgm_`, `pgme_`) are refused and the SDK stays off.
  final String apiKey;

  /// Guard API base URL without `/api`. Default: `https://api.infaris.com`.
  final String endpoint;

  /// App environment, e.g. `production`, `staging` or `development`.
  final String environment;

  /// Name shown in Guard, e.g. `shop-app`. Default: `app`.
  final String? serviceName;

  /// Version of the build, e.g. `2.4.0` (Flutter: `version` before the `+`).
  /// Guard groups crash-free sessions per release.
  final String? release;

  /// Build number, e.g. `112` (Flutter: the part after the `+`).
  final String? buildNumber;

  /// Commit of the build, optional.
  final String? commitSha;

  /// Share of app runs that report, 0..1. Decided once per run, so a sampled
  /// run sends everything and the crash-free rate stays unbiased.
  final double sampleRate;

  /// Cap on errors and log lines per minute, against crash loops.
  final int maxEventsPerMinute;

  /// Breadcrumbs kept in memory and attached to every error.
  final int maxBreadcrumbs;

  /// Entries kept while offline; the oldest are dropped beyond this.
  final int maxQueueSize;

  /// Entries per request (the ingest accepts at most 500).
  final int maxBatchSize;

  /// How often queued entries are sent.
  final Duration flushInterval;

  /// Send one line per app run so Guard can compute crash-free sessions and
  /// users per release. Counts as a log line in the quota.
  final bool trackSessions;

  /// Salt for [InfarisMonitoring.setUser]: the id is sent as a SHA-256 hash of
  /// `salt:id`, never as is. Use a fixed value per app.
  final String? userIdSalt;

  /// Log what the SDK does through `dart:developer`.
  final bool debug;

  /// Last chance to change or drop an entry.
  final BeforeSend? beforeSend;

  /// A copy with the build facts the Flutter package reads from the
  /// platform; values set by the app win.
  InfarisMonitoringOptions withDefaults({
    String? serviceName,
    String? release,
    String? buildNumber,
  }) =>
      InfarisMonitoringOptions(
        apiKey: apiKey,
        endpoint: endpoint,
        environment: environment,
        serviceName: this.serviceName ?? serviceName,
        release: this.release ?? release,
        buildNumber: this.buildNumber ?? buildNumber,
        commitSha: commitSha,
        sampleRate: sampleRate,
        maxEventsPerMinute: maxEventsPerMinute,
        maxBreadcrumbs: maxBreadcrumbs,
        maxQueueSize: maxQueueSize,
        maxBatchSize: maxBatchSize,
        flushInterval: flushInterval,
        trackSessions: trackSessions,
        userIdSalt: userIdSalt,
        debug: debug,
        beforeSend: beforeSend,
      );
}

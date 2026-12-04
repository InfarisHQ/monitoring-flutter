import 'dart:convert';
import 'dart:io';

import 'package:infaris_monitoring/infaris_monitoring.dart';
import 'package:test/test.dart';

class FakeTransport implements Transport {
  final requests = <({Uri url, Map<String, String> headers, String body})>[];
  final responses = <Object>[]; // TransportResponse or an exception to throw

  List<Map<String, dynamic>> get sentLogs => [
        for (final r in requests)
          ...((jsonDecode(r.body) as Map)['logs'] as List)
              .cast<Map<String, dynamic>>(),
      ];

  @override
  Future<TransportResponse> send(
    Uri url,
    Map<String, String> headers,
    String body,
  ) async {
    requests.add((url: url, headers: headers, body: body));
    final next = responses.isEmpty
        ? const TransportResponse(202)
        : responses.removeAt(0);
    if (next is TransportResponse) return next;
    throw next;
  }

  @override
  void close() {}
}

const device = DeviceContext(
  platform: 'android',
  osVersion: '14 (SDK 34)',
  model: 'Pixel 8',
);

InfarisMonitoringOptions opts({
  String apiKey = 'pgmb_test',
  double sampleRate = 1,
  bool trackSessions = false,
  int maxQueueSize = 200,
  int maxEventsPerMinute = 60,
  BeforeSend? beforeSend,
}) =>
    InfarisMonitoringOptions(
      apiKey: apiKey,
      endpoint: 'https://api.example.test/',
      environment: 'production',
      serviceName: 'shop-app',
      release: '2.4.0',
      buildNumber: '112',
      sampleRate: sampleRate,
      trackSessions: trackSessions,
      maxQueueSize: maxQueueSize,
      maxEventsPerMinute: maxEventsPerMinute,
      flushInterval: const Duration(hours: 1),
      userIdSalt: 'salt',
      beforeSend: beforeSend,
    );

void main() {
  late FakeTransport transport;
  late DateTime now;

  MonitoringClient client(InfarisMonitoringOptions o, {OfflineStore? store}) =>
      MonitoringClient(
        o,
        device: device,
        transport: transport,
        store: store,
        clock: () => now,
        random: () => 0.5,
      );

  setUp(() {
    transport = FakeTransport();
    now = DateTime.utc(2026, 12, 4, 10);
  });

  tearDown(() => InfarisMonitoring.close());

  test('refuses server keys and stays off', () async {
    for (final key in ['', 'pgm_secret', 'pgme_secret', 'pgmb_']) {
      final c = client(opts(apiKey: key));
      expect(c.enabled, isFalse, reason: key);
      expect(c.captureException(StateError('x')), isFalse);
    }
    expect(
      await InfarisMonitoring.init(opts(apiKey: 'pgm_x'), transport: transport),
      isNull,
    );
    expect(transport.requests, isEmpty);
  });

  test('sends an error with mobile context, breadcrumbs and the key header',
      () async {
    final c = client(opts());
    await c.start();
    c.setRoute('/checkout');
    c.setUser('user-42');
    c.addBreadcrumb(Breadcrumb(message: 'Tapped pay', category: 'ui'));
    expect(
      c.captureException(StateError('Cart is empty'),
          stackTrace: StackTrace.fromString(
              '#0      Cart.pay (package:shop/src/cart.dart:12:5)')),
      isTrue,
    );
    await c.flush();

    final req = transport.requests.single;
    expect(req.url.toString(),
        'https://api.example.test/api/app-monitoring/ingest');
    expect(req.headers['X-Api-Key'], 'pgmb_test');
    final log = transport.sentLogs.single;
    expect(log['method'], 'APP_ERROR');
    expect(log['level'], 'error');
    expect(log['path'], '/checkout');
    expect(log['version'], '2.4.0');
    expect(log['errorMessage'], 'Bad state: Cart is empty');
    expect(log['errorStack'], contains('package:shop/src/cart.dart'));
    expect(log['tags'], containsAll(['mobile', 'platform:android']));
    final props = log['properties'] as Map;
    final mobile = props['mobile'] as Map;
    expect(mobile['platform'], 'android');
    expect(mobile['osVersion'], '14 (SDK 34)');
    expect(mobile['device'], 'Pixel 8');
    expect(mobile['appVersion'], '2.4.0');
    expect(mobile['buildNumber'], '112');
    expect(mobile['runId'], matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(mobile['userHash'], hashUserId('user-42', salt: 'salt'));
    expect(jsonEncode(log), isNot(contains('user-42')));
    expect((props['breadcrumbs'] as List).single['message'], 'Tapped pay');
    expect(props['errorType'], 'StateError');
  });

  test('records one session line per run and marks fatal errors', () async {
    final c = client(opts(trackSessions: true));
    await c.start();
    c.captureException(Exception('boom'), fatal: true, source: 'zone');
    await c.flush();
    final logs = transport.sentLogs;
    expect(logs.first['source'], 'mobile.session');
    expect(logs.first['level'], 'info');
    expect(logs.first['path'], 'session.start');
    expect(logs.last['level'], 'fatal');
    final runIds = logs.map((l) => (l['properties'] as Map)['mobile']['runId']);
    expect(runIds.toSet(), hasLength(1));

    c.startNewRun();
    await c.flush();
    final second = (transport.sentLogs.last['properties'] as Map)['mobile'];
    expect(second['runId'], isNot(runIds.first));
  });

  test('sampling is decided per run', () {
    final off = MonitoringClient(opts(sampleRate: 0.25),
        device: device, transport: transport, random: () => 0.5);
    expect(off.sampled, isFalse);
    expect(off.log('hello'), isFalse);
    final on = MonitoringClient(opts(sampleRate: 0.25),
        device: device, transport: transport, random: () => 0.1);
    expect(on.sampled, isTrue);
    expect(on.log('hello'), isTrue);
  });

  test('caps events per minute', () {
    final c = client(opts(maxEventsPerMinute: 3));
    final accepted = [for (var i = 0; i < 5; i++) c.log('line $i')];
    expect(accepted, [true, true, true, false, false]);
    now = now.add(const Duration(minutes: 1));
    expect(c.log('next minute'), isTrue);
  });

  test('keeps entries offline, backs off and retries', () async {
    final store = MemoryOfflineStore();
    final c = client(opts(), store: store);
    await c.start();
    transport.responses.add(const SocketException('offline'));
    c.log('first');
    await c.flush();
    expect(c.pending, hasLength(1));
    expect(await store.load(), hasLength(1));

    // Inside the back-off window nothing is sent.
    await c.flush();
    expect(transport.requests, hasLength(1));

    now = now.add(const Duration(seconds: 5));
    await c.flush();
    expect(transport.requests, hasLength(2));
    expect(c.pending, isEmpty);
    expect(await store.load(), isEmpty);
    expect(c.sent, 1);
  });

  test('honours Retry-After on 429', () async {
    final c = client(opts());
    await c.start();
    transport.responses
        .add(const TransportResponse(429, retryAfter: Duration(seconds: 30)));
    c.log('x');
    await c.flush();
    now = now.add(const Duration(seconds: 20));
    await c.flush();
    expect(transport.requests, hasLength(1));
    now = now.add(const Duration(seconds: 11));
    await c.flush();
    expect(transport.requests, hasLength(2));
  });

  test('restores entries a previous run could not send', () async {
    final store = MemoryOfflineStore();
    final first = client(opts(), store: store);
    await first.start();
    transport.responses.add(const SocketException('offline'));
    first.captureException(StateError('crash'), fatal: true);
    await first.flush();

    final second = client(opts(), store: store);
    await second.start();
    await second.flush();
    expect(transport.sentLogs.last['errorMessage'], 'Bad state: crash');
  });

  test('stops on a rejected key and forgets the queue', () async {
    final store = MemoryOfflineStore();
    final c = client(opts(), store: store);
    await c.start();
    transport.responses.add(const TransportResponse(403));
    c.log('a');
    c.log('b');
    await c.flush();
    expect(c.disabledReason, contains('403'));
    expect(c.pending, isEmpty);
    expect(await store.load(), isEmpty);
    expect(c.log('c'), isFalse);
  });

  test('drops the oldest entries beyond the queue size', () {
    final c = client(opts(maxQueueSize: 2));
    c.log('1');
    c.log('2');
    c.log('3');
    expect(c.pending.map((e) => (jsonDecode(e) as Map)['errorMessage']),
        ['2', '3']);
    expect(c.dropped, 1);
  });

  test('beforeSend can change or drop an entry', () {
    final c = client(opts(
      beforeSend: (e) => e['errorMessage'] == 'drop me'
          ? null
          : {...e, 'errorMessage': 'changed'},
    ));
    expect(c.log('drop me'), isFalse);
    expect(c.log('keep'), isTrue);
    expect((jsonDecode(c.pending.single) as Map)['errorMessage'], 'changed');
  });

  test('runGuarded reports uncaught async errors as fatal', () async {
    await InfarisMonitoring.init(opts(), device: device, transport: transport);
    InfarisMonitoring.runGuarded(() {
      Future<void>(() => throw StateError('async boom'));
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await InfarisMonitoring.flush();
    final fatal = transport.sentLogs.where((l) => l['level'] == 'fatal');
    expect(fatal.single['errorMessage'], 'Bad state: async boom');
    expect(fatal.single['source'], 'zone');
  });

  test('FileOfflineStore round-trips and tolerates a broken file', () async {
    final dir = await Directory.systemTemp.createTemp('guard-store');
    addTearDown(() => dir.delete(recursive: true));
    final store = FileOfflineStore('${dir.path}/queue.json');
    expect(await store.load(), isEmpty);
    await store.save(['{"a":1}', '{"b":2}']);
    expect(await store.load(), ['{"a":1}', '{"b":2}']);
    await File('${dir.path}/queue.json').writeAsString('{not json');
    expect(await store.load(), isEmpty);
    await store.save(const []);
    expect(File('${dir.path}/queue.json').existsSync(), isFalse);
  });

  test('withDefaults keeps values the app set', () {
    final o = opts().withDefaults(
      serviceName: 'from-platform',
      release: '9.9.9',
      buildNumber: '999',
    );
    expect(o.serviceName, 'shop-app');
    expect(o.release, '2.4.0');
    const bare = InfarisMonitoringOptions(apiKey: 'pgmb_x');
    final filled = bare.withDefaults(release: '1.2.3', buildNumber: '7');
    expect(filled.release, '1.2.3');
    expect(filled.buildNumber, '7');
  });

  test('hashUserId is stable, salted and not the id', () {
    expect(hashUserId('42', salt: 'a'), hashUserId('42', salt: 'a'));
    expect(hashUserId('42', salt: 'a'), isNot(hashUserId('42', salt: 'b')));
    expect(hashUserId('42'), hasLength(32));
  });
}

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infaris_monitoring_flutter/infaris_monitoring_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';

class FakeTransport implements Transport {
  final bodies = <String>[];

  List<Map<String, dynamic>> get logs => [
        for (final b in bodies)
          ...((jsonDecode(b) as Map)['logs'] as List)
              .cast<Map<String, dynamic>>(),
      ];

  @override
  Future<TransportResponse> send(
    Uri url,
    Map<String, String> headers,
    String body,
  ) async {
    bodies.add(body);
    return const TransportResponse(202);
  }

  @override
  void close() {}
}

const device =
    DeviceContext(platform: 'ios', osVersion: '17.5', model: 'iPhone15,2');

const options = InfarisMonitoringOptions(
  apiKey: 'pgmb_test',
  endpoint: 'https://api.example.test',
  flushInterval: Duration(hours: 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeTransport transport;
  late FlutterExceptionHandler? originalFlutterHandler;

  setUp(() {
    transport = FakeTransport();
    originalFlutterHandler = FlutterError.onError;
    // The test framework fails a test on any reported error; the SDK chains
    // to whatever handler was there, so give it a quiet one.
    FlutterError.onError = (_) {};
    PackageInfo.setMockInitialValues(
      appName: 'Shop',
      packageName: 'nl.example.shop',
      version: '2.4.0',
      buildNumber: '112',
      buildSignature: '',
    );
  });

  tearDown(() async {
    await InfarisMonitoringFlutter.close();
    FlutterError.onError = originalFlutterHandler;
  });

  Future<MonitoringClient> start(
      {Duration newRunAfter = const Duration(minutes: 30)}) async {
    final client = await InfarisMonitoringFlutter.setup(
      options,
      device: device,
      transport: transport,
      store: MemoryOfflineStore(),
      newRunAfter: newRunAfter,
    );
    return client!;
  }

  test('reads version, build number and app id from the platform', () async {
    await start();
    await InfarisMonitoring.flush();
    final session = transport.logs.single;
    expect(session['source'], 'mobile.session');
    expect(session['version'], '2.4.0');
    expect(session['serviceName'], 'nl.example.shop');
    final mobile = (session['properties'] as Map)['mobile'] as Map;
    expect(mobile['buildNumber'], '112');
    expect(mobile['platform'], 'ios');
    expect(mobile['device'], 'iPhone15,2');
  });

  test('reports Flutter framework errors and keeps the previous handler',
      () async {
    final seen = <FlutterErrorDetails>[];
    FlutterError.onError = seen.add;
    await start();
    FlutterError.reportError(FlutterErrorDetails(
      exception: StateError('overflow'),
      stack: StackTrace.fromString(
          '#0      Row.build (package:shop/src/row.dart:3:1)'),
      library: 'rendering library',
    ));
    FlutterError.reportError(FlutterErrorDetails(
      exception: StateError('quiet'),
      silent: true,
    ));
    await InfarisMonitoring.flush();
    final errors =
        transport.logs.where((l) => l['source'] == 'FlutterError').toList();
    expect(errors, hasLength(1));
    expect(errors.single['level'], 'error');
    expect(errors.single['errorMessage'], 'Bad state: overflow');
    expect(
        (errors.single['properties'] as Map)['library'], 'rendering library');
    expect(seen, hasLength(2));
  });

  test('reports uncaught errors from the platform dispatcher as fatal',
      () async {
    await start();
    final handled = PlatformDispatcher.instance.onError!(
      StateError('uncaught'),
      StackTrace.current,
    );
    expect(handled, isFalse);
    await InfarisMonitoring.flush();
    final fatal = transport.logs.where((l) => l['level'] == 'fatal').single;
    expect(fatal['source'], 'PlatformDispatcher');
    expect(fatal['errorMessage'], 'Bad state: uncaught');
  });

  test('close restores the previous handlers', () async {
    void quiet(FlutterErrorDetails _) {}
    FlutterError.onError = quiet;
    await start();
    expect(FlutterError.onError, isNot(quiet));
    await InfarisMonitoringFlutter.close();
    expect(FlutterError.onError, quiet);
  });

  test('a long background starts a new run', () async {
    final client = await start(newRunAfter: Duration.zero);
    final first = client.runId;
    debugLifecycleWatcher!.didChangeAppLifecycleState(AppLifecycleState.paused);
    debugLifecycleWatcher!
        .didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(client.runId, isNot(first));
    await InfarisMonitoring.flush();
    expect(transport.logs.where((l) => l['source'] == 'mobile.session'),
        hasLength(2));
  });

  testWidgets('the navigator observer records screens without arguments',
      (tester) async {
    // Outside the fake clock: the SDK's flush timer is a real timer.
    await tester.runAsync(() => start());
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Navigator(
        key: navigatorKey,
        observers: [InfarisNavigatorObserver()],
        initialRoute: '/',
        onGenerateRoute: (settings) => PageRouteBuilder<void>(
          settings: settings,
          pageBuilder: (_, __, ___) => Text(settings.name ?? ''),
        ),
      ),
    ));
    navigatorKey.currentState!
        .pushNamed('/cart', arguments: {'email': 'a@b.nl'});
    await tester.pumpAndSettle();
    InfarisMonitoring.captureException(StateError('pay failed'));
    await tester.runAsync(InfarisMonitoring.flush);

    final error = transport.logs.firstWhere((l) => l['level'] == 'error');
    expect(error['path'], '/cart');
    final crumbs = (error['properties'] as Map)['breadcrumbs'] as List;
    expect(crumbs.last['category'], 'navigation');
    expect(crumbs.last['data'], {'from': '/', 'to': '/cart'});
    expect(jsonEncode(error), isNot(contains('a@b.nl')));
  });
}

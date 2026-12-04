// A command-line Dart app reporting to Guard. Flutter apps use
// package:infaris_monitoring_flutter instead (see its example).
//
//   dart run example/main.dart pgmb_your_browser_key
import 'package:infaris_monitoring/infaris_monitoring.dart';

Future<void> main(List<String> args) async {
  await InfarisMonitoring.init(InfarisMonitoringOptions(
    apiKey: args.isNotEmpty ? args.first : '',
    environment: 'development',
    serviceName: 'example-cli',
    release: '1.0.0',
    buildNumber: '1',
    debug: true,
  ));

  InfarisMonitoring.addBreadcrumb('Started the example', category: 'app');
  InfarisMonitoring.log('Example started', level: 'info');

  try {
    throw const FormatException('Price "abc" is not a number');
  } catch (error, stack) {
    InfarisMonitoring.captureException(error, stackTrace: stack);
  }

  await InfarisMonitoring.close();
}

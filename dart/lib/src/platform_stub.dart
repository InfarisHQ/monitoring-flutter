import 'device_context.dart';

/// No `dart:io` (Flutter web, dart2js): the browser is the platform.
DeviceContext detectDeviceContext() => const DeviceContext(platform: 'web');

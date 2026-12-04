import 'dart:io' show Platform;

import 'device_context.dart';

DeviceContext detectDeviceContext() => DeviceContext(
      platform: Platform.operatingSystem,
      osVersion: Platform.operatingSystemVersion,
      locale: Platform.localeName,
    );

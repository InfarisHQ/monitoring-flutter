import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:infaris_monitoring/infaris_monitoring.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// Version, build number and app id from the platform (`pubspec.yaml`
/// `version: 2.4.0+112` gives `2.4.0` and `112`).
class AppFacts {
  const AppFacts({this.version, this.buildNumber, this.appId});

  final String? version;
  final String? buildNumber;
  final String? appId;
}

Future<AppFacts> readAppFacts() async {
  try {
    final info = await PackageInfo.fromPlatform();
    String? clean(String value) => value.trim().isEmpty ? null : value.trim();
    return AppFacts(
      version: clean(info.version),
      buildNumber: clean(info.buildNumber),
      appId: clean(info.packageName),
    );
  } catch (_) {
    // No plugin (tests, an unsupported platform): the app passes them itself.
    return const AppFacts();
  }
}

/// Platform, OS version and model through `device_info_plus`, falling back
/// to what `dart:io` knows.
Future<DeviceContext> readDeviceContext() async {
  final base = DeviceContext.detect();
  try {
    final plugin = DeviceInfoPlugin();
    if (kIsWeb) {
      final web = await plugin.webBrowserInfo;
      return DeviceContext(
        platform: 'web',
        osVersion: web.platform,
        model: web.browserName.name,
        locale: web.language,
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        final ios = await plugin.iosInfo;
        return base.copyWith(
          platform: 'ios',
          osVersion: ios.systemVersion,
          model: ios.utsname.machine,
          manufacturer: 'Apple',
          isPhysicalDevice: ios.isPhysicalDevice,
        );
      case TargetPlatform.android:
        final android = await plugin.androidInfo;
        return base.copyWith(
          platform: 'android',
          osVersion:
              '${android.version.release} (SDK ${android.version.sdkInt})',
          model: android.model,
          manufacturer: android.manufacturer,
          isPhysicalDevice: android.isPhysicalDevice,
        );
      case TargetPlatform.macOS:
        final mac = await plugin.macOsInfo;
        return base.copyWith(
          platform: 'macos',
          osVersion: mac.osRelease,
          model: mac.model,
          manufacturer: 'Apple',
        );
      default:
        return base;
    }
  } catch (_) {
    return base;
  }
}

/// Where unsent entries survive a restart; memory only on the web.
Future<OfflineStore> defaultOfflineStore() async {
  if (kIsWeb) return MemoryOfflineStore();
  try {
    final dir = await getApplicationSupportDirectory();
    return FileOfflineStore('${dir.path}/guard-monitoring/queue.json');
  } catch (_) {
    return MemoryOfflineStore();
  }
}

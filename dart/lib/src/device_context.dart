import 'platform_stub.dart' if (dart.library.io) 'platform_io.dart'
    as platform_detect;

/// What Guard shows per error about the device: platform, OS version and
/// model. The Flutter package fills in the model and manufacturer.
class DeviceContext {
  const DeviceContext({
    required this.platform,
    this.osVersion,
    this.model,
    this.manufacturer,
    this.isPhysicalDevice,
    this.locale,
  });

  /// `ios`, `android`, `web`, `macos`, `windows`, `linux` or `fuchsia`.
  final String platform;

  /// e.g. `17.5.1` or `14 (SDK 34)`.
  final String? osVersion;

  /// e.g. `iPhone15,2` or `Pixel 8`.
  final String? model;

  final String? manufacturer;

  /// `false` on a simulator or emulator.
  final bool? isPhysicalDevice;

  /// e.g. `nl_NL`.
  final String? locale;

  /// What `dart:io` knows (platform and OS version), or `web` in a browser.
  static DeviceContext detect() => platform_detect.detectDeviceContext();

  DeviceContext copyWith({
    String? platform,
    String? osVersion,
    String? model,
    String? manufacturer,
    bool? isPhysicalDevice,
    String? locale,
  }) =>
      DeviceContext(
        platform: platform ?? this.platform,
        osVersion: osVersion ?? this.osVersion,
        model: model ?? this.model,
        manufacturer: manufacturer ?? this.manufacturer,
        isPhysicalDevice: isPhysicalDevice ?? this.isPhysicalDevice,
        locale: locale ?? this.locale,
      );

  Map<String, Object?> toJson() => {
        'platform': platform,
        if (osVersion != null) 'osVersion': _cap(osVersion!, 64),
        if (model != null) 'device': _cap(model!, 64),
        if (manufacturer != null) 'manufacturer': _cap(manufacturer!, 64),
        if (isPhysicalDevice != null) 'physical': isPhysicalDevice,
        if (locale != null) 'locale': _cap(locale!, 16),
      };
}

String _cap(String value, int max) =>
    value.length <= max ? value : value.substring(0, max);

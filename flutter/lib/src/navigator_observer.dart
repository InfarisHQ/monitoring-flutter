import 'package:flutter/widgets.dart';
import 'package:infaris_monitoring/infaris_monitoring.dart';

/// Keeps the current screen on every error and leaves a `navigation`
/// breadcrumb per push, pop and replace.
///
/// ```dart
/// MaterialApp(navigatorObservers: [InfarisNavigatorObserver()]);
/// ```
///
/// Only named routes are recorded (`RouteSettings.name`), never arguments:
/// they may hold personal data.
class InfarisNavigatorObserver extends NavigatorObserver {
  InfarisNavigatorObserver({this.routeName = _defaultName});

  /// Turns a route into the label Guard shows; return null to skip it.
  final String? Function(Route<dynamic> route) routeName;

  static String? _defaultName(Route<dynamic> route) => route.settings.name;

  void _record(String action, Route<dynamic>? to, Route<dynamic>? from) {
    final toName = to == null ? null : routeName(to);
    final fromName = from == null ? null : routeName(from);
    if (toName != null) InfarisMonitoring.setRoute(toName);
    if (toName == null && fromName == null) return;
    InfarisMonitoring.addBreadcrumb(
      '$action ${toName ?? '?'}',
      category: 'navigation',
      data: {
        if (fromName != null) 'from': fromName,
        if (toName != null) 'to': toName,
      },
    );
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _record('push', route, previousRoute);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _record('pop', previousRoute, route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _record('replace', newRoute, oldRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _record('remove', previousRoute, route);
}

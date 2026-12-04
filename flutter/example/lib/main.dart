// Minimal Flutter app reporting to Guard.
//
//   flutter run --dart-define=GUARD_KEY=pgmb_your_browser_key
//
// Release builds: `flutter build apk --obfuscate --split-debug-info=build/symbols`
// works, but Guard cannot de-obfuscate native Dart stacks yet; see the README.
import 'package:flutter/material.dart';
import 'package:infaris_monitoring_flutter/infaris_monitoring_flutter.dart';

Future<void> main() => InfarisMonitoringFlutter.init(
      const InfarisMonitoringOptions(
        apiKey: String.fromEnvironment('GUARD_KEY'),
        environment: String.fromEnvironment(
          'GUARD_ENVIRONMENT',
          defaultValue: 'production',
        ),
        userIdSalt: 'example-app',
        sampleRate: 1.0,
      ),
      appRunner: () => runApp(const ExampleApp()),
    );

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Guard example',
        navigatorObservers: [InfarisNavigatorObserver()],
        routes: {
          '/': (_) => const HomeScreen(),
          '/checkout': (_) => const CheckoutScreen(),
        },
      );
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Guard example')),
        body: Center(
          child: FilledButton(
            onPressed: () {
              InfarisMonitoring.setUser('customer-1234');
              Navigator.of(context).pushNamed('/checkout');
            },
            child: const Text('Go to checkout'),
          ),
        ),
      );
}

class CheckoutScreen extends StatelessWidget {
  const CheckoutScreen({super.key});

  Future<void> _pay() async {
    InfarisMonitoring.addBreadcrumb('Tapped pay', category: 'ui');
    try {
      throw StateError('Payment provider timed out');
    } catch (error, stack) {
      // Handled: listed in Guard, does not count as a crash.
      InfarisMonitoring.captureException(error, stackTrace: stack);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Checkout')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(onPressed: _pay, child: const Text('Pay')),
              const SizedBox(height: 16),
              OutlinedButton(
                // Unhandled: reported as fatal, counts as a crash.
                onPressed: () => throw StateError('Unhandled checkout error'),
                child: const Text('Crash'),
              ),
            ],
          ),
        ),
      );
}

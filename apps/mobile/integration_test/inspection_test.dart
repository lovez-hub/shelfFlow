import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:shelfflow/data/session_repository.dart';

import '../test_live/workflow.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('a store employee receives SF-204 across two published versions', (
    tester,
  ) async {
    final coordinator = Uri.parse(const String.fromEnvironment('TEST_COORDINATOR'));
    expect(coordinator.host, '127.0.0.1');

    Future<String> step(String action) async {
      final response = await http
          .post(coordinator.resolve(action))
          .timeout(const Duration(seconds: 40));
      expect(response.statusCode, 200, reason: 'Failed manager step: $action');
      return response.body;
    }

    final setup = jsonDecode(await step('setup')) as Map<String, dynamic>;
    final base = Uri.parse(setup['base'] as String);
    expect(base.host, '127.0.0.1');
    final store = SecureSessionStore(base);
    await receiveDelivery(
      tester,
      base: base,
      store: store,
      password: setup['password'] as String,
      manager: step,
      capture: (name) async {
        if (setup['screenshots'] == true) {
          final frame = await binding.takeScreenshot(name);
          binding.reportData?.remove('screenshots');
          final sent = await http
              .post(
                coordinator.resolve('frames/$name'),
                headers: {'Content-Type': 'image/png'},
                body: frame,
              )
              .timeout(const Duration(seconds: 10));
          expect(sent.statusCode, 204, reason: 'Screenshot upload failed for $name');
        }
      },
    );
    expect(await store.load(), isNull);
  }, timeout: const Timeout(Duration(minutes: 5)));
}

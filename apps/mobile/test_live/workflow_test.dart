import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support.dart' show MemoryStore;
import 'workflow.dart';

// Keep real timers and real sockets. This opt-in test only targets the
// disposable Compose stack started by tests/e2e/run.sh.
class _NetworkBinding extends LiveTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;

  @override
  bool get registerTestTextInput => true;
}

Future<String> manager(String action) async {
  final result = await Process.run('node', ['../../tests/e2e/manager.mjs', action]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return result.stdout.toString();
}

void main() {
  _NetworkBinding();
  testWidgets('a single employee client uses two snapshots across publication and restore', (
    tester,
  ) async {
    final env = Platform.environment;
    final base = Uri.parse(env['API_BASE_URL']!);
    expect(['localhost', '127.0.0.1'], contains(base.host));
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = MemoryStore();
    await receiveDelivery(
      tester,
      base: base,
      store: store,
      password: env['DEMO_PASSWORD']!,
      manager: manager,
      capture: (_) async {},
    );
    expect(store.saved, isNull);
  }, timeout: const Timeout(Duration(minutes: 4)));
}

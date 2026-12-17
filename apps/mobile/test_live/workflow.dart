import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/draft_store.dart';
import 'package:shelfflow/data/session_repository.dart';
import 'package:shelfflow/main.dart';

import 'portfolio.dart';

// Suppress the receipt after a real commit and lose connectivity until restart.
final class _LostReceipt extends http.BaseClient {
  final _client = http.Client();
  int writes = 0;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw http.ClientException('Offline');
    final response = await _client.send(request);
    if (request.method == 'PUT' && request.url.path.endsWith('/result')) {
      writes++;
      if (response.statusCode == 201) {
        await response.stream.drain<void>();
        offline = true;
        throw http.ClientException('Lost receipt');
      }
    }
    return response;
  }

  @override
  void close() => _client.close();
}

// The same user interactions run on the host in CI and in a native simulator.
Future<void> receiveDelivery(
  WidgetTester tester, {
  required Uri base,
  required SessionStore store,
  required String password,
  required Future<String> Function(String) manager,
  required Future<void> Function(String) capture,
}) async {
  Finder key(String id) => find.byKey(ValueKey(id));
  Finder text(String label) => find.text(label);
  Future<void> settle() async {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 40),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 10),
    );
  }

  Future<void> tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await settle();
    await tester.tap(finder);
    await settle();
  }

  Future<void> waitFor(Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finder, findsOneWidget);
    await settle();
  }

  Future<void> restart(http.Client client) async {
    await tester.pumpWidget(
      ShelfFlow(key: UniqueKey(), base: base, client: client, store: store),
    );
    await settle();
    await waitFor(text('Мои проверки'));
  }

  Future<void> start(int line, int version) async {
    await tap(text('Новая проверка'));
    await tester.enterText(key('delivery'), 'SF-204');
    await tester.enterText(key('line'), '$line');
    await tap(text('Молочная продукция'));
    await settle();
    expect(tester.widget<TextField>(key('line')).controller?.text, '$line');
    await tap(text('Проверить данные'));
    await tap(text('Начать проверку'));
    expect(text('Версия $version'), findsOneWidget);
  }

  Future<void> fill(int count) async {
    await tester.enterText(key('answer:quantity'), '$count');
    await tap(key('answer:expires_on'));
    await tap(text(count == 8 ? '23' : '22').last);
    await tap(text('Выбрать'));
  }

  Future<void> signIn(String employee) async {
    await waitFor(key('login'));
    await tester.enterText(key('login'), employee);
    await tester.enterText(key('password'), password);
    await tap(text('Войти'));
    await waitFor(text('Мои проверки'));
  }

  await tester.pumpWidget(ShelfFlow(base: base, client: http.Client(), store: store));
  await signIn('other-employee');

  await start(7, 1);
  expect(key('answer:damaged'), findsNothing);
  await capture('line7');
  await tap(find.byType(BackButton));
  await manager('second');
  await start(8, 2);
  await capture('line8');
  await fill(8);
  await tap(text('Да'));
  await tap(key('submit'));
  expect(text('Заполните поле'), findsOneWidget);
  await capture('required-comment');
  await tester.enterText(key('answer:comment'), 'Возврат');
  await tap(text('Нет'));
  expect(key('answer:comment'), findsNothing);
  await tap(text('Да'));
  expect(
    tester
        .widget<EditableText>(
          find.descendant(of: key('answer:comment'), matching: find.byType(EditableText)),
        )
        .controller
        .text,
    isEmpty,
  );
  await tester.enterText(key('answer:comment'), 'Помят угол коробки');
  await settle();
  await waitFor(text('Черновик на телефоне'));
  await capture('line8-filled');
  await tester.pumpWidget(const SizedBox.shrink());
  await settle();
  await manager('restore');

  // Revoke the session externally. Another employee sharing this device must
  // neither see the original draft nor erase it on their own explicit logout.
  final original = (await store.load())!;
  final drafts = DraftStore(store, base, original);
  final reserved = (await drafts.ids()).single;
  final client = http.Client();
  try {
    await SessionRepository(ApiClient(base, client), store).revoke(original);
  } finally {
    client.close();
  }
  await tester.pumpWidget(ShelfFlow(base: base, client: http.Client(), store: store));
  // The disabled-user acceptance case leaves employee2 inactive.
  await signIn('employee');
  final colleague = (await store.load())!;
  expect(colleague.userId, isNot(original.userId));
  expect(await DraftStore(store, base, colleague).ids(), isEmpty);
  expect(text('Черновик на телефоне'), findsNothing);
  await tap(key('logout'));
  await waitFor(key('login'));
  expect(await store.load(), isNull);
  expect(await drafts.ids(), {reserved});

  // Simulate process death after the logout marker, before keychain cleanup.
  await signIn('employee');
  await store.setPendingLogout(DraftStore(store, base, colleague).scope);
  await tester.pumpWidget(
    ShelfFlow(key: UniqueKey(), base: base, client: http.Client(), store: store),
  );
  await waitFor(key('login'));
  expect(await store.pendingLogout(), isNull);
  expect(await store.load(), isNull);
  expect(await drafts.ids(), {reserved});
  await signIn('other-employee');
  expect((await store.load())!.userId, original.userId);
  await waitFor(text('Черновик на телефоне'));

  final transport = _LostReceipt();
  await restart(transport);
  await waitFor(text('Черновик на телефоне'));
  await tap(find.textContaining('Строка 8'));
  expect(text('Продолжить проверку?'), findsOneWidget);
  await waitFor(text('Версия 3'));
  await capture('line8-resume');
  await tap(text('Вернуться к ответам'));
  expect(text('Версия 2'), findsOneWidget);
  expect(text('Помят угол коробки'), findsOneWidget);
  await tap(key('submit'));
  await waitFor(text('Проверить статус'));
  expect(transport.writes, 1);
  expect(transport.offline, isTrue);
  await tester.ensureVisible(key('submit'));
  await settle();
  await capture('line8-lost');

  await restart(http.Client());
  await tap(find.textContaining('Строка 8'));
  expect(text('Помят угол коробки'), findsOneWidget);
  expect(key('submit'), findsNothing);
  expect(find.byType(EditableText), findsNothing);
  expect(find.textContaining('другими ответами'), findsNothing);
  await capture('line8-done');
  await tap(text('К списку проверок'));
  await tap(find.textContaining('Строка 7'));
  expect(text('Версия 1'), findsOneWidget);
  expect(key('answer:damaged'), findsNothing);
  await fill(12);
  await tap(key('submit'));
  expect(text('Завершена'), findsOneWidget);
  await capture('line7-done');

  // Recreate the application and its network client from persisted state.
  await restart(http.Client());
  expect(text('Сверить с телефоном'), findsNothing);
  await capture('employee-journal');
  await tap(find.textContaining('Строка 8'));
  expect(text('Версия 2'), findsOneWidget);
  expect(text('Помят угол коробки'), findsOneWidget);
  expect(find.byType(EditableText), findsNothing);
  await tap(text('К списку проверок'));
  await start(9, 3);
  expect(key('answer:damaged'), findsNothing);
  await capture('line9');
  await tester.enterText(key('answer:quantity'), '3');
  await waitFor(text('Черновик на телефоне'));
  await tap(find.byType(BackButton));
  await tap(text('Вернуться'));
  await waitFor(text('Черновик на телефоне'));
  expect(await drafts.ids(), hasLength(1));
  await tap(key('logout'));
  await tap(text('Остаться'));
  expect(await drafts.ids(), hasLength(1));
  await tap(key('logout'));
  await tap(text('Выйти'));
  await waitFor(key('login'));
  expect(await drafts.ids(), isEmpty);
  expect(await store.pendingLogout(), isNull);
  await portfolio(
    tester,
    base: base,
    store: store,
    password: password,
    manager: manager,
    capture: capture,
  );
}

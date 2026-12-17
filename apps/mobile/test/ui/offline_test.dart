import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shelfflow/domain/inspection.dart';
import 'package:shelfflow/main.dart';

import '../support.dart';

void main() {
  late MemoryStore store;
  late bool offline;
  late bool conflict;
  late bool onlineLine;
  late int writes;
  var bothCategories = false;
  String? accepted;
  const answers = {'quantity': 24};

  setUp(() {
    store = MemoryStore()..saved = Session.fromJson(sessionJson());
    offline = false;
    conflict = false;
    onlineLine = false;
    accepted = null;
    writes = 0;
    bothCategories = false;
  });

  Future<void> start(WidgetTester tester) async {
    final client = MockClient((req) async {
      if (offline) throw http.ClientException('offline');
      final path = req.url.path;
      if (path.endsWith('/offline/forms')) {
        return response({
          'items': [
            for (final category in ['dairy', if (bothCategories) 'produce'])
              {
                'form_key': category,
                'schema': inspectionJson(fields: [quantity])['schema'],
                'version': 2,
                'grant': '1' * 64,
              },
          ],
        });
      }
      if (path.endsWith('/forms')) {
        return response({
          'items': [categoryJson],
        });
      }
      if (path.endsWith('/inspections')) {
        return response({
          'items': [
            if (accepted != null)
              summaryJson(id: accepted!, complete: true)
            else if (onlineLine)
              summaryJson(),
          ],
        });
      }
      if (req.method == 'GET') {
        return response(
          inspectionJson(
            id: accepted ?? inspectionId,
            fields: [quantity],
            answers: accepted == null ? null : answers,
          ),
        );
      }
      writes++;
      if (conflict) return failure(409, 'line_exists');
      accepted = req.url.pathSegments.reversed.elementAt(1);
      return path.endsWith('/result')
          ? response(resultJson(answers, id: accepted!), 201)
          : response(
              inspectionJson(id: accepted!, fields: [quantity], answers: answers),
              201,
            );
    });
    await tester.pumpWidget(
      ShelfFlow(key: UniqueKey(), base: Uri.parse(endpoint), client: client, store: store),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> localDraft(WidgetTester tester) async {
    await start(tester);
    expect(find.text('Доступно без сети'), findsOneWidget);
    offline = true;
    await start(tester);
    await press(tester, find.text('Новая проверка'));
    await tester.enterText(key('delivery'), 'SF-204');
    await tester.enterText(key('line'), '8');
    await press(tester, find.text('Проверить данные'));
    await press(tester, find.text('Начать проверку'));
    await tester.enterText(key('answer:quantity'), '24');
    await tester.pumpAndSettle();
  }

  testWidgets('cold offline start, owner recovery, manual sync and confirmed result', (
    tester,
  ) async {
    await localDraft(tester);
    await start(tester);
    await press(tester, find.text('SF-204'));
    await press(tester, find.text('Вернуться к ответам'));
    expect(find.text('24'), findsOneWidget);
    await press(tester, find.text('В очередь'));
    expect(find.text('Ожидает отправки'), findsOneWidget);
    expect(find.text('Завершена'), findsNothing);
    await start(tester);
    expect(find.text('Ожидает отправки'), findsOneWidget);
    offline = false;
    await press(tester, find.byTooltip('Синхронизировать'));
    expect(writes, 1);
    expect(find.text('Ожидает отправки'), findsNothing);
    await press(tester, find.text('SF-204'));
    expect(find.text('Завершена'), findsOneWidget);
    expect(find.text('24'), findsOneWidget);
  });

  testWidgets(
    'a conflicting response is readable across restarts and requires explicit removal',
    (tester) async {
      await localDraft(tester);
      await press(tester, find.text('В очередь'));
      conflict = true;
      offline = false;
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(find.text('Строка занята'), findsOneWidget);
      await start(tester);
      expect(writes, 1);
      await press(tester, find.text('SF-204'));
      expect(find.text('24'), findsOneWidget);
      expect(find.textContaining('сохранился первый результат'), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      await press(tester, find.text('Удалить с телефона'));
      await press(tester, find.text('Остаться'));
      expect(find.text('24'), findsOneWidget);
      await press(tester, find.text('Удалить с телефона'));
      await press(tester, find.text('Удалить'));
      expect(find.text('SF-204'), findsNothing);
      expect(writes, 1);
    },
  );

  testWidgets(
    'a server completion keeps a different unsent draft across an offline restart',
    (tester) async {
      onlineLine = true;
      await start(tester);
      await press(tester, find.text('SF-204'));
      await tester.enterText(key('answer:quantity'), '7');
      await tester.pumpAndSettle();
      accepted = inspectionId;
      await start(tester);
      await press(tester, find.text('SF-204'));
      expect(find.text('24'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      offline = true;
      await start(tester);
      expect(find.text('Строка занята'), findsOneWidget);
      await press(tester, find.text('Завершены'));
      await press(tester, find.text('SF-204'));
      expect(find.text('24'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('Без сети'), findsNothing);
      expect(find.text('Завершена'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      await press(tester, find.text('Удалить с телефона'));
      await press(tester, find.text('Остаться'));
      expect(find.text('7'), findsOneWidget);
      await press(tester, find.text('Удалить с телефона'));
      await press(tester, find.text('Удалить'));
      expect(find.text('SF-204'), findsNothing);
      offline = false;
      await start(tester);
      await press(tester, find.text('SF-204'));
      expect(find.text('24'), findsOneWidget);
      expect(find.text('7'), findsNothing);
      expect(writes, 0);
    },
  );

  testWidgets(
    'the offline chooser distinguishes categories sharing the same custom form title',
    (tester) async {
      bothCategories = true;
      await start(tester);
      offline = true;
      await start(tester);
      await press(tester, find.text('Новая проверка'));
      await tester.enterText(key('delivery'), 'SF-204');
      await tester.enterText(key('line'), '8');
      expect(find.text('Молочная продукция'), findsOneWidget);
      expect(find.text('Овощи'), findsOneWidget);
      expect(find.text('Проверка молока'), findsNWidgets(2));
      await press(tester, find.text('Овощи'));
      await press(tester, find.text('Проверить данные'));
      expect(
        find.descendant(of: find.byType(AlertDialog), matching: find.text('Овощи')),
        findsOneWidget,
      );
    },
  );

  testWidgets('the journal can remove one unreadable copy while preserving its catalog', (
    tester,
  ) async {
    await localDraft(tester);
    final answer = store.drafts.keys.singleWhere((key) => !key.contains('@'));
    store.drafts[answer] = '{';
    await start(tester);
    expect(find.textContaining('SF-204, строка 8'), findsOneWidget);
    await press(tester, find.text('Удалить копию'));
    await press(tester, find.text('Остаться'));
    expect(store.drafts[answer], '{');
    await press(tester, find.text('Удалить копию'));
    await press(tester, find.text('Удалить'));
    expect(store.drafts.keys.single, endsWith('@catalog'));
    expect(find.text('Удалить копию'), findsNothing);
    expect(writes, 0);
  });

  testWidgets('unknown reservation details block a fresh start until repaired', (
    tester,
  ) async {
    await localDraft(tester);
    final index = store.drafts.keys.singleWhere((key) => key.contains('@line:'));
    final data = store.drafts[index]!;
    store.drafts[index] = '{';
    await start(tester);
    final startButton = find.widgetWithText(FilledButton, 'Новая проверка');
    expect(tester.widget<FilledButton>(startButton).onPressed, isNull);
    expect(find.textContaining('Можно начать новую проверку.'), findsNothing);
    expect(find.textContaining('Реквизиты повреждены.'), findsOneWidget);
    await press(tester, find.text('Удалить копию'));
    store.drafts[index] = data;
    await press(tester, find.text('Удалить'));
    expect(store.drafts[index], data);
    expect(find.text('Удалить копию'), findsNothing);
    expect(tester.widget<FilledButton>(startButton).onPressed, isNotNull);
    expect(find.text('SF-204'), findsOneWidget);
    expect(writes, 0);
  });

  testWidgets('a failed reservation check keeps the action and explains what to do offline', (
    tester,
  ) async {
    await start(tester);
    await press(tester, find.text('Новая проверка'));
    await tester.enterText(key('delivery'), 'SF-204');
    await tester.enterText(key('line'), '8');
    await press(tester, find.text('Проверить данные'));
    offline = true;
    await press(tester, find.text('Начать проверку'));
    await start(tester);
    await press(tester, find.text('Проверить бронь'));
    expect(find.textContaining('Не удалось проверить бронь.'), findsOneWidget);
    expect(find.text('Проверить бронь'), findsOneWidget);
    expect(writes, 0);
  });

  testWidgets('offline restart after a successful reservation uses the pinned form', (
    tester,
  ) async {
    onlineLine = true;
    await start(tester);
    await press(tester, find.text('SF-204'));
    offline = true;
    await start(tester);
    await press(tester, find.text('SF-204'));
    await tester.enterText(key('answer:quantity'), '24');
    await tester.pumpAndSettle();
    await press(tester, find.text('В очередь'));
    expect(find.textContaining('Не удалось проверить бронь.'), findsNothing);
    await press(tester, key('logout'));
    expect(find.text('Выйти из аккаунта?'), findsOneWidget);
    await press(tester, find.text('Остаться'));
    offline = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(accepted, inspectionId);
    expect(find.text('Ожидает отправки'), findsNothing);
  });
  testWidgets('queued work syncs in the foreground while editing a different row', (
    tester,
  ) async {
    await localDraft(tester);
    await press(tester, find.text('В очередь'));
    await press(tester, find.text('Новая проверка'));
    await tester.enterText(key('delivery'), 'SF-204');
    await tester.enterText(key('line'), '9');
    await press(tester, find.text('Проверить данные'));
    await press(tester, find.text('Начать проверку'));
    await tester.enterText(key('answer:quantity'), '42');
    await tester.pumpAndSettle();
    offline = false;
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('В очередь'), findsOneWidget);
  });
}

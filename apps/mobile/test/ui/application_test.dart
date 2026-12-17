import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shelfflow/data/draft_store.dart';
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/inspection.dart';
import 'package:shelfflow/main.dart';

import '../support.dart';

final class _LockedReader extends MemoryStore {
  bool locked = true;
  @override
  Future<String?> readDraft(String scope, String id) {
    if (locked) throw PlatformException(code: 'locked');
    return super.readDraft(scope, id);
  }
}

Finder byKey(String id) => find.byKey(ValueKey(id));
Finder answer(String id) => byKey('answer:$id');
Finder text(String label) => find.text(label);

void expectInputLabel(WidgetTester tester, Finder field, String label) {
  final input = find.descendant(of: field, matching: find.byType(EditableText));
  final node = tester.getSemantics(input);
  expect(node, isSemantics(isTextField: true));
  expect(node.label, contains(label));
}

Future<void> tap(WidgetTester tester, Finder finder, {bool settle = true}) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> launch(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) handler, {
  bool signedIn = true,
  double width = 390,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, 844);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final store = MemoryStore();
  if (signedIn) store.saved = Session.fromJson(sessionJson());
  await tester.pumpWidget(
    ShelfFlow(base: Uri.parse(endpoint), client: MockClient(handler), store: store),
  );
  await tester.pumpAndSettle();
}

http.Response journal([List<Json>? items]) => response({
  'items': items ?? [summaryJson()],
  'next_cursor': null,
});

void main() {
  testWidgets('interactive targets are named, reachable and sized for touch', (tester) async {
    await launch(tester, (request) async {
      if (request.method == 'POST') return response(sessionJson(), 201);
      if (request.url.path.endsWith('/inspections')) return journal();
      return response(inspectionJson());
    }, signedIn: false);
    Future<void> checkTargets() async {
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    }

    await checkTargets();
    await tester.enterText(byKey('login'), 'operator');
    await tester.enterText(byKey('password'), 'test');
    await tap(tester, text('Войти'));
    await checkTargets();
    await tap(tester, text('SF-204'));
    await checkTargets();
  });

  testWidgets('expired access clears the inspection and all navigation history', (
    tester,
  ) async {
    await launch(tester, (request) async {
      if (request.url.path.endsWith('/inspections')) return journal();
      if (request.method == 'PUT') return failure(401, 'unauthorized');
      return response(inspectionJson(fields: [quantity]));
    });
    await tap(tester, text('SF-204'));
    await tester.enterText(answer('quantity'), '8');
    await tap(tester, byKey('submit'));
    expect(text('Войти'), findsOneWidget);
    expect(text('SF-204'), findsNothing);
    expect(find.byType(BackButton), findsNothing);
    expect(answer('quantity'), findsNothing);
  });

  testWidgets('cancel and confirm leaving an unfinished inspection', (tester) async {
    await launch(
      tester,
      (request) async => request.url.path.endsWith('/inspections')
          ? journal()
          : response(inspectionJson(fields: [quantity])),
    );
    await tap(tester, text('SF-204'));
    await tester.enterText(answer('quantity'), '8');
    await tap(tester, find.byType(BackButton));
    await tap(tester, text('Остаться'));
    expect(text('8'), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    await tap(tester, text('Вернуться'));
    expect(text('Мои проверки'), findsOneWidget);
    await tap(tester, text('SF-204'));
    expect(text('8'), findsNothing);
    expect(text('Продолжить проверку?'), findsOneWidget);
    await tap(tester, text('Вернуться к ответам'));
    expect(text('8'), findsOneWidget);
  });

  testWidgets('restart resumes only on the reserved version and cleans up on success', (
    tester,
  ) async {
    final store = MemoryStore()..saved = Session.fromJson(sessionJson());
    var writes = 0;
    var completed = false;
    const answers = {'damaged': true, 'comment': 'Помят угол коробки'};
    Future<void> restart() async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/forms')) {
          return response({
            'items': [
              {...categoryJson, 'current_version': 3},
            ],
          });
        }
        if (request.url.path.endsWith('/inspections')) {
          return journal([summaryJson(complete: completed)]);
        }
        if (request.method == 'PUT') {
          writes++;
          expect(request.url.path, endsWith('/$inspectionId/result'));
          expect(jsonDecode(utf8.decode(request.bodyBytes)), {'answers': answers});
          completed = true;
          return response(resultJson(answers), 201);
        }
        return response(
          inspectionJson(fields: [damaged, comment], answers: completed ? answers : null),
        );
      });
      await tester.pumpWidget(
        ShelfFlow(key: UniqueKey(), base: Uri.parse(endpoint), client: client, store: store),
      );
      await tester.pumpAndSettle();
    }

    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await restart();
    await tap(tester, text('SF-204'));
    await tap(tester, text('Да'));
    await tester.enterText(answer('comment'), 'Помят угол коробки');
    await tester.pumpAndSettle();
    expect(text('Черновик на телефоне'), findsOneWidget);
    await restart();
    expect(text('Черновик на телефоне'), findsOneWidget);
    await tap(tester, text('SF-204'));
    expect(text('Продолжить проверку?'), findsOneWidget);
    expect(text('Версия 2'), findsWidgets);
    expect(text('Версия 3'), findsOneWidget);
    expect(answer('comment'), findsNothing);
    await tap(tester, text('Вернуться к ответам'));
    expect(text('Помят угол коробки'), findsOneWidget);
    await tap(tester, byKey('submit'));
    expect(text('Завершена'), findsOneWidget);
    await restart();
    expect(text('Черновик на телефоне'), findsNothing);
    await tap(tester, text('SF-204'));
    expect(text('Помят угол коробки'), findsOneWidget);
    expect(byKey('submit'), findsNothing);
    expect(writes, 1);
    expect(tester.takeException(), isNull);
  });

  for (final corrupt in [false, true]) {
    testWidgets('a completed result preserves unread drafts, corrupt=$corrupt', (
      tester,
    ) async {
      final base = Uri.parse(endpoint);
      final session = Session.fromJson(sessionJson());
      final store = _LockedReader()..saved = session;
      final open = Inspection.fromJson(inspectionJson(fields: [quantity]));
      await DraftStore(store, base, session).save(open, {'quantity': 8}, pending: true);
      if (corrupt) store.drafts[store.drafts.keys.single] = '{';
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        return req.url.path.endsWith('/inspections')
            ? journal([summaryJson(complete: true)])
            : response(inspectionJson(fields: [quantity], answers: {'quantity': 9}));
      });
      await tester.pumpWidget(ShelfFlow(base: base, client: client, store: store));
      await tester.pumpAndSettle();
      await tap(tester, text('SF-204'));
      expect(text('9'), findsOneWidget);
      expect(store.drafts, hasLength(1));
      store.locked = false;
      await tap(tester, text('Повторить'));
      if (corrupt) {
        expect(store.drafts, hasLength(1));
        await tap(tester, text('Удалить черновик'));
        await tap(tester, text('Остаться'));
        expect(store.drafts, hasLength(1));
        await tap(tester, text('Удалить черновик'));
        await tap(tester, text('Удалить'));
      } else {
        expect(find.textContaining('завершена с другими ответами'), findsOneWidget);
        expect(text('8'), findsOneWidget);
        expect(text('9'), findsOneWidget);
        expect(store.drafts, isNotEmpty);
        await tap(tester, text('Удалить с телефона'));
        await tap(tester, text('Удалить'));
        await tap(tester, text('SF-204'));
      }
      expect(store.drafts, isEmpty);
      expect(text('9'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
    });
  }

  testWidgets('no published categories disables start and allows reloading', (tester) async {
    var published = false;
    await launch(tester, (request) async {
      if (request.url.path.endsWith('/inspections')) return journal([]);
      return response({
        'items': [if (published) categoryJson],
      });
    });
    await tap(tester, text('Новая проверка'));
    expect(text('Проверить данные'), findsNothing);
    published = true;
    await tap(tester, text('Повторить'));
    expect(text('Молочная продукция'), findsOneWidget);
    expect(text('Проверить данные'), findsOneWidget);
  });

  testWidgets('filters, search and pagination keep user selection', (tester) async {
    final queries = <Map<String, String>>[];
    await launch(tester, (request) async {
      final query = request.url.queryParameters;
      queries.add(query);
      final more = query.containsKey('cursor');
      return response({
        'items': [
          more
              ? {...summaryJson(id: '36f804a0-e822-4830-92e3-1d589ca75bae'), 'line_no': 7}
              : summaryJson(),
        ],
        'next_cursor': more ? null : 'cursor',
      });
    });
    await tap(tester, find.widgetWithText(ChoiceChip, 'В работе'));
    await tap(tester, find.byTooltip('Найти по поставке'));
    await tester.enterText(find.byType(TextField), 'sf-204');
    await tap(tester, find.byTooltip('Найти'));
    await tap(tester, text('Показать ещё'));
    expect(queries.last, {
      'status': 'in_progress',
      'delivery_ref': 'SF-204',
      'cursor': 'cursor',
    });
    expect(find.textContaining('Строка 7'), findsOneWidget);
    expect(find.textContaining('Строка 8'), findsOneWidget);
    final entry = tester.getSemantics(find.textContaining('Строка 7'));
    expect(entry, isSemantics(isButton: true, isEnabled: true, hasTapAction: true));
    expect(
      entry.label,
      allOf(contains('SF-204'), contains('Строка 7'), contains('В работе')),
    );
    expect(text('Показать ещё'), findsNothing);
  });

  testWidgets('login, personal journal and logout clear the route stack', (tester) async {
    await launch(
      tester,
      (request) async => switch (request.method) {
        'POST' => response(sessionJson(), 201),
        'DELETE' => http.Response('', 204),
        _ => journal(),
      },
      signedIn: false,
    );
    expectInputLabel(tester, byKey('login'), 'Логин');
    expectInputLabel(tester, byKey('password'), 'Пароль');
    await tester.enterText(byKey('login'), 'operator');
    await tester.enterText(byKey('password'), 'test');
    await tap(tester, text('Войти'));
    expect(text('Мои проверки'), findsOneWidget);
    expect(text('SF-204'), findsOneWidget);
    await tap(tester, byKey('logout'));
    expect(text('Войти'), findsOneWidget);
    expect(text('SF-204'), findsNothing);
    expect(tester.widget<TextField>(byKey('password')).controller!.text, isEmpty);
  });

  testWidgets('validates delivery details, confirms before PUT and uses its pinned version', (
    tester,
  ) async {
    final writes = <http.Request>[];
    await launch(tester, (request) async {
      if (request.url.path.endsWith('/forms')) {
        return response({
          'items': [categoryJson],
        });
      }
      if (request.method == 'GET') return journal([]);
      writes.add(request);
      final id = request.url.pathSegments.last;
      return response(inspectionJson(id: id, version: 3, fields: [quantity]), 201);
    });
    await tap(tester, text('Новая проверка'));
    expectInputLabel(tester, byKey('delivery'), 'Номер поставки');
    expectInputLabel(tester, byKey('line'), 'Номер строки');
    await tester.enterText(byKey('delivery'), 'А Б');
    await tester.enterText(byKey('line'), '0');
    await tap(tester, text('Молочная продукция'));
    await tap(tester, text('Проверить данные'));
    expect(text('Начать проверку'), findsNothing);
    expect(writes, isEmpty);
    await tester.enterText(byKey('delivery'), 'SF-204');
    await tester.enterText(byKey('line'), '8');
    await tap(tester, text('Проверить данные'));
    expect(writes, isEmpty);
    await tap(tester, text('Начать проверку'));
    expect(jsonDecode(writes.single.body), {
      'form_key': 'dairy',
      'line_no': 8,
      'delivery_ref': 'SF-204',
      'client_schema_version': 1,
    });
    expect(text('Версия 3'), findsOneWidget);
    expect(answer('quantity'), findsOneWidget);
    expectInputLabel(tester, answer('quantity'), 'Количество упаковок');
    expect(answer('expires_on'), findsNothing);
  });

  testWidgets('hidden answers are erased and never submitted, false survives read only', (
    tester,
  ) async {
    final writes = <Json>[];
    await launch(tester, (request) async {
      if (request.url.path.endsWith('/inspections')) return journal();
      if (request.method == 'GET') {
        return response(inspectionJson(fields: [damaged, comment]));
      }
      final answers = (jsonDecode(request.body) as Json)['answers']! as Json;
      writes.add(answers);
      return response(resultJson(answers), 201);
    });
    await tap(tester, text('SF-204'));
    expect(answer('comment'), findsNothing);
    await tap(tester, text('Да'));
    await tester.enterText(answer('comment'), 'Повреждён угол');
    await tap(tester, text('Нет'));
    expect(answer('comment'), findsNothing);
    await tap(tester, text('Да'));
    expect(text('Повреждён угол'), findsNothing);
    await tap(tester, text('Завершить проверку'));
    expect(text('Заполните поле'), findsOneWidget);
    expect(writes, isEmpty);
    await tap(tester, text('Нет'));
    await tap(tester, text('Завершить проверку'));
    expect(writes, [
      {'damaged': false},
    ]);
    expect(text('Нет'), findsOneWidget);
    expect(text('Завершить проверку'), findsNothing);
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('submission waits for server, focuses 422, retains answers and retries', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    var writes = 0;
    await launch(tester, (request) async {
      if (request.url.path.endsWith('/inspections')) return journal();
      if (request.method == 'GET') {
        return response(inspectionJson(fields: [quantity, damaged]));
      }
      writes++;
      if (writes == 1) return pending.future;
      return response(resultJson({'quantity': 7, 'damaged': true}), 201);
    });
    await tap(tester, text('SF-204'));
    await tester.enterText(answer('quantity'), '8');
    await tap(tester, text('Да'));
    await tap(tester, byKey('submit'), settle: false);
    expect(tester.widget<FilledButton>(byKey('submit')).onPressed, isNull);
    expect(text('Завершена'), findsNothing);
    pending.complete(
      failure(
        422,
        'invalid_answers',
        errors: [
          {'path': '/answers/quantity', 'code': 'out_of_range'},
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(text('8'), findsOneWidget);
    final input = tester.widget<EditableText>(
      find.descendant(of: answer('quantity'), matching: find.byType(EditableText)),
    );
    expect(input.focusNode.hasFocus, isTrue);
    await tester.enterText(answer('quantity'), '7');
    await tap(tester, byKey('submit'));
    expect(writes, 2);
    expect(text('7'), findsOneWidget);
    expect(text('Завершена'), findsOneWidget);
  });

  testWidgets('one build opens a historical result, a later schema and a local calendar', (
    tester,
  ) async {
    const next = '36f804a0-e822-4830-92e3-1d589ca75bae';
    final oldAmount = {...quantity, 'label': 'Старая подпись'};
    await launch(tester, (request) async {
      if (request.url.path.endsWith('/inspections')) {
        return journal([
          summaryJson(version: 1, complete: true),
          {...summaryJson(id: next), 'delivery_ref': 'SF-205'},
        ]);
      }
      if (request.url.path.endsWith(next)) {
        return response({...inspectionJson(id: next), 'delivery_ref': 'SF-205'});
      }
      return response(
        inspectionJson(version: 1, fields: [oldAmount], answers: {'quantity': 5}),
      );
    });
    await tap(tester, text('SF-204'));
    expect(text('Старая подпись'), findsOneWidget);
    expect(text('5'), findsOneWidget);
    expect(text('Версия 1'), findsOneWidget);
    expect(byKey('submit'), findsNothing);
    await tap(tester, find.byType(BackButton));
    await tester.pumpAndSettle();
    await tap(tester, text('SF-205'));
    expect(answer('quantity'), findsOneWidget);
    expect(text('Версия 2'), findsOneWidget);
    await tap(tester, answer('expires_on'));
    expect(find.byType(CalendarDatePicker), findsOneWidget);
    await tap(tester, text('Выбрать'));
    expect(find.byType(CalendarDatePicker), findsNothing);
    expect(find.textContaining(RegExp(r'\d{2}\.\d{2}\.\d{4}')), findsWidgets);
  });

  testWidgets('unsupported component blocks the inspection and offers an update', (
    tester,
  ) async {
    await launch(tester, (request) async {
      if (request.url.path.endsWith('/inspections')) return journal();
      return response(
        inspectionJson(
          fields: [
            {...quantity, 'type': 'video'},
          ],
        ),
      );
    });
    await tap(tester, text('SF-204'));
    expect(find.textContaining('Обновите приложение'), findsOneWidget);
    expect(byKey('submit'), findsNothing);
  });

  testWidgets('a small viewport and enlarged text keep journal and inputs operable', (
    tester,
  ) async {
    await launch(
      tester,
      (request) async {
        if (request.url.path.endsWith('/inspections')) return journal();
        return response(
          inspectionJson(
            fields: [
              {
                ...quantity,
                'label': 'Очень длинная подпись для количества полученных упаковок',
              },
              expires,
              damaged,
              comment,
            ],
          ),
        );
      },
      width: 320,
      scale: 2,
    );
    await tap(tester, text('SF-204'));
    await tap(tester, text('Да'));
    await tap(tester, byKey('submit'));
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: answer('quantity'), matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}

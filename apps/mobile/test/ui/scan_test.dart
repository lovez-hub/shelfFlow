import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/inspection.dart';
import 'package:shelfflow/main.dart';

import '../support.dart';

const product = {
  'type': 'text_input',
  'id': 'gtin',
  'label': 'Код товара GTIN',
  'required': false,
  'max_length': 14,
};
const code = '010460123456789317280229';
const preview = 'shelfflow:preview:1:dairy:$inspectionId';
const sample = [quantity, product, expires, damaged, comment];

class _DeniedCamera extends MobileScannerPlatform {
  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    throw const MobileScannerException(errorCode: MobileScannerErrorCode.permissionDenied);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('a denied camera still allows photos and manual entry without a session', (
    tester,
  ) async {
    final original = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = _DeniedCamera();
    addTearDown(() => MobileScannerPlatform.instance = original);
    await tester.pumpWidget(
      ShelfFlow(
        base: Uri.parse(endpoint),
        client: MockClient((_) => fail('No credentials have been provided')),
        store: MemoryStore(),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Проверить черновик'));
    await tap(tester, find.text('Сканировать камерой'));
    expect(find.textContaining('Нет доступа к камере'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Выбрать снимок'))
          .onPressed,
      isNotNull,
    );
    await tap(tester, key('manual-code'));
    await tester.enterText(key('manual-code'), preview);
    await tap(tester, find.text('Продолжить'));
    expect(find.byType(MobileScanner), findsNothing);
    expect(key('manager-login'), findsOneWidget);
  });

  testWidgets(
    'a manager can test rules, scan into a preview and close without a write or an installed session',
    (tester) async {
      final calls = <String>[];
      final store = MemoryStore();
      final client = MockClient((req) async {
        calls.add(req.method);
        if (req.method == 'POST') return response(sessionJson(role: 'manager'), 201);
        if (req.method == 'DELETE') return http.Response('', 204);
        expect(req.method, 'GET');
        expect(req.url.path, endsWith('/drafts/$inspectionId'));
        return response({
          'draft_id': inspectionId,
          'form_key': 'dairy',
          'base_version': 1,
          'schema': inspectionJson(fields: sample)['schema'],
        });
      });
      await tester.pumpWidget(
        ShelfFlow(base: Uri.parse(endpoint), client: client, store: store),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('Проверить черновик'));
      expect(find.text('Выбрать снимок'), findsOneWidget);
      await tester.enterText(key('manual-code'), 'https://example.invalid');
      await tap(tester, find.text('Продолжить'));
      expect(calls, isEmpty);
      expect(find.textContaining('Нужен QR-код'), findsOneWidget);
      await tester.enterText(key('manual-code'), preview);
      await tap(tester, find.text('Продолжить'));
      await tester.enterText(key('manager-login'), 'manager');
      await tester.enterText(key('manager-password'), 'input');
      await tap(tester, find.text('Открыть черновик'));
      expect(calls, ['POST', 'GET', 'DELETE']);
      expect(find.text('Проверка молока'), findsOneWidget);
      await tap(tester, find.text('Проверить ответы'));
      expect(find.text('Заполните поле'), findsWidgets);
      await tester.enterText(key('answer:quantity'), '4');
      await tap(tester, find.text('Да'));
      await tester.enterText(key('answer:comment'), 'hidden');
      await tap(tester, find.text('Нет'));
      expect(key('answer:comment'), findsNothing);
      await tap(tester, find.text('Сканировать этикетку'));
      await tester.enterText(key('manual-code'), code);
      await tap(tester, find.text('Продолжить'));
      await tap(tester, find.text('Применить'));
      await tap(tester, find.text('Проверить ответы'));
      expect(find.textContaining('Ответы прошли проверку'), findsOneWidget);
      await tap(tester, find.byTooltip('Закрыть черновик'));
      expect(find.text('Войти'), findsOneWidget);
      expect(find.text('Проверка молока'), findsNothing);
      expect(store.drafts, isEmpty);
      expect(store.saved, isNull);
      expect(calls, ['POST', 'GET', 'DELETE']);
    },
  );

  testWidgets(
    'a scan never overwrites an employee answer before confirmation and remains editable',
    (tester) async {
      Json? submitted;
      final store = MemoryStore()..saved = Session.fromJson(sessionJson());
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/inspections')) {
          return response({
            'items': [summaryJson()],
          });
        }
        if (request.url.path.endsWith('/offline/forms')) return response({'items': []});
        if (request.method == 'PUT') {
          submitted = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
          return response(resultJson(submitted!['answers']! as Json), 201);
        }
        return response(inspectionJson(fields: const [product, expires]));
      });
      await tester.pumpWidget(
        ShelfFlow(base: Uri.parse(endpoint), client: client, store: store),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('SF-204'));
      await tester.enterText(key('answer:gtin'), 'before');
      for (final accept in [false, true]) {
        await tap(tester, find.text('Сканировать этикетку'));
        await tester.enterText(key('manual-code'), '4601234567894');
        await tap(tester, find.text('Продолжить'));
        expect(find.textContaining('контрольная цифра'), findsOneWidget);
        await tester.enterText(key('manual-code'), code);
        await tap(tester, find.text('Продолжить'));
        expect(find.textContaining('заменены'), findsOneWidget);
        await tap(tester, find.text(accept ? 'Применить' : 'Отмена'));
        expect(find.text(accept ? '04601234567893' : 'before'), findsOneWidget);
        expect(submitted, isNull);
      }
      await tester.enterText(key('answer:gtin'), '04601234567893');
      await tap(tester, key('submit'));
      expect(submitted, {
        'answers': {'gtin': '04601234567893', 'expires_on': '2028-02-29'},
      });
    },
  );
}

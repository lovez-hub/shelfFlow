import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/draft_store.dart';
import 'package:shelfflow/data/inspection_repository.dart';
import 'package:shelfflow/data/optical.dart';
import 'package:shelfflow/data/session_repository.dart';
import 'package:shelfflow/domain/inspection.dart';
import 'package:shelfflow/domain/preview.dart';
import 'package:shelfflow/main.dart';
import 'package:zxing_lib/zxing.dart';

import '../test/label_image.dart';
import '../test/support.dart' show MemoryStore;

// Replace only the system photo chooser. The app reads and decodes each PNG.
final class _Gallery extends ImagePickerPlatform {
  _Gallery(this.bytes);
  final Uint8List bytes;
  final requests = <(ImageSource, bool)>[];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    requests.add((source, options.requestFullMetadata));
    return XFile.fromData(bytes, mimeType: 'image/png');
  }
}

// Lose only the response after the real service commits. Other requests hit
// the private Compose stack unless the device is intentionally disconnected.
final class _Transport extends http.BaseClient {
  _Transport({this.online = true});
  final _client = http.Client();
  bool online;
  bool loseReservation = false;
  bool loseUpload = false;
  final uploads = <String>[];
  final reservations = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!online) throw http.ClientException('Disconnected');
    final response = await _client.send(request);
    if (request.method == 'PUT') {
      final path = request.url.path;
      if (path.endsWith('/offline')) {
        uploads.add(path);
        if (loseUpload && response.statusCode == 201) {
          loseUpload = false;
          online = false;
        }
      } else if (path.contains('/inspections/') && !path.endsWith('/result')) {
        reservations.add(path);
        if (loseReservation && response.statusCode == 201) {
          loseReservation = false;
          online = false;
        }
      }
      if (!online) {
        await response.stream.drain<void>();
        throw http.ClientException('Lost receipt after successful commit');
      }
    }
    return response;
  }

  @override
  void close() => _client.close();
}

Future<void> portfolio(
  WidgetTester tester, {
  required Uri base,
  required SessionStore store,
  required String password,
  required Future<String> Function(String) manager,
  required Future<void> Function(String) capture,
}) async {
  Finder key(String id) => find.byKey(ValueKey(id));
  Finder text(String value) => find.text(value);
  Future<void> settle() async {
    await tester.pumpAndSettle(
      const Duration(milliseconds: 40),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 15),
    );
  }

  Future<void> tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await settle();
    await tester.tap(finder);
    await settle();
  }

  Future<void> selectPhoto(Uint8List bytes) async {
    final platform = ImagePickerPlatform.instance;
    try {
      final gallery = _Gallery(bytes);
      ImagePickerPlatform.instance = gallery;
      await tap(text('Выбрать снимок'));
      expect(gallery.requests, [(ImageSource.gallery, false)]);
    } finally {
      ImagePickerPlatform.instance = platform;
    }
  }

  Future<_Transport> restart({bool online = true}) async {
    final network = _Transport(online: online);
    await tester.pumpWidget(
      ShelfFlow(key: UniqueKey(), base: base, client: network, store: store),
    );
    await settle();
    return network;
  }

  await manager('journal');
  final png = base64Decode(await manager('preview'));
  final code = await decodeImageCode(png, preview: true);
  final address = PreviewAddress.parse(code);
  expect(address.key, 'dairy');
  final barcode = await labelImage('010460123456789317280229', BarcodeFormat.dataMatrix);
  final label = await decodeImageCode(barcode, preview: false);

  // The QR bitmap comes from the real editor, including the draft UUID.
  final checkClient = http.Client();
  try {
    final auth = SessionRepository(ApiClient(base, checkClient), store);
    for (final user in ['other-employee', 'manager']) {
      await expectLater(
        auth.preview(address, user, password),
        throwsA(
          isA<ApiFailure>().having(
            (e) => user == 'manager' ? e.status : e.code,
            'access',
            user == 'manager' ? 404 : 'manager_only',
          ),
        ),
      );
      expect(await store.load(), isNull);
    }
  } finally {
    checkClient.close();
  }

  await tap(text('Проверить черновик'));
  await selectPhoto(png);
  await tester.enterText(key('manager-login'), 'other-manager');
  await tester.enterText(key('manager-password'), password);
  await tap(text('Открыть черновик'));
  expect(text('Тестовый режим'), findsOneWidget);
  expect(await store.load(), isNull);
  await capture('phone-draft');
  await tap(text('Проверить ответы'));
  expect(text('Заполните поле'), findsWidgets);
  await tester.enterText(key('answer:quantity'), '24');

  Future<void> scan({bool photo = false}) async {
    await tap(text('Сканировать этикетку'));
    if (photo) {
      await capture('label-input');
      await selectPhoto(barcode);
    } else {
      await tester.enterText(key('manual-code'), label);
      await tap(text('Продолжить'));
    }
    expect(text('04601234567893'), findsOneWidget);
    if (photo) await capture('label-check');
    await tap(text('Применить'));
    expect(text('04601234567893'), findsOneWidget);
  }

  await scan();
  await tap(text('Проверить ответы'));
  expect(find.textContaining('Ответы прошли проверку'), findsOneWidget);
  await capture('phone-draft-ok');
  await tap(find.byTooltip('Закрыть черновик'));
  expect(await store.load(), isNull);
  await manager('label');

  await tester.enterText(key('login'), 'other-employee');
  await tester.enterText(key('password'), password);
  await tap(text('Войти'));
  expect(text('Доступно без сети'), findsOneWidget);
  final session = (await store.load())!;
  final drafts = DraftStore(store, base, session);
  expect((await drafts.offline.forms()).firstWhere((form) => form.key == 'dairy').version, 4);

  Future<void> begin(String delivery, int line, String category) async {
    await tap(text('Новая проверка'));
    await tester.enterText(key('delivery'), delivery);
    await tester.enterText(key('line'), '$line');
    await tap(text(category));
    if (line == 10) await capture('start-offline');
    await tap(text('Проверить данные'));
    await tap(text('Начать проверку'));
  }

  // An ambiguous reservation must keep its UUID and reopen the same pinned row.
  final first = await restart();
  first.loseReservation = true;
  await begin('SF-206', 1, 'Молочная продукция');
  expect(first.reservations, hasLength(1));
  expect(text('Проверить статус'), findsOneWidget);
  final reservation = (await drafts.offline.entries()).single;
  expect(first.reservations.single, endsWith(reservation.command.id));
  final recovered = await restart(online: false);
  expect(text('Проверить бронь'), findsOneWidget);
  recovered.online = true;
  await tap(text('Проверить бронь'));
  expect(recovered.reservations, isEmpty);
  expect(text('Версия 4'), findsOneWidget);
  await restart(online: false);
  await tap(text('SF-206'));
  expect(text('Версия 4'), findsOneWidget);
  await tap(find.byType(BackButton));

  const title = 'Молочная продукция';
  await begin('SF-205', 10, title);
  await tester.enterText(key('answer:quantity'), '24');
  await scan(photo: true);
  await settle();
  await capture('offline-filled');
  await restart(online: false);
  await tap(text('SF-205'));
  await tap(text('Вернуться к ответам'));
  expect(text('24'), findsOneWidget);
  expect(text('04601234567893'), findsOneWidget);
  await tap(text('В очередь'));
  expect(text('Ожидает отправки'), findsOneWidget);
  await begin('SF-205', 11, title);
  await tester.enterText(key('answer:quantity'), '15');
  await scan();
  await tap(text('В очередь'));
  expect(text('Ожидает отправки'), findsNWidgets(2));
  await capture('queue');
  final pending = (await drafts.offline.entries()).where((e) => e.pending);
  final next = pending.singleWhere((e) => e.command.line == 11);
  expect(pending.length, 2);

  // A second independent device receives the same line first.
  final second = http.Client();
  try {
    final repo = InspectionRepository(ApiClient(base, second), session, MemoryStore());
    await repo.cacheForms();
    final winner = await repo.create(StartCommand('dairy', 'SF-205', 10), offline: true);
    await repo.drafts.save(winner, {
      'quantity': 4,
      'gtin': '04601234567893',
      'expires_on': '2028-02-29',
    }, pending: true);
    await repo.sync();
    expect(await repo.drafts.offline.entries(), isEmpty);
  } finally {
    second.close();
  }

  await manager('rotate');
  final lost = await restart(online: false);
  lost.loseUpload = true;
  lost.online = true;
  await tap(find.byTooltip('Синхронизировать'));
  expect(lost.online, isFalse);
  expect(lost.uploads, contains(endsWith('/${next.command.id}/offline')));
  expect(
    (await drafts.offline.entries()).singleWhere((e) => e.command.line == 11).waiting,
    isTrue,
  );

  final retry = await restart();
  expect(retry.uploads, contains(endsWith('/${next.command.id}/offline')));
  expect(text('Строка занята'), findsOneWidget);
  expect(text('Ожидает отправки'), findsNothing);
  await capture('synced-phone');
  await tap(text('Строка занята'));
  expect(text('24'), findsOneWidget);
  expect(key('submit'), findsNothing);
  await capture('conflict');
  await tap(text('К списку проверок'));
  await tap(find.textContaining('Строка 11'));
  expect(text('Версия 4'), findsOneWidget);
  expect(text('15'), findsOneWidget);
  expect(text('04601234567893'), findsOneWidget);
  await capture('confirmed');
  await tap(text('К списку проверок'));
  await tap(key('logout'));
  await tap(text('Выйти'));
  expect(await store.load(), isNull);
  expect(await drafts.ids(), isEmpty);
  expect(await drafts.offline.entries(), isEmpty);
  expect(await drafts.offline.forms(), isEmpty);
}

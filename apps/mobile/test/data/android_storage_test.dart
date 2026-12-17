import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/draft_store.dart';
import 'package:shelfflow/data/session_repository.dart';
import 'package:shelfflow/domain/inspection.dart';

import '../support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const durability = MethodChannel('dev.shelfflow.employee/secure_storage');
  final base = Uri.parse(endpoint);
  final session = Session.fromJson(sessionJson());
  final row = Inspection.fromJson(inspectionJson());
  final other = Inspection.fromJson(inspectionJson(id: storeId));
  final failed = throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'draft_storage'));

  late DraftStore drafts;
  late Map<String, String> values;
  late String namespace;
  late bool unreadable;
  late List<String> operations;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    drafts = DraftStore(SecureSessionStore(base), base, session);
    unreadable = false;
    values = {};
    operations = [];
    messenger.setMockMethodCallHandler(storage, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      final options = args['options']! as Map<Object?, Object?>;
      namespace = options['storageNamespace']! as String;
      expect(namespace, startsWith('shelfflow_drafts_'));
      final key = args['key'] as String?;
      operations.add(call.method);
      switch (call.method) {
        case 'readAll':
          if (unreadable) {
            if (options['resetOnError'] == 'true') {
              values.clear();
              return values;
            }
            throw PlatformException(code: 'decrypt');
          }
          return values;
        case 'read':
          return values[key];
        case 'write':
          values[key!] = args['value']! as String;
        case 'delete':
          values.remove(key);
        case 'deleteAll':
          values.clear();
        default:
          fail('Unexpected storage operation ${call.method}');
      }
      return null;
    });
    messenger.setMockMethodCallHandler(durability, (call) async {
      expect(call.arguments, namespace);
      operations.add(call.method);
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(storage, null);
    messenger.setMockMethodCallHandler(durability, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('a failed Android listing cannot reset this employee’s other drafts', () async {
    await drafts.save(row, {'quantity': 8});
    await drafts.save(other, {'quantity': 9});
    unreadable = true;
    await expectLater(drafts.ids(), failed);
    expect((await drafts.read(other))!.answers, {'quantity': 9});
    unreadable = false;
    expect(await drafts.ids(), {inspectionId, storeId});
  });

  test('explicit logout can clear only its namespace despite an unreadable item', () async {
    await drafts.save(row, {'quantity': 8});
    await drafts.save(other, {'quantity': 9});
    unreadable = true;
    operations.clear();
    await drafts.close(clear: true);
    expect(operations, ['deleteAll', 'commit']);
    expect(values, isEmpty);
  });

  test('Android writes and deletions finish only after the native disk commit', () async {
    await drafts.save(row, {'quantity': 8});
    await drafts.remove(row);
    expect(operations, ['write', 'commit', 'delete', 'commit']);
    final gate = Completer<void>();
    messenger.setMockMethodCallHandler(durability, (_) async {
      await gate.future;
      throw PlatformException(code: 'disk');
    });
    final result = drafts.save(row, {'quantity': 8}, pending: true);
    final check = expectLater(result, failed);
    gate.complete();
    await check;
  });
}

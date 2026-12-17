import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/draft_store.dart';
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/inspection.dart';

import '../support.dart';

final class DelayedStore extends MemoryStore {
  final release = Completer<void>();
  bool fail = false;

  @override
  Future<void> writeDraft(String scope, String id, String? value) async {
    if (fail) throw PlatformException(code: 'locked');
    if (drafts.isEmpty) await release.future;
    await super.writeDraft(scope, id, value);
  }
}

void main() {
  final base = Uri.parse(endpoint);
  final session = Session.fromJson(sessionJson());
  final row = Inspection.fromJson(inspectionJson());
  const answers = {'quantity': 8, 'damaged': true, 'comment': 'Угол'};
  late MemoryStore storage;
  late DraftStore drafts;
  final invalid = throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'invalid_draft'));

  setUp(() {
    storage = MemoryStore();
    drafts = DraftStore(storage, base, session);
  });

  test('drafts stay scoped to the endpoint, employee, store, row and version', () async {
    await drafts.save(row, answers);
    expect(storage.drafts.values.single, isNot(contains(session.token)));
    expect(drafts.ids(), completion({inspectionId}));
    final restored = DraftStore(storage, base, Session.fromJson(sessionJson()));
    expect((await restored.read(row))?.answers, answers);
    expect(await DraftStore(storage, base.replace(port: 4000), session).read(row), isNull);
    final user = sessionJson();
    (user['user']! as Json)['store_id'] = inspectionId;
    final other = DraftStore(storage, base, Session.fromJson(user));
    expect(await other.read(row), isNull);
    await other.save(row, {'quantity': 80});
    (user['user']! as Json)['id'] = storeId;
    final colleague = DraftStore(storage, base, Session.fromJson(user));
    expect(await colleague.ids(), isEmpty);
    await expectLater(colleague.read(row), throwsA(isA<ApiFailure>()));
    expect(await drafts.read(Inspection.fromJson(inspectionJson(id: storeId))), isNull);
    await expectLater(drafts.read(Inspection.fromJson(inspectionJson(version: 3))), invalid);
    await drafts.close(clear: true);
    expect((await other.read(row))?.answers, {'quantity': 80});
    expect(await restored.read(row), isNull);
  });

  test('a corrupt, foreign or altered pending copy cannot become a write', () async {
    await drafts.save(row, answers);
    final key = storage.drafts.keys.single;
    final json = jsonDecode(storage.drafts[key]!) as Json;
    for (final raw in [
      '{',
      '[]',
      jsonEncode({...json, 'pending': true}),
      jsonEncode({...json, 'inspection_id': storeId}),
      jsonEncode({
        ...json,
        'answers': {'expires_on': '2026-02-31'},
      }),
      jsonEncode({
        ...json,
        'answers': {'damaged': 'false'},
      }),
      jsonEncode({
        ...json,
        'answers': {'damaged': false, 'comment': 'stale'},
      }),
    ]) {
      storage.drafts[key] = raw;
      await expectLater(drafts.read(row), invalid);
    }
    await drafts.remove(row);
    expect(await drafts.read(row), isNull);
  });

  test('intermediate input survives and a cleared draft disappears', () async {
    await drafts.save(row, {'quantity': '-', 'damaged': false});
    expect((await drafts.read(row))!.answers, {'quantity': '-', 'damaged': false});
    await drafts.save(row, {});
    expect(await drafts.ids(), isEmpty);
    final optional = Inspection.fromJson(
      inspectionJson(
        fields: [
          {...damaged, 'required': false},
        ],
      ),
    );
    await drafts.save(optional, {}, pending: true);
    expect((await drafts.read(optional))!.pending, isTrue);
  });

  test(
    'a delayed write cannot overwrite the latest change or resurrect after logout',
    () async {
      final slow = DelayedStore();
      final ordered = DraftStore(slow, base, session);
      final first = ordered.save(row, {'quantity': 1});
      final last = ordered.save(row, answers);
      final read = ordered.read(row);
      final closing = ordered.close(clear: true);
      await expectLater(ordered.save(row, answers), throwsA(isA<ApiFailure>()));
      slow.release.complete();
      await Future.wait([first, last]);
      expect((await read)!.answers, answers);
      await closing;
      expect(slow.drafts, isEmpty);
    },
  );

  test('a storage failure is visible and the next change can recover', () async {
    final locked = DelayedStore()..fail = true;
    final ordered = DraftStore(locked, base, session);
    await expectLater(
      ordered.save(row, answers),
      throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'draft_storage')),
    );
    locked.fail = false;
    locked.release.complete();
    await ordered.save(row, answers);
    expect((await ordered.read(row))!.answers, answers);
  });
}

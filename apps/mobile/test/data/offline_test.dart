import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/inspection_repository.dart';
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/inspection.dart';

import '../support.dart';

const answers = {'quantity': 7, 'damaged': false, 'expires_on': '2027-01-02'};
Json catalog({int version = 2}) => {
  'items': [
    {
      'form_key': 'dairy',
      'version': version,
      'schema': inspectionJson()['schema'],
      'grant': 'a' * 64,
    },
  ],
};

class FailingStore extends MemoryStore {
  bool locked = false;
  @override
  Future<void> writeDraft(String scope, String id, String? value) async {
    if (locked) throw PlatformException(code: 'locked');
    return super.writeDraft(scope, id, value);
  }
}

void main() {
  late FailingStore store;
  late Future<http.Response> Function(http.Request) handle;
  late InspectionRepository repo;
  InspectionRepository login([Json? credentials]) => InspectionRepository(
    ApiClient(Uri.parse(endpoint), MockClient((req) => handle(req))),
    Session.fromJson(credentials ?? sessionJson()),
    store,
  );
  Future<Inspection> local([int line = 8]) async {
    final row = await repo.create(StartCommand('dairy', 'SF-204', line), offline: true);
    await repo.drafts.save(row, answers, pending: true);
    return row;
  }

  setUp(() async {
    store = FailingStore();
    repo = login();
    handle = (req) async {
      expect(req.url.path, endsWith('/offline/forms'));
      return response(catalog());
    };
    await repo.cacheForms();
    handle = (_) async => throw http.ClientException('offline');
  });

  test('a pinned schema, grant and exact body survive restart and a later release', () async {
    expect(await repo.drafts.ids(), isEmpty);
    final row = await local();
    final id = row.summary.id;
    final calls = <http.Request>[];
    handle = (request) async {
      if (request.method == 'GET') return response(catalog(version: 3));
      calls.add(request);
      if (calls.length == 1) throw http.ClientException('lost after commit');
      return response(inspectionJson(id: id, answers: answers));
    };
    await repo.cacheForms();
    await expectLater(repo.sync(), throwsA(isA<ApiFailure>()));
    await repo.drafts.close(clear: false);
    repo = login();
    expect((await repo.drafts.offline.forms()).single.version, 3);
    final entry = (await repo.drafts.offline.entries()).single;
    expect(entry.pending, isTrue);
    expect(entry.inspection!.schema.fields.last.condition?.equals, isTrue);
    expect(entry.inspection!.summary.version, 2);
    expect((await repo.drafts.read(entry.inspection!))?.answers, answers);
    await Future.wait([repo.sync(), repo.sync()]);
    expect(calls, hasLength(2));
    expect(calls.last.url.toString(), '$endpoint/inspections/$id/offline');
    expect(calls.first.bodyBytes, calls.last.bodyBytes);
    expect(jsonDecode(calls.last.body), {
      'form_key': 'dairy',
      'delivery_ref': 'SF-204',
      'line_no': 8,
      'client_schema_version': 1,
      'version': 2,
      'grant': 'a' * 64,
      'answers': answers,
    });
    expect(await repo.drafts.offline.entries(), isEmpty);
    expect(await repo.drafts.ids(), isEmpty);
    expect(store.drafts.values.join(), isNot(contains('test-token')));
  });

  for (final reason in ['line_exists', 'invalid_grant', 'invalid_answers']) {
    test('a rejection ($reason) preserves answers without stalling the next line', () async {
      final first = await local();
      final next = await local(9);
      var calls = 0;
      handle = (req) async {
        calls++;
        if (req.url.path.contains(first.summary.id)) {
          return failure(reason == 'invalid_answers' ? 422 : 409, reason);
        }
        return response({
          ...inspectionJson(id: next.summary.id, answers: answers),
          'line_no': 9,
        }, 201);
      };
      await repo.sync();
      repo = login();
      await repo.sync();
      expect(calls, 2);
      final entry = (await repo.drafts.offline.entries()).single;
      expect(entry.rejection, reason);
      expect((await repo.drafts.read(entry.inspection!))!.answers, answers);
      await repo.drafts.offline.forget(entry.command.id);
      expect(await repo.drafts.ids(), isEmpty);
      expect(await repo.drafts.offline.entries(), isEmpty);
    });
  }

  test(
    'uncertain reservation survives restart, blocks a new UUID, reconciles by GET',
    () async {
      final command = StartCommand('dairy', 'SF-204', 8);
      await expectLater(repo.create(command), throwsA(isA<ApiFailure>()));
      repo = login();
      final entry = (await repo.drafts.offline.entries()).single;
      expect(entry.inspection, isNull);
      expect(entry.command.id, command.id);
      for (final offline in [true, false]) {
        await expectLater(
          repo.create(StartCommand('produce', 'SF-204', 8), offline: offline),
          throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'local_line')),
        );
      }
      handle = (req) async {
        expect(req.method, 'GET');
        expect(req.url.path, endsWith(command.id));
        return response(inspectionJson(id: command.id));
      };
      final pinned = await repo.create(entry.command, reconcile: true);
      expect((await repo.drafts.offline.entries()).single.inspection?.summary.id, command.id);
      await repo.drafts.save(pinned, answers, pending: true);
      final methods = <String>[];
      handle = (req) async {
        methods.add(req.method);
        return req.method == 'GET'
            ? response(inspectionJson(id: command.id))
            : response(resultJson(answers, id: command.id), 201);
      };
      await login().sync();
      expect(methods, ['GET', 'PUT']);
      expect(await repo.drafts.offline.entries(), isEmpty);
    },
  );

  test('a missing reservation may only be PUT with its original UUID', () async {
    final command = StartCommand('dairy', 'SF-204', 8);
    await expectLater(repo.create(command), throwsA(isA<ApiFailure>()));
    repo = login();
    final methods = <String>[];
    handle = (req) async {
      methods.add(req.method);
      expect(req.url.path, endsWith(command.id));
      if (req.method == 'GET') return failure(404, 'not_found');
      expect(jsonDecode(req.body), command.toJson());
      return response(inspectionJson(id: command.id), 201);
    };
    await repo.create((await repo.drafts.offline.entries()).single.command, reconcile: true);
    expect(methods, ['GET', 'PUT']);
  });

  test('online pinned work refuses to overwrite an already accepted result', () async {
    handle = (_) async => response(inspectionJson());
    final pinned = await repo.open(inspectionId);
    await repo.drafts.save(pinned, answers, pending: true);
    handle = (req) async {
      expect(req.method, 'GET');
      return response(inspectionJson(answers: {...answers, 'quantity': 99}));
    };
    await login().sync();
    final entry = (await repo.drafts.offline.entries()).single;
    expect(entry.rejection, 'result_locked');
    expect(entry.inspection?.result?.answers['quantity'], 99);
    expect((await repo.drafts.read(pinned))?.answers, answers);
  });

  test('a session boundary hides all cached data and expires before an upload', () async {
    await local();
    for (final field in ['id', 'store_id']) {
      final user = sessionJson();
      (user['user']! as Json)[field] = inspectionId;
      final other = login(user);
      expect(await other.drafts.offline.entries(), isEmpty);
      expect(await other.drafts.offline.forms(), isEmpty);
      await other.sync();
    }
    handle = (_) async => fail('expired session made a request');
    final expired = login(sessionJson(expiresAt: DateTime.utc(2020)));
    await expectLater(
      expired.sync(),
      throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'expired')),
    );
    expect((await login().drafts.offline.entries()).single.pending, isTrue);
  });

  test('overlapping sync requests keep their own frozen line selections', () async {
    final first = await local();
    final second = await local(9);
    final third = await local(10);
    final calls = <String>[];
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    handle = (request) async {
      final id = request.url.pathSegments.reversed.elementAt(1);
      calls.add(id);
      if (id == first.summary.id) {
        started.complete();
        return reply.future;
      }
      return response({...inspectionJson(id: id, answers: answers), 'line_no': 9});
    };
    final sending = repo.sync(only: {first.summary.id});
    await started.future;
    final selection = {second.summary.id};
    final queued = repo.sync(only: selection);
    selection.clear();
    expect(calls, [first.summary.id]);
    reply.complete(response(inspectionJson(id: first.summary.id, answers: answers)));
    await Future.wait([sending, queued]);
    expect(calls, [first.summary.id, second.summary.id]);
    expect((await repo.drafts.offline.entries()).single.command.id, third.summary.id);
  });

  for (final code in ['unavailable', 'invalid_response']) {
    test('a queued selection still runs after $code on a different line', () async {
      final first = await local();
      final second = await local(9);
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      final sent = <String>[];
      handle = (request) async {
        final id = request.url.pathSegments.reversed.elementAt(1);
        sent.add(id);
        if (id == first.summary.id) {
          started.complete();
          return reply.future;
        }
        return response({...inspectionJson(id: id, answers: answers), 'line_no': 9});
      };
      final failed = expectLater(
        repo.sync(only: {first.summary.id}),
        throwsA(isA<ApiFailure>().having((e) => e.code, 'code', code)),
      );
      await started.future;
      final queued = repo.sync(only: {second.summary.id});
      expect(sent, [first.summary.id]);
      reply.complete(code == 'invalid_response' ? response({}) : failure(503, code));
      await Future.wait([failed, queued]);
      expect(sent, [first.summary.id, second.summary.id]);
      final remaining = (await repo.drafts.offline.entries()).single;
      expect(remaining.command.id, first.summary.id);
      expect(remaining.pending, isTrue);
    });
  }

  test('the next upload skips drafts edited or discarded while waiting', () async {
    final first = await local();
    final edited = await local(9);
    final discarded = await local(10);
    final calls = <String>[];
    handle = (request) async {
      final id = request.url.pathSegments.reversed.elementAt(1);
      calls.add(id);
      if (id == first.summary.id) {
        await repo.drafts.save(edited, {...answers, 'quantity': 18});
        await repo.drafts.offline.forget(discarded.summary.id);
        return response(inspectionJson(id: id, answers: answers));
      }
      return failure(409, 'line_exists');
    };
    await repo.sync();
    expect(calls, [first.summary.id]);
    expect((await repo.drafts.offline.entries()).single.command.id, edited.summary.id);
    expect((await repo.drafts.read(edited))?.answers['quantity'], 18);
  });

  test('a late upload cannot remove a newer local draft', () async {
    final row = await local();
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    handle = (request) async {
      started.complete();
      return reply.future;
    };
    final uploading = repo.sync();
    await started.future;
    final edited = {...answers, 'quantity': 11};
    await repo.drafts.save(row, edited);
    reply.complete(response(inspectionJson(id: row.summary.id, answers: answers)));
    await uploading;
    expect((await repo.drafts.read(row))?.answers, edited);
    expect((await repo.drafts.offline.entries()).single.pending, isFalse);
  });

  test('a late refusal cannot recreate a discarded line', () async {
    final row = await local();
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    handle = (request) async {
      started.complete();
      return reply.future;
    };
    final uploading = repo.sync();
    await started.future;
    await repo.drafts.offline.forget(row.summary.id);
    reply.complete(failure(409, 'line_exists'));
    await uploading;
    expect((await repo.drafts.offline.scan()).unreadable, isFalse);
    expect(await repo.drafts.offline.entries(), isEmpty);
  });

  test('logout wins over a late sync response', () async {
    await local();
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    handle = (req) async {
      started.complete();
      return reply.future;
    };
    final attempt = repo.sync();
    await started.future;
    await repo.drafts.close(clear: true);
    reply.complete(failure(409, 'line_exists'));
    await expectLater(attempt, throwsA(isA<ApiFailure>()));
    expect(store.drafts, isEmpty);
  });

  test('failed durable writes prevent both a reservation and any queued upload', () async {
    handle = (_) async => fail('undurable write sent to server');
    store.locked = true;
    await expectLater(
      repo.create(StartCommand('dairy', 'SF-204', 8)),
      throwsA(isA<ApiFailure>()),
    );
    store.locked = false;
    final row = await repo.create(StartCommand('dairy', 'SF-204', 9), offline: true);
    store.locked = true;
    await expectLater(
      repo.drafts.save(row, answers, pending: true),
      throwsA(isA<ApiFailure>()),
    );
    await repo.sync();
    expect((await repo.drafts.offline.entries()).single.pending, isFalse);
  });
  test('a damaged schema does not block unrelated work or allow a duplicate', () async {
    final row = await local();
    final indexKey = store.drafts.keys.singleWhere((key) => key.contains('@line:'));
    final metadata = jsonDecode(store.drafts[indexKey]!) as Json;
    store.drafts[indexKey] = jsonEncode({
      ...metadata,
      'schema': {'bad': true},
    });
    for (final offline in [true, false]) {
      await expectLater(
        repo.create(StartCommand('produce', 'SF-204', 8), offline: offline),
        throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'local_line')),
      );
    }
    final next = await local(9);
    final index = await repo.drafts.offline.scan();
    expect(index.entries.single.command.id, next.summary.id);
    expect(index.unreadable, isTrue);
    expect(await repo.drafts.read(row), isNotNull);
    store.drafts[indexKey] = '{';
    await expectLater(
      repo.create(StartCommand('dairy', 'SF-204', 10), offline: true),
      throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'invalid_draft')),
    );
    expect(await repo.drafts.read(next), isNotNull);
  });

  test('removing a malformed index key cannot erase unrelated protected data', () async {
    final row = await local();
    final scope = repo.drafts.scope;
    for (final suffix in ['', '@catalog', '@line:${row.summary.id}']) {
      await store.writeDraft(scope, '@line:$suffix', '{');
      final issue = (await repo.drafts.offline.scan()).damaged.single;
      expect(issue.command, isNull);
      await repo.drafts.offline.forgetDamaged(issue.id);
      expect((await repo.drafts.offline.scan()).damaged, isEmpty);
      expect((await repo.drafts.offline.forms()).single.version, 2);
      expect((await repo.drafts.offline.entries()).single.command.id, row.summary.id);
    }
    await local(9);
  });

  test('a corrupt copy is isolated and cannot block a different result', () async {
    final row = await local();
    final next = await local(9);
    final key = store.drafts.keys.singleWhere((key) => key.endsWith('.${row.summary.id}'));
    store.drafts[key] = '{';
    int calls = 0;
    handle = (req) async {
      calls++;
      expect(req.url.path, endsWith('/${next.summary.id}/offline'));
      return response({
        ...inspectionJson(id: next.summary.id, answers: answers),
        'line_no': 9,
      }, 201);
    };
    await repo.sync();
    expect(calls, 1);
    expect((await repo.drafts.offline.scan()).unreadable, isTrue);
    expect(store.drafts[key], '{');
  });

  for (final status in [400, 403, 404, 429, 503]) {
    test(
      'a failed reservation status GET ($status) cannot clear or repeat the original PUT',
      () async {
        final command = StartCommand('dairy', 'SF-204', 8);
        final methods = <String>[];
        handle = (request) async {
          expect(request.url.path, endsWith(command.id));
          methods.add(request.method);
          if (request.method == 'PUT') throw TimeoutException('lost response');
          return failure(status, 'unavailable');
        };
        for (final retry in [false, true]) {
          await expectLater(
            login().create(command, reconcile: retry),
            throwsA(isA<ApiFailure>().having((e) => e.uncertain, 'uncertain', true)),
          );
          expect((await repo.drafts.offline.entries()).single.command.id, command.id);
        }
        expect(methods, ['PUT', 'GET', 'GET']);
      },
    );
  }

  test('a malformed success must not remove the pending row', () async {
    final row = await local();
    handle = (req) async => response(inspectionJson(id: row.summary.id));
    await expectLater(
      repo.sync(),
      throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'invalid_response')),
    );
    expect((await repo.drafts.offline.entries()).single.waiting, isTrue);
  });
}

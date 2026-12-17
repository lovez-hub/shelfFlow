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
import 'package:shelfflow/ui/inspection/inspection_view_model.dart';
import 'package:shelfflow/ui/start/start_view_model.dart';

import '../support.dart';

final class _UnavailableStore extends MemoryStore {
  bool unavailable = true;
  Completer<void>? gate;
  @override
  Future<void> writeDraft(String scope, String id, String? value) async {
    if (unavailable) throw PlatformException(code: 'locked');
    await gate?.future;
    return super.writeDraft(scope, id, value);
  }
}

void main() {
  InspectionRepository repository(Future<http.Response> Function(http.Request) handler) =>
      InspectionRepository(
        ApiClient(Uri.parse(endpoint), MockClient(handler)),
        Session.fromJson(sessionJson()),
        MemoryStore(),
      );

  for (final savedQuantity in [null, 8, 9]) {
    test(
      'a restarted submission reconciles the original request, server quantity $savedQuantity',
      () async {
        final store = MemoryStore();
        final calls = <http.Request>[];
        final session = Session.fromJson(sessionJson());
        final open = Inspection.fromJson(inspectionJson(fields: [quantity]));
        var online = false;
        InspectionRepository makeRepository() => InspectionRepository(
          ApiClient(
            Uri.parse(endpoint),
            MockClient((req) async {
              calls.add(req);
              if (req.method == 'PUT') {
                final persisted = jsonDecode(store.drafts.values.single) as Json;
                expect(persisted['pending'], true);
                expect(persisted['answers'], {'quantity': 8});
              }
              if (!online) return failure(503, 'unavailable');
              if (req.method == 'GET') {
                return response(
                  inspectionJson(
                    fields: [quantity],
                    answers: savedQuantity == null ? null : {'quantity': savedQuantity},
                  ),
                );
              }
              return response(resultJson({'quantity': 8}), 201);
            }),
          ),
          session,
          store,
        );
        final first = InspectionViewModel(makeRepository(), open);
        first.change(first.visible.single, '8');
        await first.submit();
        expect(calls.map((r) => r.method), ['PUT', 'GET']);
        expect(first.uncertain, isTrue);
        first.dispose();

        online = true;
        final repo = makeRepository();
        final resumed = InspectionViewModel(repo, await repo.read(inspectionId));
        addTearDown(resumed.dispose);
        await resumed.restore();
        if (savedQuantity == null) {
          expect(resumed.uncertain, isTrue);
          expect(resumed.locked, isTrue);
          resumed.change(resumed.visible.single, '10');
          await resumed.submit();
          expect(calls.map((r) => r.method), ['PUT', 'GET', 'GET', 'GET', 'PUT']);
          expect(calls.last.url, calls.first.url);
          expect(calls.last.bodyBytes, calls.first.bodyBytes);
        } else {
          expect(calls.map((r) => r.method), ['PUT', 'GET', 'GET']);
        }
        expect(resumed.completed, isTrue);
        expect(resumed.differentResult, savedQuantity == 9);
        expect(resumed.answers['quantity'], savedQuantity ?? 8);
        if (savedQuantity == 9) {
          expect((await repo.drafts.read(open))?.answers, {'quantity': 8});
          final entry = (await repo.drafts.offline.entries()).single;
          expect(entry.rejection, 'result_locked');
          expect(entry.waiting, isFalse);
          expect(entry.inspection?.result?.answers, {'quantity': 9});
        } else {
          expect(store.drafts, isEmpty);
        }
      },
    );
  }

  test(
    'a failed local write blocks submission until the same answers can be saved',
    () async {
      final store = _UnavailableStore();
      var writes = 0;
      final repo = InspectionRepository(
        ApiClient(
          Uri.parse(endpoint),
          MockClient((request) async {
            writes++;
            return response(resultJson({'quantity': 8}), 201);
          }),
        ),
        Session.fromJson(sessionJson()),
        store,
      );
      final vm = InspectionViewModel(
        repo,
        Inspection.fromJson(inspectionJson(fields: [quantity])),
      );
      addTearDown(vm.dispose);
      vm.change(vm.visible.single, '8');
      await vm.submit();
      expect(vm.draftFailure?.code, 'draft_storage');
      expect(vm.locked, isFalse);
      expect(vm.answers, {'quantity': 8});
      expect(writes, 0);
      store.unavailable = false;
      await vm.submit();
      expect(vm.completed, isTrue);
      expect(store.drafts, isEmpty);
      expect(writes, 1);
    },
  );

  test('retrying a slow local save cannot unlock a submitted draft on restart', () async {
    final store = _UnavailableStore();
    final repo = InspectionRepository(
      ApiClient(Uri.parse(endpoint), MockClient((_) async => failure(503, 'unavailable'))),
      Session.fromJson(sessionJson()),
      store,
    );
    final open = Inspection.fromJson(inspectionJson(fields: [quantity]));
    final vm = InspectionViewModel(repo, open);
    addTearDown(vm.dispose);
    vm.change(vm.visible.single, '8');
    await repo.drafts.ids();
    expect(vm.draftFailure?.code, 'draft_storage');
    store.unavailable = false;
    store.gate = Completer<void>();
    final sending = vm.submit();
    expect(vm.busy, isTrue);
    final retry = vm.saveChanges();
    store.gate!.complete();
    await Future.wait([sending, retry]);
    expect(vm.uncertain, isTrue);
    final restarted = InspectionViewModel(repo, open);
    addTearDown(restarted.dispose);
    await restarted.restore();
    expect(restarted.uncertain, isTrue);
    expect(restarted.answers, {'quantity': 8});
  });

  for (final reason in ['403', '404', '422', '429', 'version', 'start', 'locked']) {
    test('a failed status read ($reason) keeps the original pending answers', () async {
      final calls = <String>[];
      final open = Inspection.fromJson(inspectionJson(fields: [quantity]));
      final repo = repository((request) async {
        calls.add(request.method);
        if (calls.length == 1) {
          return reason == 'locked'
              ? failure(409, 'result_locked')
              : failure(503, 'unavailable');
        }
        if (calls.length == 2) {
          return switch (reason) {
            'version' => response(inspectionJson(version: 3, fields: [quantity])),
            'start' => response({
              ...inspectionJson(fields: [quantity]),
              'started_at': '2026-12-05T05:30:43Z',
            }),
            'locked' => response(inspectionJson(fields: [quantity])),
            _ => failure(int.parse(reason), 'denied'),
          };
        }
        return response(inspectionJson(fields: [quantity], answers: {'quantity': 8}));
      });
      final vm = InspectionViewModel(repo, open);
      addTearDown(vm.dispose);
      vm.change(vm.visible.single, '8');
      await vm.submit();
      expect(calls, ['PUT', 'GET']);
      expect(vm.uncertain, isTrue);
      expect((await repo.drafts.read(open))?.pending, isTrue);
      vm.change(vm.visible.single, '9');
      expect(vm.answers, {'quantity': 8});
      await vm.submit();
      expect(calls, ['PUT', 'GET', 'GET']);
      expect(vm.completed, isTrue);
      expect(await repo.drafts.read(open), isNull);
    });
  }

  test('a confirmed rejection after a retry saves a correctable draft', () async {
    final calls = <String>[];
    final open = Inspection.fromJson(inspectionJson(fields: [quantity]));
    final repo = repository((request) async {
      calls.add(request.method);
      if (calls.length <= 2) return failure(503, 'unavailable');
      if (request.method == 'GET') return response(inspectionJson(fields: [quantity]));
      return failure(
        422,
        'invalid_answers',
        errors: [
          {'path': '/answers/quantity', 'code': 'out_of_range'},
        ],
      );
    });
    final vm = InspectionViewModel(repo, open);
    addTearDown(vm.dispose);
    vm.change(vm.visible.single, '8');
    await vm.submit();
    await vm.submit();
    expect(calls, ['PUT', 'GET', 'GET', 'PUT']);
    expect(vm.locked, isFalse);
    expect(vm.error(vm.visible.single), 'out_of_range');
    expect((await repo.drafts.read(open))?.pending, isFalse);
  });

  test('uncertain start locks inputs and a later check reuses the first UUID', () async {
    final calls = <http.Request>[];
    final vm = StartViewModel(
      repository((request) async {
        if (request.url.path.endsWith('/forms')) {
          return response({
            'items': [categoryJson],
          });
        }
        calls.add(request);
        if (calls.length <= 2) return failure(503, 'unavailable');
        return response(inspectionJson(id: request.url.pathSegments.last));
      }),
    );
    addTearDown(vm.dispose);
    await vm.load();
    expect(await vm.start('SF-204', 8), isNull);
    expect(vm.locked, isTrue);
    final started = await vm.start('SF-205', 1);
    expect(started!.summary.delivery, 'SF-204');
    expect(calls.map((entry) => entry.method), ['PUT', 'GET', 'GET']);
    expect(calls.map((entry) => entry.url).toSet().length, 1);
    expect(calls.where((call) => call.method == 'PUT'), hasLength(1));
  });

  test('a definite line conflict unlocks the draft for corrections', () async {
    final vm = StartViewModel(
      repository(
        (request) async => request.method == 'GET'
            ? response({
                'items': [categoryJson],
              })
            : failure(409, 'line_exists'),
      ),
    );
    addTearDown(vm.dispose);
    await vm.load();
    bool? observed;
    vm.addListener(() => observed = vm.locked);
    expect(await vm.start('SF-204', 8), isNull);
    expect(vm.failure?.code, 'line_exists');
    expect(observed, isFalse);
  });

  test(
    'a second submit is suppressed, unresolved status only allows the same payload',
    () async {
      final pending = Completer<http.Response>();
      final started = Completer<void>();
      final calls = <http.Request>[];
      final repo = repository((request) async {
        calls.add(request);
        if (calls.length == 1) started.complete();
        return switch (calls.length) {
          1 => pending.future,
          2 => failure(503, 'unavailable'),
          3 => response(inspectionJson(fields: [quantity])),
          _ => response(resultJson({'quantity': 7})),
        };
      });
      final vm = InspectionViewModel(
        repo,
        Inspection.fromJson(inspectionJson(fields: [quantity])),
      );
      addTearDown(vm.dispose);
      final field = vm.visible.single;
      vm.change(field, '7');
      final sending = vm.submit();
      await started.future;
      await vm.submit();
      expect(calls, hasLength(1));
      expect(vm.busy, isTrue);
      pending.complete(failure(503, 'unavailable'));
      await sending;
      expect(vm.locked, isTrue);
      expect(vm.completed, isFalse);
      vm.change(field, '9');
      await vm.submit();
      expect(calls.map((entry) => entry.method), ['PUT', 'GET', 'GET', 'PUT']);
      expect(calls.first.bodyBytes, calls.last.bodyBytes);
      expect(vm.answers, {'quantity': 7});
      expect(vm.completed, isTrue);
      await vm.submit();
      expect(calls, hasLength(4));
    },
  );

  test(
    'a conflicting completion displays the server result and never claims this answer',
    () async {
      final repo = repository(
        (request) async => request.method == 'GET'
            ? response(inspectionJson(fields: [damaged], answers: {'damaged': true}))
            : failure(409, 'result_locked'),
      );
      final vm = InspectionViewModel(
        repo,
        Inspection.fromJson(inspectionJson(fields: [damaged])),
      );
      addTearDown(vm.dispose);
      vm.change(vm.visible.single, false);
      await vm.submit();
      expect(vm.completed, isTrue);
      expect(vm.differentResult, isTrue);
      expect(vm.answers, {'damaged': true});
      final entry = (await repo.drafts.offline.entries()).single;
      expect(entry.rejection, 'result_locked');
      expect(entry.draft?.answers, {'damaged': false});
      expect(entry.inspection?.result?.answers, {'damaged': true});
      expect(vm.canRemove, isTrue);
      expect(await vm.removeLocal(), isTrue);
      expect(await repo.drafts.offline.entries(), isEmpty);
    },
  );

  test(
    'optional whitespace is omitted and an explicit false answer remains in the payload',
    () async {
      final note = {...comment, 'required': false}..remove('visible_if');
      late Json sent;
      final repo = repository((request) async {
        sent = jsonDecode(utf8.decode(request.bodyBytes)) as Json;
        return response(resultJson({'damaged': false}));
      });
      final vm = InspectionViewModel(
        repo,
        Inspection.fromJson(inspectionJson(fields: [damaged, note])),
      );
      addTearDown(vm.dispose);
      vm.change(vm.visible.first, false);
      vm.change(vm.visible.last, '  ');
      await vm.submit();
      expect(sent, {
        'answers': {'damaged': false},
      });
    },
  );
}

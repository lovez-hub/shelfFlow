import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/inspection_repository.dart';
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/inspection.dart';

import '../support.dart';

const answers = {'quantity': 8, 'expires_on': '2026-12-23', 'damaged': false};

void main() {
  final start = StartCommand('dairy', 'SF-204', 8);
  final open = Inspection.fromJson(inspectionJson());

  InspectionRepository repository(Future<http.Response> Function(http.Request) handler) =>
      InspectionRepository(
        ApiClient(Uri.parse(endpoint), MockClient(handler)),
        Session.fromJson(sessionJson()),
        MemoryStore(),
      );

  test('lost start and missing inspection replay the exact PUT and UUID', () async {
    final requests = <http.Request>[];
    final repo = repository((request) async {
      requests.add(request);
      if (requests.length == 1) throw TimeoutException('lost');
      if (requests.length == 2) return failure(404, 'not_found');
      return response(inspectionJson(id: start.id), 201);
    });
    final result = await repo.start(start);
    expect(result.summary.id, start.id);
    expect(
      start.id,
      matches(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'),
    );
    expect(requests.map((r) => r.method), ['PUT', 'GET', 'PUT']);
    expect(requests.map((r) => r.url.toString()).toSet(), {
      '$endpoint/inspections/${start.id}',
    });
    expect(requests.first.bodyBytes, requests.last.bodyBytes);
    expect(jsonDecode(requests.first.body), {
      'form_key': 'dairy',
      'delivery_ref': 'SF-204',
      'line_no': 8,
      'client_schema_version': 1,
    });
    expect(
      requests.map((r) => r.headers['authorization']),
      everyElement('Bearer test-token'),
    );
  });

  test('lost start accepts a committed inspection without another write', () async {
    final calls = <String>[];
    final repo = repository((request) async {
      calls.add(request.method);
      if (request.method == 'PUT') throw http.ClientException('lost');
      return response(inspectionJson(id: start.id));
    });
    expect((await repo.start(start)).summary.version, 2);
    expect(calls, ['PUT', 'GET']);
  });

  test('lost result reads the frozen completed version without another write', () async {
    final calls = <String>[];
    final repo = repository((request) async {
      calls.add('${request.method} ${request.url.path}');
      if (request.method == 'PUT') return failure(503, 'unavailable');
      return response(inspectionJson(answers: answers));
    });
    final completed = await repo.finish(open, answers);
    expect(completed.result?.answers, answers);
    expect(calls, [
      'PUT /api/v1/inspections/$inspectionId/result',
      'GET /api/v1/inspections/$inspectionId',
    ]);
  });

  test(
    'after a lost result, an open inspection replays only the submitted answers',
    () async {
      final writes = <List<int>>[];
      final repo = repository((request) async {
        if (request.method == 'GET') return response(inspectionJson());
        writes.add(request.bodyBytes);
        if (writes.length == 1) throw http.ClientException('lost');
        return response(resultJson(answers), 201);
      });
      expect((await repo.finish(open, answers)).result?.answers, answers);
      expect(writes.length, 2);
      expect(writes.first, writes.last);
      expect(jsonDecode(utf8.decode(writes.last)), {'answers': answers});
    },
  );

  test('conflicting results read the original answers instead of overwriting them', () async {
    final repo = repository(
      (request) async => request.method == 'PUT'
          ? failure(409, 'result_locked')
          : response(inspectionJson(answers: answers)),
    );
    expect((await repo.finish(open, {...answers, 'quantity': 1})).result?.answers, answers);
  });

  test('no blind retry after a field error or a line conflict', () async {
    var count = 0;
    final repo = repository((request) async {
      count++;
      if (request.url.path.endsWith('/result')) {
        return failure(
          422,
          'invalid_answers',
          errors: [
            {'path': '/answers/quantity', 'code': 'out_of_range'},
          ],
        );
      }
      return failure(409, 'line_exists');
    });
    await expectLater(
      repo.finish(open, answers),
      throwsA(
        isA<ApiFailure>().having((error) => error.fields, 'fields', {
          '/answers/quantity': 'out_of_range',
        }),
      ),
    );
    await expectLater(
      repo.start(start),
      throwsA(isA<ApiFailure>().having((error) => error.code, 'code', 'line_exists')),
    );
    expect(count, 2);
  });

  test('only published categories can be opened', () async {
    final repo = repository(
      (request) async => response({
        'items': [
          categoryJson,
          {'form_key': 'produce', 'title': 'Овощи', 'current_version': 0},
        ],
      }),
    );
    expect((await repo.forms()).map((item) => item.title), ['Молочная продукция']);
  });

  test('journal preserves filters when moving through a cursor', () async {
    late Uri uri;
    final repo = repository((request) async {
      uri = request.url;
      return response({
        'items': [summaryJson()],
        'next_cursor': null,
      });
    });
    final page = await repo.list(cursor: 'a+b=', status: 'in_progress', delivery: 'SF-204');
    expect(uri.queryParameters, containsPair('cursor', 'a+b='));
    expect(uri.queryParameters, containsPair('delivery_ref', 'SF-204'));
    expect(uri.queryParameters, containsPair('status', 'in_progress'));
    expect(page.items.single.delivery, 'SF-204');
    expect(page.nextCursor, isNull);
  });

  test('another employee cannot leak into this session', () async {
    final repo = repository(
      (request) async => response({...inspectionJson(), 'employee_id': storeId}),
    );
    await expectLater(repo.read(inspectionId), throwsA(isA<ApiFailure>()));
  });

  test('status and result must agree and reference the same version', () {
    for (final json in <Json>[
      {...inspectionJson(), 'status': 'completed'},
      {...inspectionJson(answers: answers), 'status': 'in_progress'},
      {...inspectionJson(answers: answers), 'version': 3},
    ]) {
      expect(() => Inspection.fromJson(json), throwsFormatException);
    }
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/inspection_repository.dart';
import 'package:shelfflow/data/session_repository.dart';
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/inspection.dart';
import 'package:uuid/uuid.dart';

import '../test/support.dart' show MemoryStore;

// Lose only the first successful response from each real PUT. Reads and
// repetitions always reach the configured API.
class _LossyClient extends http.BaseClient {
  final _inner = http.Client();
  final lost = <String>{};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (request.method == 'PUT' && response.statusCode == 201 && lost.add(request.url.path)) {
      await response.stream.drain<void>();
      throw http.ClientException('Simulated loss after commit');
    }
    return response;
  }

  @override
  void close() => _inner.close();
}

void main() {
  test('employee starts, recovers, replays and reopens a real inspection', () async {
    final env = Platform.environment;
    final login = env['SHELFFLOW_EMPLOYEE_LOGIN'];
    final password = env['SHELFFLOW_EMPLOYEE_PASSWORD'];
    final url = apiUri(
      env['API_BASE_URL'] ?? 'http://127.0.0.1:8080/api/v1',
      development: true,
    );
    if (login == null || password == null || url == null) {
      fail('Set API_BASE_URL, SHELFFLOW_EMPLOYEE_LOGIN and SHELFFLOW_EMPLOYEE_PASSWORD.');
    }
    final transport = _LossyClient();
    addTearDown(transport.close);
    final api = ApiClient(url, transport);
    final store = MemoryStore();
    final auth = SessionRepository(api, store);
    final session = await auth.login(login, password);
    addTearDown(() => auth.revoke(session));

    final repository = InspectionRepository(api, session, store);
    final categories = await repository.forms();
    expect(categories, isNotEmpty, reason: 'Publish a form before running the live test.');
    final delivery = 'FL-${const Uuid().v4().substring(0, 20).toUpperCase()}';
    final command = StartCommand(categories.first.key, delivery, 1);
    final started = await repository.start(command);
    final replay = await repository.start(command);
    expect(replay.summary.id, started.summary.id);
    expect(replay.summary.version, started.summary.version);
    expect(replay.result, isNull);

    final answers = <String, Object?>{};
    for (final field in started.schema.fields) {
      if (!field.visibleIn(answers)) continue;
      answers[field.id] = switch (field.type) {
        FieldType.number => field.min!,
        FieldType.text => 'Я',
        FieldType.date => '2028-02-29',
        FieldType.checkbox => false,
      };
    }
    expect(started.schema.validate(answers), isEmpty);
    final saved = await repository.finish(started, answers);
    final repeated = await repository.finish(started, answers);
    expect(transport.lost.length, 2);
    expect(saved.result?.answers, answers);
    expect(repeated.result?.completedAt, saved.result!.completedAt);
    final page = await repository.list(delivery: delivery, status: 'completed');
    final detail = await repository.read(page.items.single.id);
    expect(detail.summary.version, started.summary.version);
    expect(detail.result?.answers, answers);
    expect(
      detail.schema.fields.map((field) => field.label),
      started.schema.fields.map((field) => field.label),
    );
  });
}

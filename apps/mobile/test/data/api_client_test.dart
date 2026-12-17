import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/domain/inspection.dart';

import '../support.dart';

void main() {
  test('size limit counts encoded UTF-8 bytes before sending', () async {
    var count = 0;
    final api = ApiClient(
      Uri.parse(endpoint),
      MockClient((request) async {
        count++;
        return response({});
      }),
    );
    await expectLater(
      api.request(
        'POST',
        '/sessions',
        (json) => json,
        body: {'login': 'а' * 32768, 'password': 'p'},
      ),
      throwsA(isA<ApiFailure>().having((e) => e.status, 'status', 413)),
    );
    expect(count, 0);
  });

  test('a slow API cannot leave the form in a permanent busy state', () async {
    final api = ApiClient(
      Uri.parse(endpoint),
      MockClient((request) => Completer<http.Response>().future),
      timeout: const Duration(milliseconds: 20),
    );
    await expectLater(
      api.request('GET', '/forms', (json) => json),
      throwsA(isA<ApiFailure>().having((e) => e.uncertain, 'uncertain', true)),
    );
  });

  test(
    'a broken session response never reaches a screen with unusable credentials',
    () async {
      for (final body in [
        {...sessionJson(), 'token': ''},
        {
          ...sessionJson(),
          'user': {'id': 'x', 'role': 'employee', 'store_id': storeId},
        },
      ]) {
        final api = ApiClient(
          Uri.parse(endpoint),
          MockClient((request) async => response(body, 201)),
        );
        await expectLater(
          api.request('POST', '/sessions', Session.fromJson),
          throwsA(isA<ApiFailure>().having((e) => e.code, 'code', 'invalid_response')),
        );
      }
    },
  );
}

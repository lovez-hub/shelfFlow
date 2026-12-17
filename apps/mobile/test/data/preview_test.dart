import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/data/session_repository.dart';
import 'package:shelfflow/domain/preview.dart';
import 'package:shelfflow/domain/form_schema.dart';

import '../support.dart';

const code = 'shelfflow:preview:1:dairy:$inspectionId';

void main() {
  test(
    'QR refuses URLs, trailing data, invalid UUIDs and unrecognized protocol versions',
    () {
      expect(PreviewAddress.parse(code).key, 'dairy');
      expect(PreviewAddress.parse(code.replaceFirst('dairy', 'produce')).id, inspectionId);
      for (final bad in [
        'https://x/$code',
        '$code?token=x',
        '${code}x',
        '$code\n',
        'shelfflow:preview:1:dairy:not-an-id',
        code.replaceFirst('dairy', '../sessions'),
        code.replaceFirst(':1:', ':2:'),
        code.replaceFirst('preview', 'inspect'),
        code.replaceFirst('-4abe', '-3abe'),
        code.replaceFirst('-8908', '-0908'),
        code.replaceFirst('-8908', '-f908'),
      ]) {
        expect(() => PreviewAddress.parse(bad), throwsFormatException);
      }
    },
  );

  for (final path in [
    'ok',
    'employee',
    'foreign',
    'wrongId',
    'wrongCategory',
    'unsupported',
    'expired',
    'logout failed',
  ]) {
    test('manager preview is ephemeral and revokes even after a failure ($path)', () async {
      final store = MemoryStore();
      final calls = <String>[];
      final client = MockClient((req) async {
        expect(req.url.host, '127.0.0.1');
        expect(req.followRedirects, isFalse);
        calls.add(req.method);
        if (req.method == 'POST') {
          expect(req.url.path, endsWith('/sessions'));
          expect(jsonDecode(req.body), {'login': 'manager', 'password': 'input'});
          return response(
            sessionJson(
              role: path == 'employee' ? 'employee' : 'manager',
              expiresAt: path == 'expired' ? DateTime.utc(2020) : null,
            ),
            201,
          );
        }
        expect(req.headers['authorization'], 'Bearer test-token');
        if (req.method == 'DELETE') {
          expect(req.url.path, endsWith('/sessions/current'));
          return path == 'logout failed'
              ? failure(503, 'unavailable')
              : http.Response('', 204);
        }
        expect(req.method, 'GET');
        expect(req.url.toString(), '$endpoint/forms/dairy/drafts/$inspectionId');
        if (path == 'foreign') return failure(404, 'not_found');
        return response({
          'form_key': path == 'wrongCategory' ? 'produce' : 'dairy',
          'draft_id': path == 'wrongId' ? employeeId : inspectionId,
          'base_version': 2,
          'schema': path == 'unsupported'
              ? {'schema_version': 2}
              : inspectionJson()['schema'],
        });
      });
      final repo = SessionRepository(ApiClient(Uri.parse(endpoint), client), store);
      final read = repo.preview(PreviewAddress.parse(code), 'manager', 'input');
      if (path == 'ok') {
        final result = await read;
        expect(result.schema.fields.length, 4);
        expect(result.baseVersion, 2);
      } else {
        await expectLater(
          read,
          throwsA(path == 'unsupported' ? isA<UnsupportedSchema>() : isA<ApiFailure>()),
        );
      }
      expect(calls, ['POST', if (path != 'employee' && path != 'expired') 'GET', 'DELETE']);
      expect(store.saved, isNull);
      expect(store.drafts, isEmpty);
    });
  }
}

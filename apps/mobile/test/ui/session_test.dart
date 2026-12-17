import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelfflow/data/api_client.dart';
import 'package:shelfflow/domain/inspection.dart';
import 'package:shelfflow/ui/session/session_view_model.dart';

import '../support.dart';

final class _FailingCleanup extends MemoryStore {
  bool locked = true;
  @override
  Future<void> clear() async {
    if (locked) throw PlatformException(code: 'locked');
    await super.clear();
  }
}

void main() {
  final uri = Uri.parse(endpoint);
  late MemoryStore store;
  late SessionViewModel model;
  late List<http.Request> calls;
  late Future<http.Response> Function(http.Request) handler;

  setUp(() {
    store = MemoryStore();
    calls = [];
    handler = (request) async => switch (request.method) {
      'POST' => response(sessionJson(), 201),
      'DELETE' => http.Response('', 204),
      _ => failure(401, 'unauthorized'),
    };
    model = SessionViewModel(
      uri,
      MockClient((request) async {
        calls.add(request);
        return handler(request);
      }),
      store,
    );
    addTearDown(model.dispose);
  });

  test('sign in stores the server session, logout deletes and revokes it', () async {
    await model.restore();
    await model.login('operator', 'test password');
    expect(store.saved?.toJson(), model.session!.toJson());
    expect(store.saved?.toJson(), isNot(contains('password')));
    expect(jsonDecode(calls.single.body), {'login': 'operator', 'password': 'test password'});
    expect(calls.single.headers, isNot(contains('authorization')));
    expect(calls.single.url.toString(), '$endpoint/sessions');
    await model.logout();
    expect(calls.last.url.toString(), '$endpoint/sessions/current');
    expect(calls.last.method, 'DELETE');
    expect(calls.last.headers['authorization'], 'Bearer test-token');
    expect(model.session, isNull);
    expect(store.saved, isNull);
  });

  test('manager token is revoked without being cached or used for journal access', () async {
    handler = (request) async => request.method == 'POST'
        ? response(sessionJson(role: 'manager'), 201)
        : http.Response('', 204);
    await model.login('manager', 'test');
    expect(model.session, isNull);
    expect(store.saved, isNull);
    expect(model.failure?.code, 'employee_only');
    expect(calls.map((request) => request.method), ['POST', 'DELETE']);
  });

  test('logout removes local session even if revocation times out', () async {
    store.saved = Session.fromJson(sessionJson());
    await model.restore();
    handler = (request) async => throw http.ClientException('offline');
    await model.logout();
    expect(model.session, isNull);
    expect(store.saved, isNull);
    expect(model.failure?.code, 'revoke_failed');
  });

  test('a failed revocation cannot hide an incomplete device logout', () async {
    final local = _FailingCleanup()..saved = Session.fromJson(sessionJson());
    var revocations = 0;
    final auth = SessionViewModel(
      uri,
      MockClient((req) async {
        expect(req.method, 'DELETE');
        revocations++;
        if (revocations == 1) throw http.ClientException('offline');
        return http.Response('', 204);
      }),
      local,
    );
    addTearDown(auth.dispose);
    await auth.restore();
    await auth.logout();
    expect(auth.failure?.code, 'cleanup_incomplete');
    expect(auth.session, isNull);
    expect(local.saved, isNotNull);
    local.locked = false;
    await auth.logout();
    expect(local.saved, isNull);
    expect(auth.failure, isNull);
    expect(revocations, 2);
  });

  test('a fresh process finishes a failed offline logout before restoring access', () async {
    final local = _FailingCleanup()..saved = Session.fromJson(sessionJson());
    var online = false;
    var revoked = 0;
    SessionViewModel create() {
      final result = SessionViewModel(
        uri,
        MockClient((req) async {
          expect(req.method, 'DELETE');
          if (!online) throw http.ClientException('offline');
          revoked++;
          return http.Response('', 204);
        }),
        local,
      );
      addTearDown(result.dispose);
      return result;
    }

    final first = create();
    await first.restore();
    final row = Inspection.fromJson(inspectionJson());
    await first.inspections!.drafts.save(row, {'quantity': 8});
    await first.logout();
    expect(first.failure?.code, 'cleanup_incomplete');
    final restarted = create();
    await restarted.restore();
    expect(restarted.session, isNull);
    expect(restarted.inspections, isNull);
    expect(restarted.cleanupNeeded, isTrue);
    online = true;
    local.locked = false;
    await restarted.logout();
    expect(revoked, 1);
    expect(restarted.cleanupNeeded, isFalse);
    expect(local.saved, isNull);
    expect(local.drafts, isEmpty);
    final finalLaunch = create();
    await finalLaunch.restore();
    expect(finalLaunch.session, isNull);
    expect(finalLaunch.failure, isNull);
  });

  test('a 401 revokes local access and never silently retries', () async {
    store.saved = Session.fromJson(sessionJson());
    await model.restore();
    await expectLater(model.inspections!.list(), throwsA(isA<ApiFailure>()));
    expect(model.session, isNull);
    expect(store.saved, isNull);
    expect(calls.length, 1);
  });

  test(
    'expired access keeps edits for the same employee but explicit logout erases them',
    () async {
      store.saved = Session.fromJson(sessionJson());
      await model.restore();
      final open = Inspection.fromJson(inspectionJson());
      final old = model.inspections!;
      await old.drafts.save(open, {'damaged': false});
      await expectLater(old.list(), throwsA(isA<ApiFailure>()));
      await Future<void>.delayed(Duration.zero);
      await expectLater(old.drafts.save(open, {}), throwsA(isA<ApiFailure>()));
      await model.login('operator', 'test');
      expect((await model.inspections!.drafts.read(open))?.answers, {'damaged': false});
      await model.logout();
      expect(store.drafts, isEmpty);
    },
  );

  test('expired tokens are erased before the first API call', () async {
    store.saved = Session.fromJson(sessionJson(expiresAt: DateTime.utc(2000)));
    await model.restore();
    expect(store.saved, isNull);
    expect(model.session, isNull);
    expect(calls, isEmpty);
  });

  test('release endpoints require HTTPS, debug HTTP is local only', () {
    expect(apiUri(endpoint, development: true), uri);
    expect(apiUri('http://10.0.2.2:8080/api/v1/', development: true)?.path, '/api/v1');
    expect(apiUri(endpoint, development: false), isNull);
    expect(apiUri('http://example.org/api/v1', development: true), isNull);
    expect(apiUri('https://user@example.org/api/v1', development: false), isNull);
    expect(apiUri('https://example.org/api/v1', development: false), isNotNull);
  });
}

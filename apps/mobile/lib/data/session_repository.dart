import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../domain/form_schema.dart';
import '../domain/inspection.dart';
import '../domain/preview.dart';
import 'api_client.dart';
import 'draft_store.dart';

abstract interface class SessionStore implements DraftStorage {
  Future<Session?> load();
  Future<void> save(Session session);
  Future<void> clear();
  Future<String?> pendingLogout();
  Future<void> setPendingLogout(String? scope);
}

final class SecureSessionStore implements SessionStore {
  SecureSessionStore(Uri base) : _key = 'shelfflow.session.$base';
  final String _key;
  static const _commits = MethodChannel('dev.shelfflow.employee/secure_storage');
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );

  // This marker must remain readable even when the secure store is locked.
  // It contains only the opaque draft namespace, never the session or answers.
  Future<File> _logoutFile() async {
    final directory = await getApplicationSupportDirectory();
    final endpoint = const Uuid().v5(Namespace.url.value, _key);
    return File('${directory.path}/shelfflow-logout-$endpoint');
  }

  @override
  Future<String?> pendingLogout() async {
    final file = await _logoutFile();
    try {
      final scope = await file.readAsString();
      if (!Uuid.isValidUUID(fromString: scope)) throw const ApiFailure('cleanup_incomplete');
      return scope;
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> setPendingLogout(String? scope) async {
    final file = await _logoutFile();
    if (scope == null) {
      if (await file.exists()) await file.delete();
    } else {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(scope, flush: true);
      await temp.rename(file.path);
    }
  }

  // Keep the native keychain service / Android key namespace separate per
  // account so listing drafts never needs to decrypt another employee's data.
  FlutterSecureStorage _drafts(String scope) => FlutterSecureStorage(
    iOptions: IOSOptions(
      accountName: 'shelfflow_drafts_$scope',
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
    aOptions: AndroidOptions(
      storageNamespace: 'shelfflow_drafts_$scope',
      resetOnError: false,
    ),
  );

  // Android's secure storage plugin uses apply(). Wait for the disk commit
  // before reporting a saved draft, sending a result or finishing logout.
  Future<void> _commit([String? scope]) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _commits.invokeMethod<void>(
        'commit',
        scope == null ? '' : 'shelfflow_drafts_$scope',
      );
    }
  }

  @override
  Future<Iterable<String>> draftIds(String scope) async =>
      (await _drafts(scope).readAll()).keys;
  @override
  Future<void> clearDrafts(String scope) async {
    // Explicit logout only. Do not decrypt each item to enumerate deletions.
    await _drafts(scope).deleteAll();
    await _commit(scope);
  }

  @override
  Future<String?> readDraft(String scope, String id) => _drafts(scope).read(key: id);
  @override
  Future<void> writeDraft(String scope, String id, String? value) async {
    final storage = _drafts(scope);
    if (value == null) {
      await storage.delete(key: id);
    } else {
      await storage.write(key: id, value: value);
    }
    await _commit(scope);
  }

  @override
  Future<Session?> load() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    try {
      return Session.fromJson(jsonDecode(raw) as Json);
    } on FormatException {
      await clear();
    } on TypeError {
      await clear();
    }
    return null;
  }

  @override
  Future<void> save(Session session) async {
    await _storage.write(key: _key, value: jsonEncode(session.toJson()));
    await _commit();
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _key);
    await _commit();
  }
}

final class SessionRepository {
  const SessionRepository(this._api, this._store);
  final ApiClient _api;
  final SessionStore _store;

  Future<T> _storage<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on PlatformException {
      throw const ApiFailure('storage');
    } on FileSystemException {
      throw const ApiFailure('storage');
    } on MissingPlatformDirectoryException {
      throw const ApiFailure('storage');
    }
  }

  Future<Session?> restore() async {
    final scope = await _storage(_store.pendingLogout);
    if (scope == null) return _storage(_store.load);
    Session? previous;
    try {
      previous = await _storage(_store.load);
    } on ApiFailure {
      throw const ApiFailure('cleanup_incomplete');
    }
    await _finishLogout(scope, previous);
    return null;
  }

  Future<void> logout(Session session, DraftStore drafts) async {
    try {
      await _storage(() => _store.setPendingLogout(drafts.scope));
    } on ApiFailure {
      // Still try both independent ways to terminate the session.
    }
    await _finishLogout(drafts.scope, session, drafts: drafts);
  }

  Future<void> _finishLogout(String scope, Session? session, {DraftStore? drafts}) async {
    var incomplete = false;
    try {
      await Future.wait([
        clear(),
        drafts?.close(clear: true) ?? _storage(() => _store.clearDrafts(scope)),
      ]);
      await _storage(() => _store.setPendingLogout(null));
    } on ApiFailure {
      incomplete = true;
    }
    if (session != null) {
      try {
        await revoke(session);
      } on ApiFailure {
        if (!incomplete) rethrow;
      }
    }
    if (incomplete) throw const ApiFailure('cleanup_incomplete');
  }

  Future<void> clear() => _storage(_store.clear);

  Future<Session> _authenticate(String login, String password) async {
    if (await _storage(_store.pendingLogout) != null) {
      throw const ApiFailure('cleanup_incomplete');
    }
    return _api.request(
      'POST',
      '/sessions',
      Session.fromJson,
      body: {'login': login, 'password': password},
    );
  }

  Future<PreviewDraft> preview(PreviewAddress address, String login, String password) async {
    final session = await _authenticate(login, password);
    try {
      if (session.role != 'manager') throw const ApiFailure('manager_only');
      if (!session.expiresAt.isAfter(DateTime.now())) throw const ApiFailure('expired');
      return await _api.request(
        'GET',
        '/forms/${address.key}/drafts/${address.id}',
        (json) => PreviewDraft.fromJson(json, address),
        session: session,
      );
    } finally {
      // The manager session is never installed or persisted on the device.
      await revoke(session);
    }
  }

  Future<Session> login(String login, String password) async {
    final session = await _authenticate(login, password);
    try {
      if (session.role != 'employee') throw const ApiFailure('employee_only');
      if (!session.expiresAt.isAfter(DateTime.now())) throw const ApiFailure('expired');
      await _storage(() => _store.save(session));
    } on ApiFailure {
      try {
        await revoke(session);
      } on ApiFailure {
        // Never install a rejected session, even when its revocation failed.
      }
      rethrow;
    }
    return session;
  }

  Future<void> revoke(Session session) async {
    try {
      await _api.request('DELETE', '/sessions/current', (_) {}, session: session);
    } on ApiFailure catch (error) {
      if (error.status != 401) throw const ApiFailure('revoke_failed');
    }
  }
}

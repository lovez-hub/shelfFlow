import 'dart:async';

import 'package:http/http.dart' as http;

import '../../data/api_client.dart';
import '../../data/draft_store.dart';
import '../../data/inspection_repository.dart';
import '../../data/session_repository.dart';
import '../../domain/inspection.dart';
import '../../domain/preview.dart';
import '../view_model.dart';

final class SessionViewModel extends ViewModel {
  SessionViewModel(Uri base, this._client, this._store) {
    _api = ApiClient(base, _client, onUnauthorized: _expire);
    _repository = SessionRepository(_api, _store);
  }

  final http.Client _client;
  final SessionStore _store;
  InspectionRepository? _inspections;
  late final ApiClient _api;
  late final SessionRepository _repository;
  Session? _session;
  Session? _unfinishedLogout;
  bool get cleanupNeeded =>
      _unfinishedLogout != null || failure?.code == 'cleanup_incomplete';
  Timer? _timer;
  bool restoring = true;

  Session? get session => _session;
  InspectionRepository? get inspections => _inspections;

  Future<PreviewDraft> preview(PreviewAddress address, String login, String password) async {
    if (_session != null || busy || cleanupNeeded) throw const ApiFailure('forbidden');
    return _repository.preview(address, login, password);
  }

  void _activate(Session session) {
    _session = session;
    _inspections = InspectionRepository(_api, session, _store);
    _timer = Timer(session.expiresAt.difference(DateTime.now()), () => _expire(session));
  }

  Future<void> restore() => run<void>(() async {
    try {
      final saved = await _repository.restore();
      if (saved == null) return;
      if (saved.role != 'employee' || !saved.expiresAt.isAfter(DateTime.now())) {
        await _repository.clear();
        throw const ApiFailure('expired');
      }
      _activate(saved);
    } finally {
      restoring = false;
    }
  });

  Future<void> login(String login, String password) => run<void>(() async {
    if (cleanupNeeded) throw const ApiFailure('cleanup_incomplete');
    _activate(await _repository.login(login, password));
  });

  void _expire(Session session) {
    if (identical(session, _session)) unawaited(_end(session, expired: true));
  }

  void checkExpiry() {
    final session = _session;
    if (session != null && !session.expiresAt.isAfter(DateTime.now())) _expire(session);
  }

  Future<void> logout() async {
    final session = _session ?? _unfinishedLogout;
    if (session != null) {
      await _end(session, expired: false);
    } else if (cleanupNeeded) {
      await restore();
    }
  }

  Future<void> _end(Session session, {required bool expired}) => run<void>(() async {
    _timer?.cancel();
    final drafts = _inspections?.drafts ?? DraftStore(_store, _api.base, session);
    _session = null;
    _inspections = null;
    notifyListeners();
    if (expired) {
      await Future.wait([_repository.clear(), drafts.close(clear: false)]);
      throw const ApiFailure('expired');
    }
    _unfinishedLogout = null;
    try {
      await _repository.logout(session, drafts);
    } on ApiFailure catch (error) {
      if (error.code == 'cleanup_incomplete') _unfinishedLogout = session;
      rethrow;
    }
  });

  @override
  void dispose() {
    _timer?.cancel();
    _client.close();
    super.dispose();
  }
}

import 'package:flutter/foundation.dart' show mapEquals;

import '../domain/form_schema.dart';
import '../domain/inspection.dart';
import 'api_client.dart';
import 'draft_store.dart';

final class InspectionRepository {
  InspectionRepository(this._api, this._session, DraftStorage storage)
    : drafts = DraftStore(storage, _api.base, _session);
  final DraftStore drafts;
  final ApiClient _api;
  final Session _session;

  Future<void>? _syncing;
  OfflineStore get _offline => drafts.offline;

  void _checkSession() {
    if (!_session.expiresAt.isAfter(DateTime.now()) || drafts.closed) {
      throw const ApiFailure('expired');
    }
  }

  Future<void> cacheForms() async {
    _checkSession();
    final forms = await _api.request(
      'GET',
      '/offline/forms',
      OfflineForm.parse,
      session: _session,
    );
    await _offline.cache(forms);
  }

  Future<Inspection> create(
    StartCommand command, {
    bool offline = false,
    bool reconcile = false,
    int? version,
  }) async {
    _checkSession();
    if (!reconcile) {
      final local = await _offline.begin(command, offline: offline, version: version);
      if (local != null) return local;
    } else {
      final existing = (await _offline.entries())
          .where((entry) => entry.command.id == command.id)
          .firstOrNull;
      if (existing == null ||
          existing.inspection != null ||
          !mapEquals(existing.command.toJson(), command.toJson())) {
        throw const ApiFailure('local_line');
      }
    }
    final Inspection row;
    try {
      row = await start(command, reconcile: reconcile);
    } on ApiFailure catch (error) {
      if (!error.uncertain && error.status != 401 && error.status != 403) {
        await _offline.forget(command.id);
      }
      rethrow;
    }
    await _offline.pin(row);
    return row;
  }

  Future<Inspection> open(String id) async {
    _checkSession();
    final row = await read(id);
    await _offline.pin(row);
    return row;
  }

  Future<void> sync({Set<String>? only}) {
    final ids = only == null ? null : Set<String>.unmodifiable(only);
    final current = _syncing;
    final next = current == null ? _sync(ids) : current.then((_) => _sync(ids));
    _syncing = next;
    return next.whenComplete(() {
      if (identical(_syncing, next)) _syncing = null;
    });
  }

  Future<void> _sync(Set<String>? only) async {
    _checkSession();
    await for (final entry in _offline.waiting(only: only)) {
      _checkSession();
      final row = entry.inspection!;
      final answers = entry.draft!.answers;
      try {
        final saved = entry.grant == null
            ? await finish(row, answers, reconcile: true)
            : await _upload(entry, answers);
        if (!mapEquals(saved.result?.answers, answers)) {
          await _offline.settle(
            entry,
            rejection: 'result_locked',
            conflict: entry.grant == null ? saved : null,
          );
          continue;
        }
      } on ApiFailure catch (error) {
        if (error.status == 401 || error.code == 'expired' || error.code == 'draft_storage') {
          rethrow;
        }
        if (error.uncertain && !const [403, 404, 409].contains(error.status)) rethrow;
        if (!const [400, 403, 404, 409, 413, 422].contains(error.status)) rethrow;
        await _offline.settle(entry, rejection: error.code);
        continue;
      } on UnsupportedSchema {
        throw const ApiFailure('unsupported_schema');
      }
      await _offline.settle(entry);
    }
  }

  Future<Inspection> _upload(LocalEntry entry, Json answers) {
    final command = entry.command;
    final id = command.id;
    final version = entry.inspection!.summary.version;
    return _api.request(
      'PUT',
      '/inspections/$id/offline',
      (json) {
        final saved = _decode(json, id);
        final row = saved.summary;
        if (!row.completed ||
            row.formKey != command.formKey ||
            row.delivery != command.delivery ||
            row.line != command.line ||
            row.version != version) {
          throw const FormatException();
        }
        return saved;
      },
      session: _session,
      body: {
        ...command.toJson(),
        'version': version,
        'grant': entry.grant,
        'answers': answers,
      },
    );
  }

  Future<List<Category>> forms() => _api.request('GET', '/forms', (json) {
    final items = (json['items']! as List<Object?>).cast<Json>();
    return items.map(Category.fromJson).where((category) => category.version > 0).toList();
  }, session: _session);

  Future<InspectionPage> list({String? cursor, String? status, String? delivery}) =>
      _api.request(
        'GET',
        '/inspections',
        (json) {
          final items = (json['items']! as List<Object?>)
              .cast<Json>()
              .map(InspectionSummary.fromJson)
              .toList();
          for (final item in items) {
            _verifyOwner(item);
          }
          return (items: items, nextCursor: json['next_cursor'] as String?);
        },
        session: _session,
        query: {'cursor': ?cursor, 'status': ?status, 'delivery_ref': ?delivery},
      );

  void _verifyOwner(InspectionSummary summary) {
    if (summary.employeeId != _session.userId || _session.role != 'employee') {
      throw const ApiFailure('forbidden', status: 403);
    }
  }

  Inspection _decode(Json json, String id) {
    final inspection = Inspection.fromJson(json);
    _verifyOwner(inspection.summary);
    if (inspection.summary.id != id) throw const FormatException();
    return inspection;
  }

  Future<Inspection> read(String id) =>
      _api.request('GET', '/inspections/$id', (json) => _decode(json, id), session: _session);

  Future<Inspection> start(StartCommand command, {bool reconcile = false}) async {
    final id = command.id;
    final body = command.toJson();
    final inspection = await _put(
      id,
      () => _api.request(
        'PUT',
        '/inspections/$id',
        (json) => _decode(json, id),
        session: _session,
        body: body,
      ),
      reconcile: reconcile,
    );
    final summary = inspection.summary;
    if (summary.formKey != command.formKey ||
        summary.delivery != command.delivery ||
        summary.line != command.line) {
      throw const ApiFailure('id_conflict', status: 409);
    }
    return inspection;
  }

  Future<Inspection> finish(Inspection inspection, Json answers, {bool reconcile = false}) {
    _verifyOwner(inspection.summary);
    final id = inspection.summary.id;
    final body = {'answers': Map<String, Object?>.unmodifiable(answers)};
    return _put(
      id,
      () => _api.request(
        'PUT',
        '/inspections/$id/result',
        inspection.completedWith,
        session: _session,
        body: body,
      ),
      reconcile: reconcile,
      completing: inspection.summary,
    );
  }

  // The first PUT may have committed even if the client never received its response.
  // Never create another UUID or rebuild the payload from editable controls.
  Future<Inspection> _put(
    String id,
    Future<Inspection> Function() write, {
    required bool reconcile,
    InspectionSummary? completing,
  }) async {
    Future<Inspection> currentRow({bool locked = false}) async {
      try {
        final current = await read(id);
        if (completing == null) return current;
        final row = current.summary;
        if (row.version != completing.version ||
            row.formKey != completing.formKey ||
            row.delivery != completing.delivery ||
            row.line != completing.line ||
            row.startedAt != completing.startedAt) {
          throw const ApiFailure('id_conflict', status: 409);
        }
        if (locked && current.result == null) throw const ApiFailure('invalid_response');
        return current;
      } on ApiFailure catch (error) {
        // A failed status GET is never a rejection of the original PUT.
        throw ApiFailure(error.code, status: error.status, duringReconciliation: true);
      } on UnsupportedSchema {
        throw const ApiFailure('unsupported_schema', duringReconciliation: true);
      }
    }

    if (!reconcile) {
      try {
        return await write();
      } on ApiFailure catch (error) {
        if (error.code == 'result_locked') return currentRow(locked: true);
        if (!error.uncertain) rethrow;
      }
    }

    try {
      final current = await currentRow();
      if (completing == null || current.result != null) return current;
    } on ApiFailure catch (error) {
      // A reservation can be replayed only after a trusted absence response.
      // Result replays always require a matching, open inspection.
      if (completing != null || error.status != 404 || error.code != 'not_found') {
        rethrow;
      }
    }

    try {
      return await write();
    } on ApiFailure catch (error) {
      if (error.code == 'result_locked') return currentRow(locked: true);
      rethrow;
    }
  }
}

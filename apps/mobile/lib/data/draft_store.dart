import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../domain/form_schema.dart';
import '../domain/inspection.dart';
import 'api_client.dart';

part 'offline_store.dart';

abstract interface class DraftStorage {
  Future<Iterable<String>> draftIds(String scope);
  Future<void> clearDrafts(String scope);
  Future<String?> readDraft(String scope, String id);
  Future<void> writeDraft(String scope, String id, String? value);
}

final class InspectionDraft {
  InspectionDraft(Json answers, {required this.pending})
    : answers = Map.unmodifiable(answers);
  final Json answers;
  final bool pending;

  factory InspectionDraft.fromJson(Json json, String scope, Inspection inspection) {
    final row = inspection.summary;
    final answers = json['answers']! as Json;
    final pending = json['pending']! as bool;
    if (json['format'] != 1 ||
        json['scope'] != scope ||
        json['inspection_id'] != row.id ||
        json['version'] != row.version ||
        json['form_key'] != row.formKey ||
        json['delivery_ref'] != row.delivery ||
        json['line_no'] != row.line ||
        json['started_at'] != row.startedAt.toUtc().toIso8601String()) {
      throw const FormatException();
    }

    // Editing permits incomplete numbers, missing values and out-of-range input.
    // Once sent, the exact payload must still pass all pinned form rules.
    if (pending) {
      if (inspection.schema.validate(answers).isNotEmpty) throw const FormatException();
    } else {
      final visible = {
        for (final field in inspection.schema.visible(answers)) field.id: field,
      };
      for (final entry in answers.entries) {
        final valid = switch ((visible[entry.key]?.type, entry.value)) {
          (FieldType.number, int() || String()) ||
          (FieldType.text, String()) ||
          (FieldType.checkbox, bool()) => true,
          (FieldType.date, String date) => validDate(date),
          _ => false,
        };
        if (!valid) throw const FormatException();
      }
    }
    return InspectionDraft(answers, pending: pending);
  }

  Json toJson(String scope, InspectionSummary row) => {
    'format': 1,
    'scope': scope,
    'inspection_id': row.id,
    'version': row.version,
    'form_key': row.formKey,
    'delivery_ref': row.delivery,
    'line_no': row.line,
    'started_at': row.startedAt.toUtc().toIso8601String(),
    'pending': pending,
    'answers': answers,
  };
}

// A single queue per signed-in employee orders edits, submission and cleanup.
// The namespace is stable across sign-ins, without putting the session token in a draft.
final class DraftStore {
  DraftStore(this._storage, Uri base, Session session)
    : _employee = session.userId,
      _scope = const Uuid().v5(
        Namespace.url.value,
        jsonEncode([base.toString(), session.storeId, session.userId]),
      ) {
    if (session.role != 'employee') throw const ApiFailure('forbidden');
  }

  final DraftStorage _storage;
  final String _employee;
  final String _scope;
  String get scope => _scope;
  late final offline = OfflineStore._(this);
  Future<void> _tail = Future.value();
  bool _closed = false;
  bool get closed => _closed;

  String _key(Inspection row) {
    if (row.summary.employeeId != _employee) throw const ApiFailure('forbidden');
    return row.summary.id;
  }

  Future<T> _ordered<T>(Future<T> Function() action) {
    if (_closed) return Future.error(const ApiFailure('expired'));
    final result = _tail.then((_) async {
      try {
        return await action();
      } on FormatException {
        throw const ApiFailure('invalid_draft');
      } on TypeError {
        throw const ApiFailure('invalid_draft');
      } on UnsupportedSchema {
        throw const ApiFailure('invalid_draft');
      } on PlatformException {
        throw const ApiFailure('draft_storage');
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Set<String>> ids() => _ordered(
    () async =>
        (await _storage.draftIds(_scope)).where((key) => !key.startsWith('@')).toSet(),
  );

  Future<InspectionDraft?> _read(Inspection row) async {
    final raw = await _storage.readDraft(_scope, _key(row));
    if (raw == null) return null;
    return InspectionDraft.fromJson(jsonDecode(raw) as Json, _scope, row);
  }

  Future<InspectionDraft?> read(Inspection row) => _ordered(() => _read(row));

  Future<void> save(Inspection row, Json answers, {bool pending = false}) {
    if (!pending && answers.isEmpty) return remove(row);
    final draft = InspectionDraft(answers, pending: pending);
    return _ordered(
      () => _storage.writeDraft(
        _scope,
        _key(row),
        jsonEncode(draft.toJson(_scope, row.summary)),
      ),
    );
  }

  Future<void> remove(Inspection row) =>
      _ordered(() => _storage.writeDraft(_scope, _key(row), null));

  Future<void> close({required bool clear}) {
    final done = _ordered(() async {
      if (clear) await _storage.clearDrafts(_scope);
    });
    _closed = true;
    return done;
  }
}

part of 'draft_store.dart';

bool _validGrant(String grant) => RegExp(r'^[0-9a-f]{64}$').hasMatch(grant);

final class OfflineForm {
  const OfflineForm._(this.key, this.version, this.schema, this.grant);
  final String key;
  final int version;
  final FormSchema schema;
  final String grant;

  factory OfflineForm.fromJson(Json json) {
    final key = json['form_key']! as String;
    final version = json['version']! as int;
    final grant = json['grant']! as String;
    if (!validFormKey(key) || version < 1 || !_validGrant(grant)) {
      throw const FormatException();
    }
    return OfflineForm._(key, version, FormSchema.fromJson(json['schema']! as Json), grant);
  }

  Category get category => Category.cached(key, schema.title, version);

  Json toJson() => {
    'form_key': key,
    'version': version,
    'schema': schema.toJson(),
    'grant': grant,
  };

  static List<OfflineForm> parse(Json json) {
    final items = (json['items']! as List<Object?>)
        .cast<Json>()
        .map(OfflineForm.fromJson)
        .toList();
    if (items.map((item) => item.key).toSet().length != items.length) {
      throw const FormatException();
    }
    return List.unmodifiable(items);
  }
}

// A missing snapshot means the original reservation still needs confirmation.
// A grant distinguishes a new offline row from an existing server reservation.
final class LocalEntry {
  const LocalEntry._(this.command, this.inspection, this.grant, this.rejection, this.draft);
  final StartCommand command;
  final Inspection? inspection;
  final String? grant;
  final String? rejection;
  final InspectionDraft? draft;
  bool get pending => draft?.pending ?? false;
  bool get waiting => pending && rejection == null;
  bool get localOnly => grant != null || inspection == null || pending || rejection != null;

  Json toJson() => {
    'id': command.id,
    'command': command.toJson(),
    if (inspection case final row?) ...{
      'schema': row.schema.toJson(),
      'version': row.summary.version,
      'started_at': row.summary.startedAt.toUtc().toIso8601String(),
      if (row.result case final saved?)
        'accepted': {
          'inspection_id': row.summary.id,
          'version': row.summary.version,
          'completed_at': saved.completedAt.toUtc().toIso8601String(),
          'answers': saved.answers,
        },
    },
    'grant': ?grant,
    'rejection': ?rejection,
  };
}

typedef DamagedLine = ({String id, StartCommand? command});

final class LocalIndex {
  LocalIndex(List<LocalEntry> items, List<DamagedLine> problems)
    : entries = List.unmodifiable(items),
      damaged = List.unmodifiable(problems);

  final List<LocalEntry> entries;
  final List<DamagedLine> damaged;
  bool get unreadable => damaged.isNotEmpty;
}

// Metadata and the original draft keys use the same serialized storage boundary.
// The pending draft is the commit point. Metadata on its own can never send answers.
final class OfflineStore {
  OfflineStore._(this._owner);
  final DraftStore _owner;
  static const _catalog = '@catalog';
  static const _prefix = '@line:';
  DraftStorage get _storage => _owner._storage;
  String get _scope => _owner.scope;

  Future<Json?> _read(String key) async {
    final raw = await _storage.readDraft(_scope, key);
    if (raw == null) return null;
    final json = jsonDecode(raw) as Json;
    if (json['format'] != 1 || json['scope'] != _scope || json['key'] != key) {
      throw const FormatException();
    }
    return json;
  }

  Future<void> _write(String key, Json body) => _storage.writeDraft(
    _scope,
    key,
    jsonEncode({...body, 'format': 1, 'scope': _scope, 'key': key}),
  );

  Future<void> cache(List<OfflineForm> forms) => _owner._ordered(
    () => _write(_catalog, {'items': forms.map((form) => form.toJson()).toList()}),
  );

  Future<List<OfflineForm>> forms() => _owner._ordered(_forms);

  Future<List<OfflineForm>> _forms() async {
    final index = await _read(_catalog);
    return index == null ? const <OfflineForm>[] : OfflineForm.parse(index);
  }

  // Duplicate checks need only immutable reservation details. Never infer a
  // free line from a damaged form, and fail closed if its identity is lost.
  StartCommand _command(String key, Json data) {
    final id = data['id']! as String;
    if (key != '$_prefix$id') throw const FormatException();
    return StartCommand.restore(id, data['command']! as Json);
  }

  Future<LocalEntry> _decode(StartCommand cmd, Json data) async {
    final grant = data['grant'] as String?;
    final rejection = data['rejection'] as String?;
    final schema = data['schema'] as Json?;
    final accepted = data['accepted'] as Json?;
    if (accepted != null && (grant != null || rejection != 'result_locked')) {
      throw const FormatException();
    }
    if (schema == null) {
      if (grant != null || rejection != null) throw const FormatException();
      return LocalEntry._(cmd, null, null, null, null);
    }
    if (grant != null && !_validGrant(grant)) throw const FormatException();
    final open = Inspection.local(
      cmd,
      _owner._employee,
      data['version']! as int,
      FormSchema.fromJson(schema),
      DateTime.parse(data['started_at']! as String).toUtc(),
    );
    final inspection = accepted == null ? open : open.completedWith(accepted);
    final draft = await _owner._read(inspection);
    if (rejection != null && (draft == null || (accepted == null && !draft.pending))) {
      throw const FormatException();
    }
    return LocalEntry._(cmd, inspection, grant, rejection, draft);
  }

  Future<LocalIndex> scan() => _owner._ordered(_scan);

  Future<LocalIndex> _scan() async {
    final entries = <LocalEntry>[];
    final damaged = <DamagedLine>[];
    for (final key in await _storage.draftIds(_scope)) {
      if (!key.startsWith(_prefix)) continue;
      StartCommand? command;
      try {
        final data = (await _read(key))!;
        command = _command(key, data);
        entries.add(await _decode(command, data));
      } on Object catch (error) {
        if (error is! FormatException && error is! TypeError && error is! UnsupportedSchema) {
          rethrow;
        }
        damaged.add((id: key.substring(_prefix.length), command: command));
      }
    }
    return LocalIndex(entries, damaged);
  }

  Future<List<LocalEntry>> entries() async => (await scan()).entries;

  Future<LocalEntry?> _pending(String id) async {
    final key = '$_prefix$id';
    final data = await _read(key);
    if (data == null) return null;
    final entry = await _decode(_command(key, data), data);
    return entry.waiting ? entry : null;
  }

  Stream<LocalEntry> waiting({Set<String>? only}) async* {
    for (final id in await _owner.ids()) {
      if (!validCommandId(id) || (only != null && !only.contains(id))) continue;
      try {
        final entry = await _owner._ordered(() => _pending(id));
        if (entry != null) yield entry;
      } on ApiFailure catch (error) {
        if (error.code != 'invalid_draft') rethrow;
      }
    }
  }

  Future<Inspection?> begin(StartCommand cmd, {bool offline = false, int? version}) =>
      _owner._ordered(() async {
        // Keep the duplicate check and the initial write in one critical section.
        for (final key in await _storage.draftIds(_scope)) {
          if (!key.startsWith(_prefix)) continue;
          final existing = _command(key, (await _read(key))!);
          if (existing.id == cmd.id ||
              (existing.delivery == cmd.delivery && existing.line == cmd.line)) {
            throw const ApiFailure('local_line');
          }
        }
        Inspection? inspection;
        String? grant;
        if (offline) {
          final form = (await _forms()).where((form) => form.key == cmd.formKey).firstOrNull;
          if (form == null || (version != null && version != form.version)) {
            throw const ApiFailure('no_cached_form');
          }
          inspection = Inspection.local(
            cmd,
            _owner._employee,
            form.version,
            form.schema,
            DateTime.now().toUtc(),
          );
          grant = form.grant;
        }
        await _write(
          '$_prefix${cmd.id}',
          LocalEntry._(cmd, inspection, grant, null, null).toJson(),
        );
        return inspection;
      });

  Future<void> pin(Inspection row) => _owner._ordered(() async {
    final key = '$_prefix${_owner._key(row)}';
    // A completed GET can still conflict with an unsent local draft.
    // Keep the index intact until the view has compared both sets of answers.
    if (row.result != null) return;
    final entry = LocalEntry._(StartCommand.fromRow(row.summary), row, null, null, null);
    await _write(key, entry.toJson());
  });

  // Both versions belong to one employee and the same confirmed reservation.
  // Keep the original draft separate so a failed metadata write cannot erase it.
  Future<void> keepConflict(Inspection saved) => _owner._ordered(() => _keepConflict(saved));

  Future<void> _keepConflict(Inspection saved) async {
    if (saved.result == null) throw const FormatException();
    final key = '$_prefix${_owner._key(saved)}';
    final entry = LocalEntry._(
      StartCommand.fromRow(saved.summary),
      saved,
      null,
      'result_locked',
      null,
    );
    await _write(key, entry.toJson());
  }

  Future<void> settle(LocalEntry sent, {String? rejection, Inspection? conflict}) =>
      _owner._ordered(() async {
        final key = '$_prefix${sent.command.id}';
        final current = await _pending(sent.command.id);
        if (current == null ||
            current.grant != sent.grant ||
            current.inspection?.summary.startedAt != sent.inspection?.summary.startedAt ||
            current.inspection?.summary.version != sent.inspection?.summary.version ||
            !mapEquals(current.command.toJson(), sent.command.toJson()) ||
            !mapEquals(current.draft?.answers, sent.draft?.answers)) {
          return;
        }
        if (conflict != null) return _keepConflict(conflict);
        if (rejection != null) {
          return _write(key, {...current.toJson(), 'rejection': rejection});
        }
        await _erase(current.command.id);
      });

  Future<void> forgetDamaged(String id) => _owner._ordered(() async {
    // The row may have been repaired while the confirmation was visible.
    final index = await _scan();
    if (!index.damaged.any((row) => row.id == id)) return;
    if (validCommandId(id)) return _erase(id);
    // A corrupt suffix is never a trusted key for an associated answer.
    await _storage.writeDraft(_scope, '$_prefix$id', null);
  });

  Future<void> forget(String id) => _owner._ordered(() => _erase(id));

  Future<void> _erase(String id) async {
    if (!validCommandId(id)) throw const FormatException();
    // If interrupted, a leftover draft is inert until the server row is opened again.
    await _storage.writeDraft(_scope, '$_prefix$id', null);
    await _storage.writeDraft(_scope, id, null);
  }
}

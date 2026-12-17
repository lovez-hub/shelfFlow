import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/api_client.dart';
import '../../data/draft_store.dart';
import '../../data/inspection_repository.dart';
import '../../domain/answer_input.dart';
import '../../domain/form_schema.dart';
import '../../domain/gs1.dart';
import '../../domain/inspection.dart';
import '../view_model.dart';

final class InspectionViewModel extends ViewModel {
  InspectionViewModel(
    this._repository,
    this._inspection, {
    this.local = false,
    this.removable = false,
    this.rejection,
  });

  final bool local;
  final bool removable;
  final String? rejection;
  bool get queued => local && uncertain;
  bool get canRemove => differentResult || rejection != null || (removable && !uncertain);

  final InspectionRepository _repository;
  Inspection _inspection;
  Json _answers = const {};
  Map<String, String> _errors = const {};
  Json? _pending;
  Json? _phoneAnswers;
  InspectionDraft? _offer;
  int _revision = 0;
  bool _saving = false;
  bool _restoring = false;
  bool _blocked = false;
  bool _resumed = false;
  ApiFailure? _draftFailure;
  int? _latestVersion;

  bool get offering => _offer != null;
  bool get saving => _saving;
  bool get restoring => _restoring;
  bool get blocked => _blocked;
  bool get resumed => _resumed;
  int? get latestVersion => _latestVersion;
  ApiFailure? get draftFailure => _draftFailure;

  Inspection get inspection => _inspection;
  bool get completed => inspection.result != null;
  bool get differentResult => _phoneAnswers != null;
  Json? get phoneAnswers => _phoneAnswers;
  bool get uncertain => _pending != null;
  bool get locked => completed || busy || uncertain || offering || blocked;
  bool get hasUnsavedChanges =>
      !completed &&
      !queued &&
      (_answers.isNotEmpty || uncertain || saving || (!blocked && _draftFailure != null));
  Json get answers => inspection.result?.answers ?? _pending ?? _answers;
  Iterable<Field> get visible => inspection.schema.visible(answers);
  String? error(Field field) => _errors['/answers/${field.id}'];
  Field? get firstInvalid => visible.where((field) => error(field) != null).firstOrNull;

  // The pinned row comes from the authenticated journal or this account's secure cache.
  Future<void> restore() => run<void>(() async {
    _restoring = true;
    _blocked = false;
    _draftFailure = null;
    try {
      final draft = await _repository.drafts.read(inspection);
      if (completed) {
        await _compareCompleted(draft?.answers);
        return;
      }
      if (draft == null) return;
      if (draft.pending) {
        _pending = _answers = draft.answers;
      } else {
        _offer = draft;
        if (!local) unawaited(_loadLatestVersion());
      }
    } on ApiFailure catch (error) {
      _blocked = !completed;
      _draftFailure = error;
    } finally {
      _restoring = false;
    }
  });

  Future<void> _compareCompleted(Json? localAnswers) async {
    if (localAnswers != null && !mapEquals(inspection.result!.answers, localAnswers)) {
      _phoneAnswers = localAnswers;
      if (rejection != 'result_locked') {
        await _repository.drafts.offline.keepConflict(inspection);
      }
    } else {
      _phoneAnswers = null;
      await _repository.drafts.offline.forget(inspection.summary.id);
    }
  }

  Future<void> _loadLatestVersion() async {
    try {
      final forms = await _repository.forms();
      _latestVersion = forms
          .where((c) => c.key == inspection.summary.formKey)
          .firstOrNull
          ?.version;
      notifyListeners();
    } on ApiFailure {
      // Access to the pinned row does not depend on the latest category index.
    }
  }

  void resume() {
    if (busy || !offering) return;
    _answers = _offer!.answers;
    _offer = null;
    _resumed = true;
    notifyListeners();
  }

  Future<void> discard() => run<void>(() async {
    try {
      await _repository.drafts.remove(inspection);
      _draftFailure = null;
      _offer = null;
      _blocked = false;
    } on ApiFailure catch (error) {
      _draftFailure = error;
    }
  });

  Future<bool> removeLocal() async {
    if (!canRemove || busy) return false;
    return await run(() async {
          await _repository.drafts.offline.forget(inspection.summary.id);
          return true;
        }) ??
        false;
  }

  Future<void> saveChanges() async {
    if (locked) return;
    await _saveEdits();
  }

  Future<void> _saveEdits() async {
    final revision = ++_revision;
    _saving = true;
    notifyListeners();
    try {
      await _repository.drafts.save(inspection, _answers);
      if (revision == _revision) _draftFailure = null;
    } on ApiFailure catch (error) {
      if (revision == _revision) _draftFailure = error;
    } finally {
      if (revision == _revision) {
        _saving = false;
        notifyListeners();
      }
    }
  }

  int _scanRevision = 0;
  int get scanRevision => _scanRevision;

  void applyLabel(Gs1Label label) {
    if (locked) return;
    final patch = label.valuesFor(inspection.schema, _answers);
    if (patch.isEmpty) return;
    _scanRevision++;
    _update(applyFields(_answers, _errors, patch));
  }

  void change(Field field, Object? value) {
    if (locked || !field.visibleIn(_answers)) return;
    _update(editAnswer(inspection.schema, _answers, _errors, field, value));
  }

  void _update(AnswerEdit next) {
    _resumed = false;
    _answers = next.answers;
    _errors = next.errors;
    clearFailure();
    unawaited(saveChanges());
  }

  Future<void> submit() async {
    if (busy || completed || blocked || offering || queued) return;
    final retry = uncertain;
    final payload = _pending ?? cleanAnswers(_answers);
    _errors = inspection.schema.validate(payload);
    if (_errors.isNotEmpty) {
      notifyListeners();
      return;
    }
    await run<void>(() async {
      if (!retry) {
        try {
          await _repository.drafts.save(inspection, payload, pending: true);
          _draftFailure = null;
          _pending = Map.unmodifiable(payload);
        } on ApiFailure catch (error) {
          _draftFailure = error;
          return;
        }
      }
      if (local) return;
      try {
        _inspection = await _repository.finish(_inspection, payload, reconcile: retry);
      } on ApiFailure catch (error) {
        if (!error.uncertain && error.status != 401) {
          _pending = null;
          _errors = error.fields;
          await _saveEdits();
        }
        rethrow;
      }
      _pending = null;
      try {
        await _compareCompleted(payload);
      } on ApiFailure catch (error) {
        _draftFailure = error;
      }
    });
  }
}

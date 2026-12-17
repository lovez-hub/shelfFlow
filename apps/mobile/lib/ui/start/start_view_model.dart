import '../../data/api_client.dart';
import '../../data/inspection_repository.dart';
import '../../domain/inspection.dart';
import '../view_model.dart';

final class StartViewModel extends ViewModel {
  StartViewModel(this._repository, {this._offline = false});
  bool _offline;
  bool get offline => _offline;
  List<Category> _cached = const [];
  bool get canSwitch => _cached.isNotEmpty;
  final InspectionRepository _repository;

  List<Category> _forms = const [];
  Category? _category;
  StartCommand? _pending;

  List<Category> get forms => _forms;
  Category? get category => _category;
  bool get uncertain => _pending != null;
  bool get locked => busy || uncertain;

  Future<void> load() => run<void>(() async {
    try {
      _cached = (await _repository.drafts.offline.forms())
          .map((form) => form.category)
          .toList();
    } on ApiFailure {
      _cached = const [];
    }
    if (!_offline || _cached.isEmpty) {
      try {
        _forms = List.unmodifiable(await _repository.forms());
        _offline = false;
      } on ApiFailure catch (error) {
        if (_cached.isEmpty || (error.code != 'network' && (error.status ?? 0) < 500)) {
          rethrow;
        }
        _offline = true;
      }
    }
    if (_offline) _forms = _cached;
    _category = _forms.length == 1 ? _forms.single : null;
  });

  Future<void> setOffline(bool value) async {
    if (locked) return;
    _offline = value;
    _category = null;
    _forms = const [];
    await load();
  }

  void select(Category form) {
    if (locked) return;
    _category = form;
    clearFailure();
    notifyListeners();
  }

  Future<Inspection?> start(String delivery, int line) async {
    if (busy || _category == null) return null;
    final retry = uncertain;
    final command = _pending ??= StartCommand(_category!.key, delivery, line);
    final inspection = await run(
      () => _repository.create(
        command,
        reconcile: retry,
        offline: _offline,
        version: _category!.version,
      ),
    );
    if (failure?.uncertain != true) {
      _pending = null;
      notifyListeners();
    }
    return inspection;
  }
}

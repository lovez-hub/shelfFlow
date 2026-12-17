import '../../data/api_client.dart';
import '../../data/draft_store.dart';
import '../../data/inspection_repository.dart';
import '../../domain/form_schema.dart';
import '../../domain/inspection.dart';
import '../view_model.dart';

final class JournalViewModel extends ViewModel {
  JournalViewModel(this.repository);
  final InspectionRepository repository;

  List<InspectionSummary> _items = const [];
  String? _nextCursor;
  String? _status;
  String? _delivery;
  String? _loadingId;
  bool _checkingReservation = false;
  Set<String> _drafts = const {};
  List<LocalEntry> _entries = const [];
  List<DamagedLine> _damaged = const [];
  bool _draftsUnavailable = false;
  bool _disconnected = false;
  bool _hasForms = false;
  bool _cacheFailed = false;

  bool hasDraft(String id) => _drafts.contains(id);
  bool get draftsUnavailable => _draftsUnavailable;
  List<DamagedLine> get damaged => _damaged;
  bool get missingIdentity => _damaged.any((line) => line.command == null);
  bool get warnOnLogout =>
      _draftsUnavailable ||
      _damaged.isNotEmpty ||
      _drafts.isNotEmpty ||
      _entries.any((entry) => entry.localOnly);
  bool get disconnected => _disconnected;
  bool get hasForms => _hasForms;
  bool get cacheFailed => _cacheFailed;
  bool get waiting => _entries.any((entry) => entry.waiting);

  List<LocalEntry> get local => [
    for (final entry in _entries)
      if ((entry.localOnly || _disconnected) &&
          (_status == null ||
              (_status == 'completed') == (entry.inspection?.result != null)) &&
          (_delivery == null || entry.command.delivery == _delivery))
        entry,
  ];

  List<InspectionSummary> get items => _items;
  bool get hasMore => _nextCursor != null;
  String? get status => _status;
  String? get delivery => _delivery;
  String? get loadingId => _loadingId;
  bool get reservationUnconfirmed => _checkingReservation && failure?.uncertain == true;

  Future<void> filter({String? status, String? delivery}) async {
    if (busy) return;
    _status = status;
    _delivery = delivery;
    _items = const [];
    _nextCursor = null;
    await refresh();
  }

  Future<void> _readLocal() async {
    try {
      _drafts = await repository.drafts.ids();
      final index = await repository.drafts.offline.scan();
      _entries = index.entries;
      _draftsUnavailable = false;
      _damaged = index.damaged;
      _hasForms = (await repository.drafts.offline.forms()).isNotEmpty;
    } on ApiFailure {
      _draftsUnavailable = true;
    }
  }

  Future<void> forgetDamaged(String id) async {
    final removed = await run(() async {
      await repository.drafts.offline.forgetDamaged(id);
      return true;
    });
    if (removed == true) await refresh();
  }

  Future<void>? _foreground;

  // A form can still be editing or awaiting its own PUT. Only retry work
  // already listed in the queue before navigation, excluding the visible row.
  Future<void> retryWhileEditing(String? editingId) =>
      _foreground ??= _retryWhileEditing(editingId).whenComplete(() => _foreground = null);

  Future<void> _retryWhileEditing(String? editingId) async {
    final ids = {
      for (final entry in _entries)
        if (entry.waiting && entry.command.id != editingId) entry.command.id,
    };
    if (ids.isEmpty) return;
    try {
      await repository.sync(only: ids);
      final remaining = (await repository.drafts.offline.entries()).where(
        (entry) => ids.contains(entry.command.id),
      );
      _entries = [
        ..._entries.where((entry) => !ids.contains(entry.command.id)),
        ...remaining,
      ];
    } on ApiFailure {
      // The visible journal reloads the durable queue on return.
    }
  }

  Future<void> refresh({bool more = false}) => run<void>(() async {
    _checkingReservation = false;
    await _foreground;
    if (!more) {
      await _readLocal();
      notifyListeners();
    }
    try {
      if (!more && waiting) {
        try {
          await repository.sync();
        } finally {
          await _readLocal();
        }
      }
      final page = await repository.list(
        cursor: more ? _nextCursor : null,
        status: _status,
        delivery: _delivery,
      );
      _disconnected = false;
      _nextCursor = page.nextCursor;
      final queued = _entries.where((e) => e.localOnly).map((e) => e.command.id).toSet();
      _items = List.unmodifiable([
        if (more) ..._items,
        ...page.items.where((item) => !queued.contains(item.id)),
      ]);
    } on ApiFailure catch (error) {
      if (error.code == 'network' || (error.status ?? 0) >= 500) {
        _disconnected = true;
        _items = const [];
        _nextCursor = null;
      }
      rethrow;
    }
    if (!more) {
      try {
        await repository.cacheForms();
        _hasForms = (await repository.drafts.offline.forms()).isNotEmpty;
        _cacheFailed = false;
      } on ApiFailure catch (error) {
        if (error.status == 401 || error.status == 403) rethrow;
        _cacheFailed = true;
      } on UnsupportedSchema {
        _cacheFailed = true;
      }
    }
  });

  Future<Inspection?> open(String id, {StartCommand? reservation}) async {
    if (busy) return null;
    _loadingId = id;
    _checkingReservation = reservation != null;
    try {
      final row = await run(
        () => reservation == null
            ? repository.open(id)
            : repository.create(reservation, reconcile: true),
      );
      if (reservation != null && row == null) await _readLocal();
      return row;
    } finally {
      _loadingId = null;
      notifyListeners();
    }
  }
}

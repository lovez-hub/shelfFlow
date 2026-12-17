import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/draft_store.dart';
import '../../data/inspection_repository.dart';
import '../../domain/form_schema.dart';
import '../../domain/inspection.dart';
import '../components.dart';
import '../inspection/inspection_view.dart';
import '../session/session_view_model.dart';
import '../start/start_view.dart';
import 'journal_view_model.dart';

class JournalView extends StatelessWidget {
  const JournalView({super.key, required this.repository});
  final InspectionRepository repository;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => JournalViewModel(repository)..refresh(),
    child: const _Journal(),
  );
}

class _Journal extends StatefulWidget {
  const _Journal();
  @override
  State<_Journal> createState() => _JournalState();
}

class _JournalState extends State<_Journal> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  bool _searching = false;
  bool _invalid = false;

  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  bool _active = true;
  String? _editingId;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _active = state == AppLifecycleState.resumed;
        if (_active) _reconnect();
      },
    );
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _reconnect());
  }

  void _reconnect() {
    if (!mounted || !_active) return;
    final vm = context.read<JournalViewModel>();
    if (vm.busy) return;
    if (ModalRoute.of(context)?.isCurrent == true) {
      if (vm.waiting || vm.disconnected) unawaited(vm.refresh());
    } else if (vm.waiting) {
      unawaited(vm.retryWhileEditing(_editingId));
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _open([String? id, LocalEntry? entry]) async {
    final vm = context.read<JournalViewModel>();
    final navigator = Navigator.of(context);
    OpenedInspection? opened;
    if (id == null) {
      opened = await navigator.push<OpenedInspection>(
        MaterialPageRoute(
          builder: (_) => StartView(repository: vm.repository, offline: vm.disconnected),
        ),
      );
    } else if (entry?.inspection case final row?) {
      opened = (row: row, local: true, removable: entry!.grant != null);
    } else {
      final result = await vm.open(id, reservation: entry?.command);
      if (result != null) opened = (row: result, local: false, removable: false);
    }
    if (!mounted) return;
    if (opened == null) {
      if (vm.failure != null && _scroll.hasClients) _scroll.jumpTo(0);
      if (id == null) await vm.refresh();
      return;
    }
    final target = opened;
    _editingId = target.row.summary.id;
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => InspectionView(
          repository: vm.repository,
          inspection: target.row,
          local: target.local,
          removable: target.removable,
          rejection: entry?.rejection,
        ),
      ),
    );
    _editingId = null;
    if (mounted) await vm.refresh();
  }

  Future<void> _logout() async {
    final auth = context.read<SessionViewModel>();
    final vm = context.read<JournalViewModel>();
    if (vm.warnOnLogout || vm.busy || vm.failure != null) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Выйти из аккаунта?'),
          content: const Text(
            'При выходе удалятся черновики и вся очередь на этом телефоне. Подтверждённые результаты останутся в журнале.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Остаться'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Выйти'),
            ),
          ],
        ),
      );
      if (!mounted || confirm != true || auth.session == null) return;
    }
    await auth.logout();
  }

  void _applySearch() {
    final vm = context.read<JournalViewModel>();
    final value = _search.text.trim().toUpperCase();
    setState(() => _invalid = value.isNotEmpty && !validDelivery(value));
    if (_invalid) return;
    FocusScope.of(context).unfocus();
    vm.filter(delivery: value.isEmpty ? null : value, status: vm.status);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<JournalViewModel>();
    final auth = context.read<SessionViewModel>();
    final local = vm.local;
    return Scaffold(
      appBar: AppBar(
        title: const Brand(),
        actions: [
          if (MediaQuery.textScalerOf(context).scale(16) < 21 &&
              MediaQuery.sizeOf(context).width > 340)
            Text(
              auth.session?.userId.substring(0, 8) ?? '',
              style: context.typography.labelMedium,
            ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Синхронизировать',
            onPressed: vm.busy ? null : vm.refresh,
            icon: const Icon(Icons.sync_rounded),
          ),
          IconButton(
            key: const ValueKey('logout'),
            tooltip: context.strings.signOut,
            icon: const Icon(Icons.logout_rounded),
            onPressed: _logout,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Pane(
          child: Column(
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: vm.refresh,
                  child: CustomScrollView(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      context.strings.journal,
                                      style: MediaQuery.textScalerOf(context).scale(16) > 23
                                          ? context.typography.headlineSmall
                                          : context.typography.headlineLarge,
                                    ),
                                  ),
                                  IconButton.filledTonal(
                                    tooltip: _searching
                                        ? 'Закрыть поиск'
                                        : 'Найти по поставке',
                                    onPressed: vm.busy
                                        ? null
                                        : () {
                                            setState(() => _searching = !_searching);
                                            if (!_searching) {
                                              _search.clear();
                                              _applySearch();
                                            }
                                          },
                                    icon: Icon(
                                      _searching ? Icons.close_rounded : Icons.search_rounded,
                                    ),
                                  ),
                                ],
                              ),
                              if (_searching) ...[
                                const SizedBox(height: 12),
                                TextField(
                                  autofocus: true,
                                  controller: _search,
                                  textCapitalization: TextCapitalization.characters,
                                  autocorrect: false,
                                  textInputAction: TextInputAction.search,
                                  decoration: InputDecoration(
                                    hintText: 'Номер поставки',
                                    errorText: _invalid
                                        ? 'Введите 1–32 знака A–Z, 0–9 или дефис.'
                                        : null,
                                    suffixIcon: IconButton(
                                      tooltip: 'Найти',
                                      onPressed: vm.busy ? null : _applySearch,
                                      icon: const Icon(Icons.arrow_forward_rounded),
                                    ),
                                  ),
                                  onSubmitted: (_) => _applySearch(),
                                ),
                              ],
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 7,
                                runSpacing: 4,
                                children: [
                                  for (final (status, label) in [
                                    (null, 'Все'),
                                    ('in_progress', context.strings.inProgress),
                                    ('completed', 'Завершены'),
                                  ])
                                    ChoiceChip(
                                      label: Text(label),
                                      selected: vm.status == status,
                                      showCheckmark: false,
                                      backgroundColor: Colors.white,
                                      selectedColor: ink,
                                      side: BorderSide(
                                        color: vm.status == status ? ink : line,
                                      ),
                                      shape: const StadiumBorder(),
                                      labelStyle: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: vm.status == status ? Colors.white : ink,
                                      ),
                                      onSelected: vm.busy
                                          ? null
                                          : (_) => vm.filter(
                                              status: status,
                                              delivery: vm.delivery,
                                            ),
                                    ),
                                ],
                              ),
                              if (vm.disconnected || vm.hasForms || vm.cacheFailed) ...[
                                const SizedBox(height: 12),
                                DraftLabel(
                                  vm.disconnected
                                      ? (vm.hasForms
                                            ? 'Без сети · формы на телефоне'
                                            : 'Без сети · нет сохранённых форм')
                                      : vm.cacheFailed
                                      ? 'Формы не обновлены'
                                      : 'Доступно без сети',
                                  icon: vm.disconnected
                                      ? Icons.cloud_off_outlined
                                      : vm.cacheFailed
                                      ? Icons.sync_problem_rounded
                                      : Icons.offline_pin_outlined,
                                ),
                              ],
                              for (final damaged in vm.damaged)
                                _DamagedCopy(
                                  key: ValueKey('damaged:${damaged.id}'),
                                  record: damaged,
                                ),
                              if (vm.draftsUnavailable) ...[
                                const SizedBox(height: 12),
                                Notice(
                                  'Не удалось проверить черновики на телефоне.',
                                  onRetry: vm.refresh,
                                ),
                              ],
                              if (vm.reservationUnconfirmed) ...[
                                const SizedBox(height: 12),
                                const Notice(
                                  'Не удалось проверить бронь. Когда связь восстановится, нажмите на строку ещё раз.',
                                ),
                              ] else if (vm.failure case final failure?
                                  when !vm.disconnected ||
                                      failure.code == 'draft_storage') ...[
                                const SizedBox(height: 12),
                                Notice(failureMessage(failure), onRetry: vm.refresh),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (vm.busy && vm.loadingId == null)
                        const SliverToBoxAdapter(child: LinearProgressIndicator()),
                      if (local.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          sliver: SliverList.builder(
                            itemCount: local.length,
                            itemBuilder: (_, index) {
                              final entry = local[index];
                              return _LocalLine(
                                key: ValueKey('local:${entry.command.id}'),
                                entry: entry,
                                onTap: vm.busy ? null : () => _open(entry.command.id, entry),
                              );
                            },
                          ),
                        ),
                      if (vm.disconnected && local.isEmpty && !vm.busy && !vm.missingIdentity)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              vm.hasForms
                                  ? 'Можно начать новую проверку. Чтобы увидеть весь журнал, подключитесь к сети.'
                                  : 'Подключитесь к сети и синхронизируйте журнал, чтобы сохранить формы на телефоне.',
                            ),
                          ),
                        ),
                      if (vm.items.isEmpty &&
                          local.isEmpty &&
                          vm.damaged.isEmpty &&
                          !vm.busy &&
                          vm.failure == null)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _EmptyJournal(
                            filtered: vm.delivery != null || vm.status != null,
                          ),
                        ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: SliverList.builder(
                          itemCount: vm.items.length,
                          itemBuilder: (_, index) {
                            final item = vm.items[index];
                            return _JournalEntry(
                              key: ValueKey(item.id),
                              item: item,
                              hasDraft: vm.hasDraft(item.id),
                              loading: vm.loadingId == item.id,
                              onTap: vm.busy ? null : () => _open(item.id),
                            );
                          },
                        ),
                      ),
                      if (vm.hasMore)
                        SliverToBoxAdapter(
                          child: TextButton(
                            onPressed: vm.busy ? null : () => vm.refresh(more: true),
                            child: const Text('Показать ещё'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (MediaQuery.viewInsetsOf(context).bottom == 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                  child: ActionButton(
                    context.strings.newInspection,
                    icon: Icons.add_rounded,
                    onPressed: vm.busy || vm.missingIdentity ? null : _open,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DamagedCopy extends StatelessWidget {
  const _DamagedCopy({super.key, required this.record});
  final DamagedLine record;

  String get label => switch (record.command) {
    final line? => '${line.delivery}, строка ${line.line}',
    null =>
      validCommandId(record.id) ? 'Копия ${record.id.substring(0, 8)}' : 'Копия на телефоне',
  };

  Future<void> _confirm(BuildContext context, JournalViewModel vm) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Удалить повреждённую копию?'),
        content: Text(
          '$label. Локальные ответы и данные отправки будут потеряны. Сверьте строку с менеджером. Серверная запись сохранится, если она уже создана.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Остаться'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (remove == true && context.mounted) await vm.forgetDamaged(record.id);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<JournalViewModel>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Notice(
          record.command == null
              ? '$label. Реквизиты повреждены. Нельзя начать новую проверку, пока есть риск повторной брони.'
              : '$label. Копия на телефоне повреждена. Сверьте данные с менеджером перед удалением.',
        ),
        if (validCommandId(record.id))
          TextButton(
            onPressed: vm.busy ? null : () => _confirm(context, vm),
            child: const Text('Удалить копию'),
          ),
      ],
    );
  }
}

class _LocalLine extends StatelessWidget {
  const _LocalLine({super.key, required this.entry, required this.onTap});
  final LocalEntry entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cmd = entry.command;
    final label = switch (entry.rejection) {
      'line_exists' || 'result_locked' => 'Строка занята',
      'invalid_grant' => 'Обновите форму',
      String() => 'Проверить отказ',
      null when entry.inspection == null => 'Проверить бронь',
      null when entry.waiting => 'Ожидает отправки',
      null when entry.grant != null => 'Черновик без сети',
      _ => 'Продолжить без сети',
    };
    final icon = entry.rejection != null
        ? Icons.warning_amber_rounded
        : entry.waiting
        ? Icons.cloud_upload_outlined
        : Icons.phone_iphone_rounded;
    final version = entry.inspection?.summary.version;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: entry.rejection == null ? const Color(0xffe6f4f0) : const Color(0xffffede7),
        borderRadius: sheetRadius,
        child: Semantics(
          button: true,
          enabled: onTap != null,
          child: InkWell(
            onTap: onTap,
            borderRadius: sheetRadius,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(cmd.delivery, style: context.typography.headlineSmall),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: muted),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      'Строка ${cmd.line}',
                      if (version != null) 'Версия $version',
                    ].join('  ·  '),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(icon, size: 20, color: entry.rejection == null ? teal : warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          style: context.typography.labelLarge!.copyWith(
                            color: entry.rejection == null ? teal : warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _JournalEntry extends StatelessWidget {
  const _JournalEntry({
    super.key,
    required this.item,
    required this.hasDraft,
    required this.loading,
    required this.onTap,
  });
  final InspectionSummary item;
  final bool hasDraft;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: sheetRadius,
        side: BorderSide(color: line),
      ),
      child: Semantics(
        button: true,
        enabled: onTap != null,
        child: InkWell(
          borderRadius: sheetRadius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(item.delivery, style: context.typography.headlineSmall),
                    ),
                    if (loading)
                      const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      const Icon(Icons.chevron_right_rounded, color: muted),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Строка ${item.line}  ·  ${item.formKey == 'dairy' ? 'Молочная продукция' : 'Овощи'}',
                ),
                if (hasDraft) ...[
                  const SizedBox(height: 8),
                  DraftLabel(item.completed ? 'Сверить с телефоном' : 'Черновик на телефоне'),
                ],
                const SizedBox(height: 12),
                const Divider(height: 1, color: line),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 8,
                  spacing: 8,
                  children: [
                    StatusLabel(completed: item.completed),
                    Text(localTime(item.startedAt), style: context.typography.labelMedium),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _EmptyJournal extends StatelessWidget {
  const _EmptyJournal({required this.filtered});
  final bool filtered;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(26),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(color: lime, shape: BoxShape.circle),
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Icon(Icons.inventory_2_outlined, size: 36, color: ink),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            filtered ? 'Ничего не найдено' : 'Пока нет проверок',
            style: context.typography.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            filtered
                ? 'Измените номер поставки или статус.'
                : 'Начните с первой строки накладной.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

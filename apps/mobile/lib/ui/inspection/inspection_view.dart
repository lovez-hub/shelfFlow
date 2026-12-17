import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/inspection_repository.dart';
import '../../domain/form_schema.dart';
import '../../domain/inspection.dart';
import '../components.dart';
import '../scan/label_action.dart';
import 'field_input.dart';
import 'inspection_view_model.dart';

class InspectionView extends StatelessWidget {
  const InspectionView({
    super.key,
    required this.repository,
    required this.inspection,
    this.local = false,
    this.removable = false,
    this.rejection,
  });
  final bool local;
  final bool removable;
  final String? rejection;
  final InspectionRepository repository;
  final Inspection inspection;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => InspectionViewModel(
      repository,
      inspection,
      local: local,
      removable: removable,
      rejection: rejection,
    )..restore(),
    child: const _InspectionForm(),
  );
}

class _InspectionForm extends StatefulWidget {
  const _InspectionForm();

  @override
  State<_InspectionForm> createState() => _InspectionFormState();
}

class _InspectionFormState extends State<_InspectionForm> {
  final _scroll = ScrollController();
  final _nodes = <String, FocusNode>{};
  final _targets = <String, GlobalKey>{};

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final vm = context.read<InspectionViewModel>();
    FocusScope.of(context).unfocus();
    await vm.submit();
    if (!mounted) return;
    if (vm.queued) {
      Navigator.pop(context);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final field = vm.firstInvalid;
      if (field == null) {
        if (vm.completed && _scroll.hasClients) _scroll.jumpTo(0);
        return;
      }
      _nodes[field.id]?.requestFocus();
      final target = _targets[field.id]?.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: .18,
          duration: const Duration(milliseconds: 220),
        );
      }
    });
  }

  Future<void> _removeLocal(InspectionViewModel vm) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Удалить копию с телефона?'),
        content: const Text(
          'Эти ответы будут потеряны. Записи в серверном журнале сохранятся.',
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
    if (confirmed == true && mounted && await vm.removeLocal() && mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _leave(bool popped, Object? result) async {
    final vm = context.read<InspectionViewModel>();
    if (popped || vm.busy || vm.saving) return;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Вернуться к списку?'),
        content: Text(
          vm.draftFailure == null
              ? 'Ответы сохранятся на телефоне. Вы сможете продолжить с этой строки.'
              : 'Последние изменения не сохранились на телефоне. Если уйти сейчас, их можно потерять.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Остаться'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Вернуться'),
          ),
        ],
      ),
    );
    if (mounted && leave == true) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<InspectionViewModel>();
    final inspection = vm.inspection;
    return PopScope(
      canPop: !vm.busy && !vm.hasUnsavedChanges,
      onPopInvokedWithResult: _leave,
      child: Scaffold(
        appBar: AppBar(
          actions: [
            if (vm.local && !vm.completed)
              Text(
                vm.queued ? 'На телефоне' : 'Без сети',
                style: context.typography.titleMedium,
              )
            else
              StatusLabel(completed: vm.completed),
            const SizedBox(width: 20),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Pane(
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (vm.uncertain && !vm.busy)
                    _PendingLabel(inspection.summary)
                  else
                    _InspectionLabel(inspection),
                  const SizedBox(height: 24),
                  if (vm.restoring)
                    const LinearProgressIndicator()
                  else if (vm.offering || vm.blocked)
                    _Recovery(vm)
                  else ...[
                    if (vm.queued) ...[
                      if (vm.rejection != null)
                        Notice(switch (vm.rejection) {
                          'line_exists' => 'Строка уже занята. Ваши ответы остались на телефоне. Сверьте строку с менеджером.',
                          'result_locked' => 'На сервере уже есть другой результат. Сверьте свои ответы с менеджером.',
                          'invalid_grant' => 'Сервер отклонил старую форму. Сверьте ответы с менеджером и обновите формы в журнале.',
                          'invalid_answers' || 'payload_too_large' => 'Сервер отклонил ответы. Покажите их менеджеру перед новой проверкой.',
                          _ => 'Сервер отклонил отправку. Сверьте строку и права доступа с менеджером.',
                        })
                      else
                        const DraftLabel(
                          'Ожидает отправки',
                          icon: Icons.cloud_upload_outlined,
                        ),
                      const SizedBox(height: 18),
                    ],
                    if (vm.differentResult) ...[
                      const Notice(
                        'Эта проверка уже завершена с другими ответами. Сверьте обе копии с менеджером.',
                      ),
                      const SizedBox(height: 18),
                    ],
                    Text(inspection.schema.title, style: context.typography.headlineSmall),
                    const SizedBox(height: 8),
                    if (vm.differentResult) ...[
                      Text('Результат на сервере', style: context.typography.titleMedium),
                      const SizedBox(height: 4),
                    ],
                    if (inspection.result case final saved?)
                      Text('Сохранено ${localTime(saved.completedAt)}')
                    else if (vm.queued)
                      const Text('Копия ответов на этом телефоне.')
                    else if (vm.uncertain && !vm.busy)
                      const Text('Отправленные ответы сохранены на телефоне.')
                    else
                      const Text('Звёздочкой отмечены обязательные поля.'),
                    const SizedBox(height: 22),
                    if (!vm.locked)
                      LabelAction(
                        schema: inspection.schema,
                        answers: vm.answers,
                        apply: vm.applyLabel,
                      ),
                    for (final field in vm.visible)
                      if (vm.completed || (vm.uncertain && !vm.busy))
                        _ReadOnlyAnswer(
                          key: ValueKey(field.id),
                          field: field,
                          value: vm.answers[field.id],
                        )
                      else
                        FieldInput(
                          key: _targets.putIfAbsent(field.id, () => GlobalKey()),
                          node: _nodes.putIfAbsent(
                            field.id,
                            () => FocusNode(debugLabel: field.id),
                          ),
                          field: field,
                          value: vm.answers[field.id],
                          scanRevision: vm.scanRevision,
                          enabled: !vm.locked,
                          error: vm.error(field),
                          onChanged: (value) => vm.change(field, value),
                        ),
                    if (vm.phoneAnswers case final copy?) ...[
                      const SizedBox(height: 12),
                      Text('Ответы на телефоне', style: context.typography.titleMedium),
                      const SizedBox(height: 16),
                      for (final field in inspection.schema.visible(copy))
                        _ReadOnlyAnswer(
                          key: ValueKey('local:${field.id}'),
                          field: field,
                          value: copy[field.id],
                        ),
                    ],
                    if (vm.draftFailure != null) ...[
                      if (vm.completed && vm.draftFailure?.code == 'invalid_draft') ...[
                        const Notice(
                          'Результат сохранён в журнале. Копия на телефоне повреждена или относится к другой версии. Сравнить ответы не удалось.',
                        ),
                        TextButton(
                          onPressed: vm.busy
                              ? null
                              : () => _Recovery.confirmDiscard(context, vm),
                          child: const Text('Удалить черновик'),
                        ),
                      ] else
                        Notice(
                          vm.completed
                              ? 'Результат сохранён в журнале. Не удалось завершить сверку с копией на телефоне.'
                              : 'Черновик не сохранился. Разблокируйте телефон и повторите сохранение перед отправкой.',
                          onRetry: vm.busy
                              ? null
                              : vm.completed
                              ? vm.restore
                              : vm.saveChanges,
                        ),
                      const SizedBox(height: 16),
                    ] else if (!vm.completed &&
                        !vm.uncertain &&
                        (vm.saving || vm.answers.isNotEmpty)) ...[
                      DraftLabel(
                        vm.saving
                            ? 'Сохраняем на телефоне…'
                            : vm.resumed
                            ? 'Восстановлено из черновика'
                            : 'Черновик на телефоне',
                        icon: vm.resumed
                            ? Icons.lock_outline_rounded
                            : Icons.phone_iphone_rounded,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (vm.uncertain && !vm.busy && !vm.local) ...[
                      Notice(
                        [
                          'Сохранение не подтверждено.',
                          if (vm.failure case final failure?
                              when failure.duringReconciliation &&
                                  (failure.status ?? 500) < 500)
                            failureMessage(failure),
                          'Повторим отправку, только если в журнале нет результата.',
                        ].join(' '),
                      ),
                      const SizedBox(height: 16),
                    ] else if (vm.failure case final failure?) ...[
                      Notice(failureMessage(failure)),
                      const SizedBox(height: 16),
                    ],
                    if (vm.completed || vm.queued) ...[
                      const SizedBox(height: 22),
                      ActionButton(
                        'К списку проверок',
                        onPressed: () => Navigator.pop(context),
                      ),
                    ] else
                      ActionButton(
                        vm.local
                            ? 'В очередь'
                            : vm.uncertain && !vm.busy
                            ? 'Проверить статус'
                            : context.strings.submit,
                        buttonKey: const ValueKey('submit'),
                        onPressed: _submit,
                        busy: vm.busy,
                        icon: vm.local
                            ? Icons.cloud_upload_outlined
                            : vm.uncertain
                            ? Icons.refresh_rounded
                            : Icons.check_rounded,
                      ),
                    if (vm.canRemove)
                      TextButton(
                        onPressed: vm.busy || vm.saving ? null : () => _removeLocal(vm),
                        child: const Text('Удалить с телефона'),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Recovery extends StatelessWidget {
  const _Recovery(this.vm);
  final InspectionViewModel vm;

  static Future<void> confirmDiscard(BuildContext context, InspectionViewModel vm) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Удалить черновик?'),
        content: Text(
          vm.completed
              ? 'Копия на телефоне будет удалена. Результат в журнале сохранится.'
              : vm.local
              ? 'Ответы будут удалены. Вы сможете заполнить форму заново.'
              : 'Ответы с телефона будут удалены. Эта строка останется за вами.',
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
    if (context.mounted && confirmed == true) await vm.discard();
  }

  @override
  Widget build(BuildContext context) {
    final invalid = vm.draftFailure?.code == 'invalid_draft';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (vm.offering) ...[
          Text('Продолжить проверку?', style: context.typography.headlineSmall),
          const SizedBox(height: 8),
          const Text('На телефоне сохранились ответы для этой строки.'),
          const SizedBox(height: 20),
          DecoratedBox(
            decoration: const BoxDecoration(color: Colors.white, borderRadius: sheetRadius),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Version('Черновик', vm.inspection.summary.version),
                  if (vm.latestVersion case final version?) ...[
                    const Divider(height: 26, color: line),
                    _Version('Новые строки', version),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          const DraftLabel('Сотрудник подтверждён', icon: Icons.lock_outline_rounded),
          const SizedBox(height: 6),
          Text(
            vm.local
                ? 'Работаем с сохранённой версией. Сервер проверит строку при отправке.'
                : 'Журнал проверен. Результата ещё нет.',
          ),
          const SizedBox(height: 24),
          ActionButton('Вернуться к ответам', onPressed: vm.resume, busy: vm.busy),
        ],
        if (vm.draftFailure != null) ...[
          Notice(
            invalid
                ? 'Черновик повреждён или относится к другой версии. Удалите его, чтобы заполнить строку заново.'
                : 'Не удалось открыть хранилище. Разблокируйте телефон и повторите попытку.',
            onRetry: vm.blocked && !invalid ? vm.restore : null,
          ),
        ],
        if (vm.offering || invalid)
          TextButton(
            onPressed: vm.busy ? null : () => confirmDiscard(context, vm),
            child: const Text('Удалить черновик'),
          ),
      ],
    );
  }
}

class _Version extends StatelessWidget {
  const _Version(this.label, this.version);
  final String label;
  final int version;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 4,
    children: [
      Text(label),
      Text('Версия $version', style: context.typography.titleMedium),
    ],
  );
}

class _PendingLabel extends StatelessWidget {
  const _PendingLabel(this.item);
  final InspectionSummary item;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(color: ink, borderRadius: sheetRadius),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 18),
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Text(
            '${item.delivery} · Строка ${item.line}',
            style: context.typography.titleMedium!.copyWith(color: Colors.white),
          ),
          Text(
            'Версия ${item.version}',
            style: context.typography.titleMedium!.copyWith(color: lime),
          ),
        ],
      ),
    ),
  );
}

class _InspectionLabel extends StatelessWidget {
  const _InspectionLabel(this.inspection);
  final Inspection inspection;

  @override
  Widget build(BuildContext context) {
    final item = inspection.summary;
    return DecoratedBox(
      decoration: const BoxDecoration(color: ink, borderRadius: sheetRadius),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'ПОСТАВКА',
                    style: context.typography.labelMedium!.copyWith(
                      color: lime,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.3,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const CustomPaint(size: Size(56, 20), painter: _Barcode()),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              item.delivery,
              style: context.typography.headlineLarge!.copyWith(color: Colors.white),
            ),
            const SizedBox(height: 15),
            Wrap(
              runSpacing: 8,
              spacing: 12,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  'Строка ${item.line}',
                  style: context.typography.titleMedium!.copyWith(color: Colors.white),
                ),
                Text(
                  'Версия ${item.version}',
                  style: context.typography.titleMedium!.copyWith(color: lime),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Barcode extends CustomPainter {
  const _Barcode();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = lime;
    double x = 0;
    for (final width in <double>[2, 1, 4, 1, 2, 3, 1, 1, 4, 3, 1, 3, 2, 1]) {
      canvas.drawRect(Rect.fromLTWH(x, 0, width, size.height), paint);
      x += width + 2;
    }
  }

  @override
  bool shouldRepaint(_Barcode oldDelegate) => false;
}

class _ReadOnlyAnswer extends StatelessWidget {
  const _ReadOnlyAnswer({super.key, required this.field, required this.value});
  final Field field;
  final Object? value;

  @override
  Widget build(BuildContext context) {
    final display = switch (value) {
      null => 'Без ответа',
      bool answer => answer ? 'Да' : 'Нет',
      String date when field.type == FieldType.date => localDate(date),
      _ => value.toString(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(field.label),
        const SizedBox(height: 4),
        Text(display, style: context.typography.titleMedium),
        const Divider(height: 28, color: line),
      ],
    );
  }
}

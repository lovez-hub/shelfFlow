import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/inspection_repository.dart';
import '../../domain/form_schema.dart';
import '../../domain/inspection.dart';
import '../components.dart';
import 'start_view_model.dart';

typedef OpenedInspection = ({Inspection row, bool local, bool removable});

class StartView extends StatelessWidget {
  const StartView({super.key, required this.repository, this.offline = false});
  final InspectionRepository repository;
  final bool offline;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => StartViewModel(repository, offline: offline)..load(),
    child: const _StartForm(),
  );
}

class _StartForm extends StatefulWidget {
  const _StartForm();

  @override
  State<_StartForm> createState() => _StartFormState();
}

class _StartFormState extends State<_StartForm> {
  final _delivery = TextEditingController();
  final _line = TextEditingController();
  final _deliveryFocus = FocusNode();
  final _lineFocus = FocusNode();
  bool _checked = false;

  String get delivery => _delivery.text.trim().toUpperCase();
  int? get lineNo => parseLine(_line.text.trim());

  @override
  void dispose() {
    _delivery.dispose();
    _line.dispose();
    _deliveryFocus.dispose();
    _lineFocus.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final vm = context.read<StartViewModel>();
    if (!vm.uncertain) {
      setState(() => _checked = true);
      if (!validDelivery(delivery)) return _deliveryFocus.requestFocus();
      if (lineNo == null) return _lineFocus.requestFocus();
      FocusScope.of(context).unfocus();
      if (vm.category == null) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Проверьте реквизиты'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Поставка $delivery', style: context.typography.titleMedium),
              Text('Строка $lineNo', style: context.typography.titleMedium),
              Text(vm.category!.title, style: context.typography.titleMedium),
              if (vm.category!.formTitle case final title?) Text(title),
              const SizedBox(height: 16),
              Text(
                vm.offline
                    ? 'Версия ${vm.category!.version} сохранена на телефоне. Сервер проверит, свободна ли строка, при отправке.'
                    : 'После начала проверки изменить строку и категорию нельзя.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Изменить'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Начать проверку'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    final result = await vm.start(delivery, lineNo!);
    if (mounted && result != null) {
      Navigator.pop<OpenedInspection>(context, (
        row: result,
        local: vm.offline,
        removable: vm.offline,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<StartViewModel>();
    return PopScope(
      canPop: !vm.busy || vm.forms.isEmpty,
      child: Scaffold(
        appBar: AppBar(),
        body: SafeArea(
          top: false,
          child: Pane(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.strings.newInspection,
                    style: context.typography.headlineLarge,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Укажите данные из накладной. Каждую строку можно проверить один раз.',
                  ),
                  if (vm.canSwitch) ...[
                    const SizedBox(height: 12),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Начать без сети'),
                      subtitle: vm.offline
                          ? const Text('Строка не бронируется до отправки.')
                          : null,
                      value: vm.offline,
                      onChanged: vm.locked ? null : vm.setOffline,
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (vm.forms.isEmpty)
                    if (vm.busy)
                      const Center(child: CircularProgressIndicator())
                    else
                      Notice(
                        vm.failure == null
                            ? 'Менеджер ещё не опубликовал формы для приёмки.'
                            : failureMessage(vm.failure!),
                        onRetry: vm.load,
                      )
                  else ...[
                    LabeledInput(
                      label: 'Номер поставки',
                      child: TextField(
                        key: const ValueKey('delivery'),
                        controller: _delivery,
                        enabled: !vm.locked,
                        focusNode: _deliveryFocus,
                        textInputAction: TextInputAction.next,
                        autocorrect: false,
                        enableSuggestions: false,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (_) {
                          if (_checked) setState(() {});
                        },
                        decoration: InputDecoration(
                          hintText: 'Например, SF-204',
                          helperText: 'До 32 знаков. Латиница, цифры и дефис.',
                          errorText: _checked && !validDelivery(delivery)
                              ? 'Введите 1–32 знака A–Z, 0–9 или дефис.'
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    LabeledInput(
                      label: 'Номер строки',
                      child: TextField(
                        key: const ValueKey('line'),
                        controller: _line,
                        focusNode: _lineFocus,
                        enabled: !vm.locked,
                        keyboardType: TextInputType.number,
                        onChanged: (_) {
                          if (_checked) setState(() {});
                        },
                        decoration: InputDecoration(
                          hintText: 'От 1 до 9999',
                          errorText: _checked && lineNo == null
                              ? 'Введите целое число от 1 до 9999.'
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text('Категория', style: context.typography.titleMedium),
                    const SizedBox(height: 10),
                    for (final form in vm.forms)
                      _CategoryTile(
                        key: ValueKey(form.key),
                        form: form,
                        selected: form == vm.category,
                        select: vm.locked ? null : () => vm.select(form),
                      ),
                    if (_checked && vm.category == null)
                      const Text('Выберите категорию.', style: TextStyle(color: warning)),
                    if (vm.failure case final failure?) ...[
                      const SizedBox(height: 8),
                      Notice(
                        vm.uncertain
                            ? 'Сервер не подтвердил начало проверки. Повторите запрос с теми же данными.'
                            : failureMessage(failure),
                      ),
                    ],
                    const SizedBox(height: 22),
                    ActionButton(
                      vm.uncertain && !vm.busy ? 'Проверить статус' : 'Проверить данные',
                      icon: Icons.checklist_rounded,
                      onPressed: _start,
                      busy: vm.busy,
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

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    super.key,
    required this.form,
    required this.selected,
    required this.select,
  });
  final Category form;
  final bool selected;
  final VoidCallback? select;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      child: Material(
        color: selected ? const Color(0xffe1f3ea) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: selected ? teal : line, width: selected ? 2 : 1),
        ),
        child: InkWell(
          onTap: select,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  form.key == 'dairy' ? Icons.local_drink_outlined : Icons.eco_outlined,
                  color: teal,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(form.title, style: context.typography.titleMedium),
                      if (form.formTitle case final title?) Text(title),
                      if (context.read<StartViewModel>().offline)
                        Text('Версия ${form.version}'),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Icon(
                  selected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: selected ? teal : muted,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

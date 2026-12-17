import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/api_client.dart';
import '../../domain/answer_input.dart';
import '../../domain/form_schema.dart';
import '../../domain/inspection.dart' show categoryTitles;
import '../../domain/preview.dart';
import '../components.dart';
import '../inspection/field_input.dart';
import '../scan/label_action.dart';
import 'session_view_model.dart';

class PreviewView extends StatefulWidget {
  const PreviewView({super.key, required this.address});
  final PreviewAddress address;

  @override
  State<PreviewView> createState() => _PreviewViewState();
}

class _PreviewViewState extends State<PreviewView> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;
  PreviewDraft? _draft;

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_busy) return;
    if (_login.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Введите логин и пароль менеджера.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final draft = await context.read<SessionViewModel>().preview(
        widget.address,
        _login.text.trim(),
        _password.text,
      );
      if (mounted) {
        _login.clear();
        _draft = draft;
      }
    } on ApiFailure catch (error) {
      _error = error.status == 404
          ? 'Черновик недоступен. Проверьте код и магазин.'
          : failureMessage(error);
    } on UnsupportedSchema {
      _error = 'Обновите приложение, чтобы открыть эту версию формы.';
    } finally {
      if (mounted) {
        _password.clear();
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Черновик'),
        leading: IconButton(
          tooltip: 'Закрыть черновик',
          onPressed: _busy ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Pane(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 30),
            child: _draft != null
                ? _Sandbox(draft: _draft!)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Вход менеджера', style: context.typography.headlineLarge),
                      const SizedBox(height: 10),
                      Text(
                        categoryTitles[widget.address.key]!,
                        style: context.typography.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Для доступа к сохранённой форме нужен аккаунт менеджера этого магазина. Вход действует только для открытия черновика.',
                      ),
                      const SizedBox(height: 24),
                      LabeledInput(
                        label: context.strings.login,
                        child: TextField(
                          key: const ValueKey('manager-login'),
                          controller: _login,
                          enabled: !_busy,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.next,
                          autofillHints: null,
                        ),
                      ),
                      const SizedBox(height: 16),
                      LabeledInput(
                        label: context.strings.password,
                        child: TextField(
                          key: const ValueKey('manager-password'),
                          controller: _password,
                          enabled: !_busy,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          autofillHints: null,
                          onSubmitted: (_) => _open(),
                        ),
                      ),
                      if (_error case final message?) ...[
                        const SizedBox(height: 16),
                        Notice(message),
                      ],
                      const SizedBox(height: 22),
                      ActionButton(
                        'Открыть черновик',
                        onPressed: _open,
                        busy: _busy,
                        icon: Icons.lock_open_rounded,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    ),
  );
}

// This widget has no repository, session or write command.
class _Sandbox extends StatefulWidget {
  const _Sandbox({required this.draft});
  final PreviewDraft draft;

  @override
  State<_Sandbox> createState() => _SandboxState();
}

class _SandboxState extends State<_Sandbox> {
  final _nodes = <String, FocusNode>{};
  final _targets = <String, GlobalKey>{};
  Json _answers = const {};
  Map<String, String> _errors = const {};
  bool _checked = false;
  int _revision = 0;
  FormSchema get _schema => widget.draft.schema;

  void _update(AnswerEdit next) => setState(() {
    _checked = false;
    _answers = next.answers;
    _errors = next.errors;
  });

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _validate() {
    FocusScope.of(context).unfocus();
    setState(() {
      _errors = _schema.validate(cleanAnswers(_answers));
      _checked = true;
    });
    final invalid = _schema
        .visible(_answers)
        .where((field) => _errors.containsKey('/answers/${field.id}'))
        .firstOrNull;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (invalid != null) _nodes[invalid.id]?.requestFocus();
      final target = invalid == null
          ? _targets[':success']?.currentContext
          : _targets[invalid.id]?.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: .2);
    });
  }

  @override
  Widget build(BuildContext context) {
    final version = widget.draft.baseVersion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const DraftLabel('Тестовый режим', icon: Icons.science_outlined),
        const SizedBox(height: 10),
        Text(_schema.title, style: context.typography.headlineMedium),
        const SizedBox(height: 8),
        Text(
          version == 0
              ? 'Первая версия ещё не опубликована.'
              : 'Черновик на основе версии $version.',
        ),
        const Text('Ответы не попадут в журнал и исчезнут при закрытии.'),
        const SizedBox(height: 20),
        LabelAction(
          schema: _schema,
          answers: _answers,
          apply: (label) {
            _revision++;
            _update(applyFields(_answers, _errors, label.valuesFor(_schema, _answers)));
          },
        ),
        for (final field in _schema.visible(_answers))
          FieldInput(
            key: _targets.putIfAbsent(field.id, () => GlobalKey()),
            node: _nodes.putIfAbsent(field.id, () => FocusNode(debugLabel: field.id)),
            scanRevision: _revision,
            field: field,
            value: _answers[field.id],
            enabled: true,
            error: _errors['/answers/${field.id}'],
            onChanged: (value) =>
                _update(editAnswer(_schema, _answers, _errors, field, value)),
          ),
        if (_checked && _errors.isEmpty) ...[
          Semantics(
            key: _targets.putIfAbsent(':success', () => GlobalKey()),
            liveRegion: true,
            child: const DraftLabel(
              'Ответы прошли проверку. Данные не отправлялись.',
              icon: Icons.check_circle_outline_rounded,
            ),
          ),
          const SizedBox(height: 14),
        ],
        ActionButton('Проверить ответы', onPressed: _validate, icon: Icons.check_rounded),
      ],
    );
  }
}

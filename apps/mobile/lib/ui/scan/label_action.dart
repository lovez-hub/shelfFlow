import 'package:material_ui/material_ui.dart';

import '../../domain/form_schema.dart';
import '../../domain/gs1.dart';
import '../components.dart';
import 'code_input.dart';

class LabelAction extends StatelessWidget {
  const LabelAction({
    super.key,
    required this.schema,
    required this.answers,
    required this.apply,
  });
  final FormSchema schema;
  final Json answers;
  final ValueChanged<Gs1Label> apply;

  Future<void> _scan(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final label = await Navigator.push<Gs1Label>(
      context,
      MaterialPageRoute(
        builder: (_) => CodeInput<Gs1Label>(preview: false, parse: Gs1Label.parse),
      ),
    );
    if (!context.mounted || label == null) return;
    final values = label.valuesFor(schema, answers);
    final replacing = values.entries.any(
      (item) => answers.containsKey(item.key) && answers[item.key] != item.value,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Проверьте этикетку'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final field
                in schema
                    .visible(answers)
                    .where((field) => values.containsKey(field.id))) ...[
              Text(field.label),
              const SizedBox(height: 4),
              Text(
                field.type == FieldType.date
                    ? localDate(values[field.id]! as String)
                    : label.gtin,
                style: context.typography.titleMedium,
              ),
              const SizedBox(height: 14),
            ],
            if (!values.containsKey('gtin')) Text('GTIN ${label.gtin}'),
            if (label.expiresOn != null && !values.containsKey('expires_on'))
              Text('Годен до ${localDate(label.expiresOn!)}'),
            if (values.isEmpty)
              const Text(
                'В форме нет доступных полей для этих данных. Введите ответы вручную.',
              )
            else if (replacing)
              const Text('Ранее введённые значения этих полей будут заменены.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          if (values.isNotEmpty)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Применить'),
            ),
        ],
      ),
    );
    if (context.mounted && confirmed == true) apply(label);
  }

  @override
  Widget build(BuildContext context) {
    if (!schema.visible(answers).any(labelField)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: OutlinedButton.icon(
        onPressed: () => _scan(context),
        icon: const Icon(Icons.barcode_reader),
        label: const Text('Сканировать этикетку'),
      ),
    );
  }
}

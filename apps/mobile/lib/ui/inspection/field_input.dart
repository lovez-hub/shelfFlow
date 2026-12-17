import 'package:material_ui/material_ui.dart';

import '../../domain/form_schema.dart';
import '../components.dart';

class FieldInput extends StatelessWidget {
  const FieldInput({
    super.key,
    required this.field,
    required this.value,
    required this.enabled,
    required this.node,
    required this.error,
    required this.onChanged,
    this.scanRevision = 0,
  });

  final Field field;
  final int scanRevision;
  final Object? value;
  final bool enabled;
  final FocusNode node;
  final String? error;
  final ValueChanged<Object?> onChanged;

  String? _message(BuildContext context) {
    final strings = context.strings;
    if (error == null) return null;
    return switch (field.type) {
      FieldType.checkbox => strings.chooseBoolean,
      FieldType.date => strings.invalidDate,
      _ when error == 'required' => strings.required,
      FieldType.number when error == 'out_of_range' => strings.numberRange(
        field.min!,
        field.max!,
      ),
      FieldType.number => strings.invalidNumber,
      FieldType.text when error == 'too_long' => strings.textLimit(field.maxLength!),
      FieldType.text => 'Проверьте текст.',
    };
  }

  Future<void> _selectDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: value == null ? DateTime.now() : DateTime.parse(value! as String),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      confirmText: 'Выбрать',
      cancelText: 'Отмена',
    );
    if (picked != null && context.mounted) onChanged(calendarDate(picked));
  }

  @override
  Widget build(BuildContext context) {
    final key = ValueKey('answer:${field.id}');
    final message = _message(context);
    final number = field.type == FieldType.number;
    final gtin = field.type == FieldType.text && field.id == 'gtin';
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${field.label}${field.isRequired ? ' *' : ''}',
            style: context.typography.titleMedium,
          ),
          const SizedBox(height: 8),
          Semantics(
            key: gtin ? ValueKey(scanRevision) : null,
            label: field.label,
            child: switch (field.type) {
              FieldType.number || FieldType.text => TextFormField(
                key: key,
                focusNode: node,
                enabled: enabled,
                initialValue: value?.toString(),
                onChanged: onChanged,
                keyboardType: number
                    ? TextInputType.numberWithOptions(signed: field.min! < 0)
                    : gtin
                    ? TextInputType.text
                    : TextInputType.multiline,
                minLines: number || gtin ? 1 : 2,
                maxLines: number || gtin ? 1 : 5,
                textInputAction: number || gtin
                    ? TextInputAction.next
                    : TextInputAction.newline,
                decoration: InputDecoration(
                  errorText: message,
                  helperText: number
                      ? context.strings.numberRange(field.min!, field.max!)
                      : context.strings.textLimit(field.maxLength!),
                ),
              ),
              FieldType.date => Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: key,
                      focusNode: node,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                      ),
                      onPressed: enabled ? () => _selectDate(context) : null,
                      child: Row(
                        children: [
                          const Icon(Icons.calendar_today_outlined, size: 20),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              value == null ? 'Выбрать дату' : localDate(value! as String),
                              style: context.typography.bodyLarge,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!field.isRequired && value != null)
                    IconButton(
                      tooltip: 'Очистить дату',
                      icon: const Icon(Icons.close),
                      onPressed: enabled ? () => onChanged(null) : null,
                    ),
                ],
              ),
              FieldType.checkbox => Row(
                key: key,
                children: [
                  for (final choice in [true, false]) ...[
                    if (!choice) const SizedBox(width: 10),
                    Expanded(
                      child: Semantics(
                        checked: choice == value,
                        inMutuallyExclusiveGroup: true,
                        child: OutlinedButton(
                          focusNode: choice ? node : null,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                            backgroundColor: choice == value ? ink : Colors.white,
                            foregroundColor: choice == value ? Colors.white : ink,
                            disabledForegroundColor: choice == value ? Colors.white : muted,
                            textStyle: context.typography.labelLarge!.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: enabled
                              ? () => onChanged(
                                  !field.isRequired && choice == value ? null : choice,
                                )
                              : null,
                          child: Text(choice ? 'Да' : 'Нет'),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            },
          ),
          if (message != null &&
              (field.type == FieldType.checkbox || field.type == FieldType.date))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Semantics(
                liveRegion: true,
                child: Text(message, style: const TextStyle(color: warning)),
              ),
            ),
        ],
      ),
    );
  }
}

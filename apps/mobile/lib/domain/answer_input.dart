import 'form_schema.dart';

typedef AnswerEdit = ({Json answers, Map<String, String> errors});

AnswerEdit editAnswer(
  FormSchema schema,
  Json answers,
  Map<String, String> errors,
  Field field,
  Object? value,
) {
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      value = null;
    } else if (field.type == FieldType.number && RegExp(r'^-?\d+$').hasMatch(trimmed)) {
      value = int.tryParse(trimmed) ?? trimmed;
    }
  }
  final next = Json.of(answers);
  final remaining = Map.of(errors)..remove('/answers/${field.id}');
  if (value == null) {
    next.remove(field.id);
  } else {
    next[field.id] = value;
  }
  for (final item in schema.fields) {
    if (!item.visibleIn(next)) {
      next.remove(item.id);
      remaining.remove('/answers/${item.id}');
    }
  }
  return (answers: Map<String, Object?>.unmodifiable(next), errors: remaining);
}

AnswerEdit applyFields(Json answers, Map<String, String> errors, Json patch) {
  final remaining = Map.of(errors);
  for (final id in patch.keys) {
    remaining.remove('/answers/$id');
  }
  return (
    answers: Map<String, Object?>.unmodifiable({...answers, ...patch}),
    errors: remaining,
  );
}

Json cleanAnswers(Json answers) => {
  for (final entry in answers.entries)
    entry.key: entry.value is String ? (entry.value! as String).trim() : entry.value,
};

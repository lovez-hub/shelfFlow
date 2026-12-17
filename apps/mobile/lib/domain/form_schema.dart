typedef Json = Map<String, Object?>;

const schemaVersion = 1;

final class UnsupportedSchema implements Exception {
  const UnsupportedSchema();
}

bool validDelivery(String value) => RegExp(r'^[A-Z0-9-]{1,32}$').hasMatch(value);

int? parseLine(String value) {
  if (!RegExp(r'^[0-9]+$').hasMatch(value)) return null;
  final line = int.tryParse(value);
  return line != null && line >= 1 && line <= 9999 ? line : null;
}

bool validDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final date = DateTime.tryParse('${value}T00:00:00Z');
  return date != null && date.year > 0 && calendarDate(date) == value;
}

String calendarDate(DateTime date) => date.toIso8601String().substring(0, 10);

String _label(Object? value) {
  if (value is String && value.trim().runes.length <= 100 && value.trim().isNotEmpty) {
    return value.trim();
  }
  throw const UnsupportedSchema();
}

enum FieldType { number, date, checkbox, text }

typedef Condition = ({String field, bool equals});

final class Field {
  const Field._({
    required this.id,
    required this.label,
    required this.type,
    required this.isRequired,
    required this.condition,
    this.min,
    this.max,
    this.maxLength,
  });

  final String id;
  final String label;
  final FieldType type;
  final bool isRequired;
  final Condition? condition;
  final int? min;
  final int? max;
  final int? maxLength;

  factory Field.fromJson(Json json, Set<String> sources) {
    final id = json['id'];
    final mandatory = json['required'];
    if (id is! String ||
        !RegExp(r'^[a-z][a-z0-9_]{0,39}$').hasMatch(id) ||
        mandatory is! bool) {
      throw const UnsupportedSchema();
    }

    Condition? condition;
    if (json.containsKey('visible_if')) {
      final rule = json['visible_if'];
      if (rule is! Json ||
          rule.length != 2 ||
          !sources.contains(rule['field']) ||
          rule['equals'] is! bool) {
        throw const UnsupportedSchema();
      }
      condition = (field: rule['field']! as String, equals: rule['equals']! as bool);
    }

    final baseLength = condition == null ? 4 : 5;
    final type = switch (json) {
      {'type': 'checkbox'} when json.length == baseLength => FieldType.checkbox,
      {'type': 'date_picker'} when json.length == baseLength => FieldType.date,
      {'type': 'number_input', 'min': int min, 'max': int max}
          when json.length == baseLength + 2 &&
              min >= -1000000 &&
              min <= max &&
              max <= 1000000 =>
        FieldType.number,
      {'type': 'text_input', 'max_length': int length}
          when json.length == baseLength + 1 && length >= 1 && length <= 500 =>
        FieldType.text,
      _ => throw const UnsupportedSchema(),
    };

    return Field._(
      id: id,
      label: _label(json['label']),
      type: type,
      isRequired: mandatory,
      condition: condition,
      min: json['min'] as int?,
      max: json['max'] as int?,
      maxLength: json['max_length'] as int?,
    );
  }

  Json toJson() => {
    'id': id,
    'label': label,
    'required': isRequired,
    'type': switch (type) {
      FieldType.checkbox => 'checkbox',
      FieldType.date => 'date_picker',
      FieldType.number => 'number_input',
      FieldType.text => 'text_input',
    },
    'min': ?min,
    'max': ?max,
    'max_length': ?maxLength,
    if (condition case final rule?)
      'visible_if': {'field': rule.field, 'equals': rule.equals},
  };

  bool visibleIn(Json answers) {
    final rule = condition;
    return rule == null || answers[rule.field] == rule.equals;
  }

  String? error(Json answers) {
    if (!answers.containsKey(id)) return isRequired ? 'required' : null;
    if (!visibleIn(answers)) return 'hidden';
    return switch ((type, answers[id])) {
      (FieldType.checkbox, bool _) => null,
      (FieldType.number, int value) => value < min! || value > max! ? 'out_of_range' : null,
      (FieldType.date, String value) => validDate(value) ? null : 'invalid_date',
      (FieldType.text, String value) when isRequired && value.trim().isEmpty => 'required',
      (FieldType.text, String value) =>
        value.trim().runes.length > maxLength! ? 'too_long' : null,
      _ => 'invalid_type',
    };
  }
}

final class FormSchema {
  const FormSchema._(this.title, this.fields);

  final String title;
  final List<Field> fields;

  factory FormSchema.fromJson(Json json) {
    final version = json['schema_version'];
    final components = json['components'];
    if (json.length != 3 ||
        version is! int ||
        version != schemaVersion ||
        components is! List<Object?> ||
        components.isEmpty ||
        components.length > 30) {
      throw const UnsupportedSchema();
    }

    final fields = <Field>[];
    final sources = <String>{};
    final ids = <String>{};
    for (final item in components) {
      if (item is! Json) throw const UnsupportedSchema();
      final field = Field.fromJson(item, sources);
      if (!ids.add(field.id)) throw const UnsupportedSchema();
      if (field.type == FieldType.checkbox && field.isRequired && field.condition == null) {
        sources.add(field.id);
      }
      fields.add(field);
    }
    return FormSchema._(_label(json['title']), List.unmodifiable(fields));
  }

  Json toJson() => {
    'schema_version': schemaVersion,
    'title': title,
    'components': fields.map((field) => field.toJson()).toList(),
  };

  Iterable<Field> visible(Json answers) => fields.where((field) => field.visibleIn(answers));

  Map<String, String> validate(Json answers) {
    final errors = <String, String>{};
    for (final field in fields) {
      if (!field.visibleIn(answers) && !answers.containsKey(field.id)) continue;
      final error = field.error(answers);
      if (error != null) errors['/answers/${field.id}'] = error;
    }
    for (final id in answers.keys) {
      if (!fields.any((field) => field.id == id)) {
        final escaped = id.replaceAll('~', '~0').replaceAll('/', '~1');
        errors['/answers/$escaped'] = 'unknown';
      }
    }
    return errors;
  }
}

import 'package:uuid/uuid.dart';

import 'form_schema.dart';

final class Session {
  const Session._(this.token, this.expiresAt, this.userId, this.storeId, this.role);

  final String token;
  final DateTime expiresAt;
  final String userId;
  final String storeId;
  final String role;

  factory Session.fromJson(Json json) {
    final user = json['user']! as Json;
    final token = json['token']! as String;
    final userId = user['id']! as String;
    final storeId = user['store_id']! as String;
    if (token.trim().isEmpty ||
        token.contains(RegExp(r'[\r\n]')) ||
        !Uuid.isValidUUIDFormat(fromString: userId) ||
        !Uuid.isValidUUIDFormat(fromString: storeId)) {
      throw const FormatException();
    }
    return Session._(
      token,
      DateTime.parse(json['expires_at']! as String).toUtc(),
      userId,
      storeId,
      user['role']! as String,
    );
  }

  Json toJson() => {
    'token': token,
    'expires_at': expiresAt.toIso8601String(),
    'user': {'id': userId, 'role': role, 'store_id': storeId},
  };
}

final class Category {
  const Category._(this.key, this.title, this.version, [this.formTitle]);

  factory Category.cached(String key, String title, int version) {
    final category = categoryTitles[key];
    if (category == null) throw const FormatException();
    return Category._(key, category, version, title == category ? null : title);
  }

  final String? formTitle;
  final String key;
  final String title;
  final int version;

  factory Category.fromJson(Json json) => Category._(
    json['form_key']! as String,
    json['title']! as String,
    json['current_version']! as int,
  );
}

const categoryTitles = {'dairy': 'Молочная продукция', 'produce': 'Овощи'};

bool validFormKey(String key) => categoryTitles.containsKey(key);

bool validCommandId(String id) =>
    id.length == 36 && id[14] == '4' && Uuid.isValidUUID(fromString: id);

final class StartCommand {
  StartCommand(this.formKey, this.delivery, this.line) : id = const Uuid().v4();
  const StartCommand._(this.id, this.formKey, this.delivery, this.line);

  factory StartCommand.restore(String id, Json json) {
    final key = json['form_key']! as String;
    final delivery = json['delivery_ref']! as String;
    final line = json['line_no']! as int;
    if (!validCommandId(id) ||
        !validFormKey(key) ||
        !validDelivery(delivery) ||
        line < 1 ||
        line > 9999 ||
        json['client_schema_version'] != schemaVersion) {
      throw const FormatException();
    }
    return StartCommand._(id, key, delivery, line);
  }

  factory StartCommand.fromRow(InspectionSummary row) =>
      StartCommand._(row.id, row.formKey, row.delivery, row.line);

  final String id;
  final String formKey;
  final String delivery;
  final int line;

  Json toJson() => {
    'form_key': formKey,
    'delivery_ref': delivery,
    'line_no': line,
    'client_schema_version': schemaVersion,
  };
}

final class InspectionSummary {
  const InspectionSummary._(
    this.id,
    this.formKey,
    this.delivery,
    this.line,
    this.version,
    this.employeeId,
    this.startedAt,
    this.completed,
  );

  final String id;
  final String formKey;
  final String delivery;
  final int line;
  final int version;
  final String employeeId;
  final DateTime startedAt;
  final bool completed;

  factory InspectionSummary.fromJson(Json json) => InspectionSummary._(
    json['inspection_id']! as String,
    json['form_key']! as String,
    json['delivery_ref']! as String,
    json['line_no']! as int,
    json['version']! as int,
    json['employee_id']! as String,
    DateTime.parse(json['started_at']! as String),
    switch (json['status']) {
      'completed' => true,
      'in_progress' => false,
      _ => throw const FormatException(),
    },
  );

  InspectionSummary complete() =>
      InspectionSummary._(id, formKey, delivery, line, version, employeeId, startedAt, true);
}

typedef InspectionPage = ({List<InspectionSummary> items, String? nextCursor});

final class InspectionResult {
  const InspectionResult._(this.answers, this.completedAt);
  final Json answers;
  final DateTime completedAt;

  factory InspectionResult.fromJson(Json json, InspectionSummary summary) {
    if (json['inspection_id'] != summary.id || json['version'] != summary.version) {
      throw const FormatException();
    }
    return InspectionResult._(
      Map.unmodifiable(json['answers']! as Json),
      DateTime.parse(json['completed_at']! as String),
    );
  }
}

final class Inspection {
  const Inspection._(this.summary, this.schema, this.result);
  final InspectionSummary summary;
  final FormSchema schema;
  final InspectionResult? result;

  factory Inspection.local(
    StartCommand command,
    String employeeId,
    int version,
    FormSchema schema,
    DateTime startedAt,
  ) {
    if (version < 1) throw const FormatException();
    return Inspection._(
      InspectionSummary._(
        command.id,
        command.formKey,
        command.delivery,
        command.line,
        version,
        employeeId,
        startedAt,
        false,
      ),
      schema,
      null,
    );
  }

  factory Inspection.fromJson(Json json) {
    final summary = InspectionSummary.fromJson(json);
    if (summary.completed != (json['result'] is Json)) throw const FormatException();
    final schema = FormSchema.fromJson(json['schema']! as Json);
    final open = Inspection._(summary, schema, null);
    return summary.completed ? open.completedWith(json['result']! as Json) : open;
  }

  Inspection completedWith(Json json) {
    final result = InspectionResult.fromJson(json, summary);
    if (schema.validate(result.answers).isNotEmpty) throw const FormatException();
    return Inspection._(summary.complete(), schema, result);
  }
}

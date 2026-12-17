import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/inspection.dart';
import 'package:shelfflow/data/session_repository.dart';

const inspectionId = 'cbb0a094-b215-4abe-8908-cd990fed5250';
const employeeId = '34b67d7f-5f17-4927-a675-87618e0b2f80';
const storeId = 'e882ad62-f561-41b3-942a-5b96dd9f6fcf';
const endpoint = 'http://127.0.0.1:8080/api/v1';
Json sessionJson({String role = 'employee', DateTime? expiresAt}) => {
  'token': 'test-token',
  'expires_at': (expiresAt ?? DateTime.now().add(const Duration(hours: 8)))
      .toUtc()
      .toIso8601String(),
  'user': {'id': employeeId, 'role': role, 'store_id': storeId},
};

const categoryJson = {
  'form_key': 'dairy',
  'title': 'Молочная продукция',
  'current_version': 2,
};

const quantity = {
  'type': 'number_input',
  'id': 'quantity',
  'label': 'Количество упаковок',
  'required': true,
  'min': 1,
  'max': 9999,
};
const expires = {
  'type': 'date_picker',
  'id': 'expires_on',
  'label': 'Годен до',
  'required': true,
};
const damaged = {
  'type': 'checkbox',
  'id': 'damaged',
  'label': 'Упаковка повреждена?',
  'required': true,
};
const comment = {
  'type': 'text_input',
  'id': 'comment',
  'label': 'Комментарий',
  'required': true,
  'max_length': 240,
  'visible_if': {'field': 'damaged', 'equals': true},
};

Json summaryJson({String id = inspectionId, int version = 2, bool complete = false}) => {
  'inspection_id': id,
  'form_key': 'dairy',
  'delivery_ref': 'SF-204',
  'line_no': 8,
  'version': version,
  'employee_id': employeeId,
  'status': complete ? 'completed' : 'in_progress',
  'started_at': '2026-12-05T05:30:42Z',
};

Json resultJson(Json answers, {String id = inspectionId, int version = 2}) => {
  'inspection_id': id,
  'version': version,
  'answers': answers,
  'completed_at': '2026-12-05T05:38:24Z',
};

Json inspectionJson({
  String id = inspectionId,
  int version = 2,
  Json? answers,
  List<Json> fields = const [quantity, expires, damaged, comment],
}) => {
  ...summaryJson(id: id, version: version, complete: answers != null),
  'schema': {'title': 'Проверка молока', 'schema_version': 1, 'components': fields},
  if (answers != null) 'result': resultJson(answers, id: id, version: version),
};

http.Response response(Json body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

http.Response failure(int status, String code, {List<Json> errors = const []}) => response({
  'code': code,
  'message': 'Ошибка',
  'request_id': 'example',
  'field_errors': errors,
}, status);

class MemoryStore implements SessionStore {
  Session? saved;
  String? _pending;

  @override
  Future<String?> pendingLogout() async => _pending;
  @override
  Future<void> setPendingLogout(String? scope) async => _pending = scope;
  final drafts = <String, String>{};
  @override
  Future<Iterable<String>> draftIds(String scope) async => [
    for (final key in drafts.keys)
      if (key.startsWith('$scope.')) key.substring(scope.length + 1),
  ];
  @override
  Future<void> clearDrafts(String scope) async =>
      drafts.removeWhere((key, _) => key.startsWith('$scope.'));

  @override
  Future<String?> readDraft(String scope, String id) async => drafts['$scope.$id'];
  @override
  Future<void> writeDraft(String scope, String id, String? value) async {
    final key = '$scope.$id';
    if (value == null) {
      drafts.remove(key);
    } else {
      drafts[key] = value;
    }
  }

  @override
  Future<Session?> load() async => saved;
  @override
  Future<void> save(Session session) async => saved = session;
  @override
  Future<void> clear() async => saved = null;
}

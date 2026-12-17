import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../domain/form_schema.dart';
import '../domain/inspection.dart';

final class ApiFailure implements Exception {
  const ApiFailure(
    this.code, {
    this.status,
    this.fields = const {},
    this.duringReconciliation = false,
  });
  final bool duringReconciliation;
  final String code;
  final int? status;
  final Map<String, String> fields;

  bool get uncertain =>
      duringReconciliation ||
      code == 'network' ||
      code == 'invalid_response' ||
      (status ?? 0) >= 500;

  factory ApiFailure.fromResponse(http.Response response) {
    final status = response.statusCode;
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Json;
      final fields = json['field_errors'] as List<Object?>? ?? const [];
      return ApiFailure(
        json['code']! as String,
        status: status,
        fields: {
          for (final entry in fields.whereType<Json>())
            entry['path']! as String: entry['code']! as String,
        },
      );
    } on FormatException {
      return ApiFailure('http_error', status: status);
    } on TypeError {
      return ApiFailure('http_error', status: status);
    }
  }
}

final class ApiClient {
  ApiClient(
    this.base,
    this._client, {
    this.onUnauthorized,
    this.timeout = const Duration(seconds: 5),
  });
  final Uri base;
  final http.Client _client;
  final void Function(Session)? onUnauthorized;
  final Duration timeout;

  Future<T> request<T>(
    String method,
    String path,
    T Function(Json) decode, {
    Session? session,
    Json? body,
    Map<String, String>? query,
  }) async {
    final uri = Uri.parse('$base$path').replace(queryParameters: query);
    final abort = Completer<void>();
    final request = http.AbortableRequest(method, uri, abortTrigger: abort.future)
      ..followRedirects = false
      ..headers[HttpHeaders.acceptHeader] = 'application/json';
    if (session != null) {
      request.headers[HttpHeaders.authorizationHeader] = 'Bearer ${session.token}';
    }
    if (body != null) {
      request.headers[HttpHeaders.contentTypeHeader] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(jsonEncode(body));
      if (request.bodyBytes.length > 65536) {
        throw const ApiFailure('payload_too_large', status: 413);
      }
    }

    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      if (response.statusCode == 401 && session != null) onUnauthorized?.call(session);
      if (response.statusCode == 204 && method == 'DELETE') return decode(const {});
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw ApiFailure.fromResponse(response);
      }
      return decode(jsonDecode(utf8.decode(response.bodyBytes)) as Json);
    } on TimeoutException {
      abort.complete();
      throw const ApiFailure('network');
    } on http.ClientException {
      throw const ApiFailure('network');
    } on IOException {
      throw const ApiFailure('network');
    } on FormatException {
      throw const ApiFailure('invalid_response');
    } on TypeError {
      throw const ApiFailure('invalid_response');
    }
  }
}

Uri? apiUri(String url, {required bool development}) {
  final uri = Uri.tryParse(url.replaceFirst(RegExp(r'/+$'), ''));
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  const local = {'127.0.0.1', 'localhost', '10.0.2.2'};
  if (uri.scheme == 'https' ||
      (development && uri.scheme == 'http' && local.contains(uri.host))) {
    return uri;
  }
  return null;
}

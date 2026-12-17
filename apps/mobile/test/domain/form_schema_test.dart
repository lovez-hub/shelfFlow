import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelfflow/domain/form_schema.dart';

Iterable<Json> cases(String name) =>
    (jsonDecode(File('../../contracts/cases/$name.json').readAsStringSync()) as List<Object?>)
        .cast<Json>();

void main() {
  for (final example in cases('schemas')) {
    test('schema / ${example['name']}', () {
      FormSchema decode() => FormSchema.fromJson(example['schema']! as Json);
      if (example['valid'] == true) {
        expect(decode().fields, isNotEmpty);
      } else {
        expect(decode, throwsA(isA<UnsupportedSchema>()));
      }
    });
  }

  for (final example in cases('answers')) {
    test('answers / ${example['name']}', () {
      final schema = FormSchema.fromJson(example['schema']! as Json);
      final answers = example['answers']! as Json;
      expect(schema.visible(answers).map((field) => field.id), example['visible']);
      final errors = schema.validate(answers);
      expect(
        errors.entries.map((entry) => {'path': entry.key, 'code': entry.value}),
        unorderedEquals(example['errors']! as List<Object?>),
      );
    });
  }

  test('calendar validates exact Gregorian dates and excludes year zero', () {
    for (final value in ['2026-04-31', '0000-03-04', '2026-01-02T00:00:00Z', '1900-02-29']) {
      expect(validDate(value), isFalse, reason: value);
    }
    for (final value in ['0001-01-01', '2000-02-29', '9999-12-31']) {
      expect(validDate(value), isTrue, reason: value);
    }
  });

  test('delivery and line format match the API', () {
    expect(validDelivery('A-5'), isTrue);
    expect(validDelivery('A' * 32), isTrue);
    for (final value in ['', 'a', 'Д', 'A' * 33, ' A', 'A B']) {
      expect(validDelivery(value), isFalse);
    }
    expect(parseLine('1'), 1);
    expect(parseLine('9999'), 9999);
    for (final value in ['', '-1', '+1', '0x1', '1.0', '10000', '0']) {
      expect(parseLine(value), isNull);
    }
  });
}

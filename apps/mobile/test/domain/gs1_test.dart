import 'package:flutter_test/flutter_test.dart';
import 'package:shelfflow/domain/form_schema.dart';
import 'package:shelfflow/domain/gs1.dart';

import '../support.dart';

const value = '04601234567893';
const product = {
  'type': 'text_input',
  'id': 'gtin',
  'label': 'Код товара GTIN',
  'required': false,
  'max_length': 14,
};
const code = '01${value}17280229';

void main() {
  test('EAN and UPC input retains all leading zeroes in a 14 digit GTIN', () {
    for (final input in [value, '4601234567893', '(01)$value']) {
      final label = Gs1Label.parse(input);
      expect(label.gtin, value);
      expect(label.expiresOn, isNull);
    }
    expect(Gs1Label.parse('12345670').gtin, '00000012345670');
    expect(Gs1Label.parse('036000291452').gtin, '00036000291452');
  });

  test('HRI, DataMatrix and GS1-128 carry the same date through fixed and variable AIs', () {
    for (final input in [
      code,
      ']C1$code',
      ']d2\x1d$code',
      ']Q3$code',
      '(01)$value (17)280229',
      '(10)B-5(01)$value(21)000024(17)280229',
      '01${value}10A001\x1d1728022921B-5',
      '01${value}11270101152802241728022991ABC\x1d92CD+DE',
    ]) {
      final label = Gs1Label.parse(input, year: 2026);
      expect(label.gtin, value);
      expect(label.expiresOn, '2028-02-29');
    }
  });

  test('a zero day selects the end of the month and YY follows the sliding century', () {
    for (final entry in {
      '280200': '2028-02-29',
      '270200': '2027-02-28',
      '761200': '2076-12-31',
      '770101': '1977-01-01',
    }.entries) {
      expect(Gs1Label.parse('(01)$value(17)${entry.key}', year: 2026).expiresOn, entry.value);
    }
  });

  test('ambiguous strings, invalid dates, unknown AIs and bad checksums fail closed', () {
    for (final bad in [
      '',
      '4601234567894',
      '00000000000000',
      '(01)04601234567894(17)280229',
      '(17)280229',
      '(01)$value(17)270229',
      '01${value}17271300',
      '01${value}17270001',
      '(01)$value(17)270101(17)270102',
      '01${value}01$value',
      '01${value}9912\x1d881234',
      '01${value}10\x1d17271201',
      '01${value}10a17271201',
      '$code\x1d\x1d21X',
      '(01)$value(17)270101junk',
      'http://example.test/01/$value',
      '01${value}172712',
      'a' * 4097,
    ]) {
      expect(() => Gs1Label.parse(bad), throwsA(isA<FormatException>()), reason: bad);
    }
  });

  test('application only maps the visible fields with the correct type and capacity', () {
    FormSchema schema(List<Json> fields) =>
        FormSchema.fromJson(inspectionJson(fields: fields)['schema']! as Json);
    final label = Gs1Label.parse(code);
    final conditional = schema([
      damaged,
      {
        ...product,
        'visible_if': {'field': 'damaged', 'equals': true},
      },
      expires,
    ]);
    expect(label.valuesFor(conditional, {'damaged': false}), {'expires_on': '2028-02-29'});
    expect(label.valuesFor(conditional, {'damaged': true}), {
      'gtin': value,
      'expires_on': '2028-02-29',
    });
    expect(Gs1Label.parse(value).valuesFor(schema([expires]), {}), isEmpty);
    expect(
      label.valuesFor(
        schema([
          {...product, 'max_length': 13},
        ]),
        {},
      ),
      isEmpty,
    );
    expect(
      label.valuesFor(
        schema([
          {...quantity, 'id': 'gtin'},
          {...quantity, 'id': 'expires_on'},
        ]),
        {},
      ),
      isEmpty,
    );
    expect(label.valuesFor(schema([quantity]), {}), isEmpty);
  });
}

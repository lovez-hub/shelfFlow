import 'form_schema.dart';

const _gs = '\x1d';
const _dates = {'11', '13', '15', '16', '17'};
const _fixed = {'01': 14, '11': 6, '13': 6, '15': 6, '16': 6, '17': 6};
const _variable = {
  '10': 20,
  '21': 20,
  '30': 8,
  '37': 8,
  '91': 90,
  '92': 90,
  '93': 90,
  '94': 90,
  '95': 90,
  '96': 90,
  '97': 90,
  '98': 90,
  '99': 90,
};
final _digits = RegExp(r'^[0-9]+$');

String _gtin(String value) {
  if (!const {8, 12, 13, 14}.contains(value.length) ||
      !_digits.hasMatch(value) ||
      RegExp(r'^0+$').hasMatch(value)) {
    throw const FormatException('product');
  }
  final full = value.padLeft(14, '0');
  var sum = 0;
  for (var i = 0; i < 14; i++) {
    sum += (full.codeUnitAt(i) - 48) * (i.isEven ? 3 : 1);
  }
  if (sum % 10 != 0) throw const FormatException('checksum');
  return full;
}

// GS1 dates use a sliding window from 49 years ago through 50 years ahead.
// In food retail a day of 00 denotes the last day of the indicated month.
String _date(String value, int currentYear) {
  if (value.length != 6 || !_digits.hasMatch(value)) throw const FormatException('date');
  final base = currentYear - 49;
  final year = base + (int.parse(value.substring(0, 2)) - base) % 100;
  final month = int.parse(value.substring(2, 4));
  final day = int.parse(value.substring(4));
  if (month < 1 || month > 12) throw const FormatException('date');
  if (day == 0) return calendarDate(DateTime.utc(year, month + 1, 0));
  final result = DateTime.utc(year, month, day);
  if (result.month != month) throw const FormatException('date');
  return calendarDate(result);
}

bool labelField(Field field) =>
    (field.id == 'gtin' && field.type == FieldType.text && field.maxLength! >= 14) ||
    (field.id == 'expires_on' && field.type == FieldType.date);

final class Gs1Label {
  const Gs1Label._(this.gtin, this.expiresOn);
  final String gtin;
  final String? expiresOn;

  Json valuesFor(FormSchema schema, Json answers) => {
    for (final field in schema.visible(answers).where(labelField))
      field.id: ?(field.id == 'gtin' ? gtin : expiresOn),
  };

  factory Gs1Label.parse(String input, {int? year}) {
    if (input.isEmpty || input.length > 4096) throw const FormatException('label');
    var raw = input.trim();
    if (_digits.hasMatch(raw) && const {8, 12, 13, 14}.contains(raw.length)) {
      return Gs1Label._(_gtin(raw), null);
    }
    raw = raw.replaceFirst(RegExp(r'^\](C1|d2|Q3)'), '');
    if (raw.startsWith(_gs)) raw = raw.substring(1);
    final data = raw.startsWith('(') ? _human(raw) : _elements(raw);
    final gtin = data['01'];
    if (gtin == null) throw const FormatException('product');
    String? expiry;
    for (final ai in _dates) {
      final value = data[ai];
      if (value != null) {
        final parsed = _date(value, year ?? DateTime.now().year);
        if (ai == '17') expiry = parsed;
      }
    }
    return Gs1Label._(_gtin(gtin), expiry);
  }
}

void _add(Map<String, String> elements, String ai, String value) {
  final size = _fixed[ai];
  if (elements.containsKey(ai)) throw const FormatException('duplicate');
  if (size != null) {
    if (value.length != size || !_digits.hasMatch(value)) {
      throw const FormatException('length');
    }
  } else {
    final limit = _variable[ai];
    if (limit == null ||
        value.isEmpty ||
        value.length > limit ||
        !RegExp(r'^[!-~]+$').hasMatch(value) ||
        ((ai == '30' || ai == '37') && !_digits.hasMatch(value))) {
      throw const FormatException('label');
    }
  }
  elements[ai] = value;
}

Map<String, String> _human(String input) {
  final elements = <String, String>{};
  final head = RegExp(r'\(([0-9]{2})\)');
  var index = 0;
  while (index < input.length) {
    final match = head.matchAsPrefix(input, index);
    if (match == null) throw const FormatException('label');
    final end = input.indexOf('(', match.end);
    index = end < 0 ? input.length : end;
    final value = input.substring(match.end, index).trim();
    if (value.contains(')')) throw const FormatException('label');
    _add(elements, match[1]!, value);
  }
  return elements;
}

Map<String, String> _elements(String input) {
  final elements = <String, String>{};
  var index = 0;
  while (index < input.length) {
    if (index + 2 > input.length) throw const FormatException('length');
    final ai = input.substring(index, index + 2);
    index += 2;
    final fixed = _fixed[ai];
    final separator = input.indexOf(_gs, index);
    final end = fixed == null ? (separator < 0 ? input.length : separator) : index + fixed;
    if (end > input.length) throw const FormatException('length');
    final value = input.substring(index, end);
    // Never guess a second AI hidden inside an unterminated batch or serial.
    if ((ai == '10' || ai == '21') &&
        separator < 0 &&
        RegExp(r'(17[0-9]{6}|01[0-9]{14})$').hasMatch(value)) {
      throw const FormatException('separator');
    }
    _add(elements, ai, value);
    index = end;
    if (index < input.length && input[index] == _gs) index++;
  }
  return elements;
}

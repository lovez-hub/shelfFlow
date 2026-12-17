import 'form_schema.dart';
import 'inspection.dart';

final class PreviewAddress {
  const PreviewAddress._(this.key, this.id);
  final String key;
  final String id;

  factory PreviewAddress.parse(String code) {
    final parts = code.split(':');
    if (parts.length != 5 ||
        parts[0] != 'shelfflow' ||
        parts[1] != 'preview' ||
        parts[2] != '1' ||
        !validFormKey(parts[3]) ||
        !validCommandId(parts[4])) {
      throw const FormatException();
    }
    return PreviewAddress._(parts[3], parts[4].toLowerCase());
  }
}

final class PreviewDraft {
  const PreviewDraft._(this.schema, this.baseVersion);
  final FormSchema schema;
  final int baseVersion;

  factory PreviewDraft.fromJson(Json json, PreviewAddress address) {
    final version = json['base_version']! as int;
    if (json['draft_id'] != address.id || json['form_key'] != address.key || version < 0) {
      throw const FormatException();
    }
    return PreviewDraft._(FormSchema.fromJson(json['schema']! as Json), version);
  }
}

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'study_notebook.dart';

abstract final class ManualEntryHash {
  static String jsonHash(Object json) =>
      sha256.convert(utf8.encode(jsonEncode(json))).toString();

  static String payloadHash(ManualEntry entry) =>
      jsonHash(entry.toJson(portable: true));
}

import 'dart:convert';

import 'package:crypto/crypto.dart';

abstract final class AccountIdentity {
  static String hash(String account) =>
      sha256.convert(utf8.encode(account.trim())).toString();
}

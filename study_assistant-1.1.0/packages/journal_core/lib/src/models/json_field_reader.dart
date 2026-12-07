/// Strict bounded JSON schema reader with domain-specific error messages.
class JsonFieldReader {
  const JsonFieldReader(this.errorMessage);

  final String errorMessage;

  Never bad() => throw FormatException(errorMessage);

  Map<String, dynamic> map(
    Object? value,
    Set<String> keys, {
    Set<String> optionalKeys = const {},
  }) {
    if (value is! Map ||
        !keys.every(value.containsKey) ||
        value.keys.any((k) => !keys.contains(k) && !optionalKeys.contains(k))) {
      bad();
    }
    return Map<String, dynamic>.from(value);
  }

  String text(Object? value, int maxLength, {bool empty = false}) {
    if (value is! String ||
        value.length > maxLength ||
        (!empty && value.trim().isEmpty)) {
      bad();
    }
    return value;
  }

  List<dynamic> list(Object? value, int maxLength) {
    if (value is! List || value.length > maxLength) bad();
    return value;
  }
}

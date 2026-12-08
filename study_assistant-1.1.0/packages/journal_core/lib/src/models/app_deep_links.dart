class AppDeepLinks {
  static const scheme = 'studyassistant';
  static final _campusPayload = RegExp(r'^c:(exam|phy|mooc):([a-f0-9]{32})$');

  static bool isCampusPayload(String? payload) =>
      payload != null && _campusPayload.hasMatch(payload);

  static String? campusNotificationLocation(
    String payload, {
    required bool Function(String payload) contains,
  }) {
    final match = _campusPayload.firstMatch(payload);
    if (match == null) return null;
    if (!contains(payload)) return '/campus';
    final page = switch (match[1]) {
      'exam' => 'exams',
      'phy' => 'physics-lab',
      _ => 'mooc',
    };
    return Uri(
      path: '/campus/$page',
      queryParameters: {'event': match[2]!},
    ).toString();
  }

  static bool isOwnedNotificationUri(Uri uri) =>
      normalizeIncomingLocation(uri) != null &&
      uri.hasAuthority &&
      (uri.host == 'assignments' ||
          uri.path.isEmpty ||
          uri.path == '/' ||
          uri.pathSegments.first == 'assignments');

  /// Notification payloads are not arbitrary app routes. In particular a
  /// digest has no assignment ID and must never open a detail page.
  static String notificationLocation(
    String payload, {
    required bool Function(String id) containsAssignment,
    bool Function(String id)? containsManualEntry,
  }) {
    if (payload == 't:manual-notification-test') {
      return '/assignments';
    }
    if (payload.startsWith('p:')) {
      final rawId = payload.substring(2);
      if (_safeId(rawId) &&
          (containsManualEntry == null || containsManualEntry(rawId))) {
        return manualDetailLocation(rawId);
      }
      return '/agenda';
    }
    if (payload == 'd:summary' || payload == 't:notification-test') {
      return '/assignments';
    }
    final raw = payload.startsWith('a:') ? payload.substring(2) : payload;
    final uri = Uri.tryParse(raw);
    final location = uri == null ? null : normalizeIncomingLocation(uri);
    if (location == null || location == '/assignments') return '/assignments';
    final id = Uri.parse(location).pathSegments.last;
    return containsAssignment(id) ? location : '/assignments';
  }

  static String assignmentUri(String assignmentId) {
    return '$scheme://${assignmentLocation(assignmentId)}';
  }

  static String assignmentLocation(String assignmentId) {
    return '/assignments/${Uri.encodeComponent(assignmentId)}';
  }

  static String manualDetailLocation(String entryId) {
    return '/assignments/manual/${Uri.encodeComponent(entryId)}';
  }

  static String? normalizeIncomingLocation(Uri uri) {
    if (uri.scheme != scheme) {
      return null;
    }

    if (uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        (uri.host.isNotEmpty && uri.host != 'assignments') ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }

    final List<String> segments;
    try {
      segments = uri.pathSegments;
    } on FormatException {
      return null;
    }
    if (uri.host == 'assignments') {
      if (segments.isEmpty) {
        return '/assignments';
      }
      if (segments.length != 1 || !_safeId(segments.single)) {
        return null;
      }
      return assignmentLocation(segments.single);
    }

    if (segments.isEmpty) {
      return '/assignments';
    }

    if (segments.first != 'assignments') {
      return '/assignments';
    }

    if (segments.length == 1) {
      return '/assignments';
    }

    if (segments.length != 2 || !_safeId(segments[1])) {
      return null;
    }
    return assignmentLocation(segments[1]);
  }

  /// Only an internal assignment detail may survive an authentication redirect.
  static String? validatedAssignmentLocation(String? location) {
    final uri = Uri.tryParse(location ?? '');
    final List<String>? segments;
    try {
      segments = uri?.pathSegments;
    } on FormatException {
      return null;
    }
    if (uri == null ||
        segments == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.path.startsWith('/') ||
        segments.isEmpty ||
        segments.first != 'assignments') {
      return null;
    }
    if (segments.length == 2 && _safeId(segments[1])) {
      return assignmentLocation(segments[1]);
    }
    if (segments.length == 3 &&
        segments[1] == 'manual' &&
        _safeId(segments[2])) {
      return manualDetailLocation(segments[2]);
    }
    return null;
  }

  static bool _safeId(String id) =>
      id.isNotEmpty &&
      id != '.' &&
      id != '..' &&
      !RegExp(r'[\x00-\x20/\\?#%]').hasMatch(id);
}

String loginSuccessLocation(String? requestedTarget) =>
    AppDeepLinks.validatedAssignmentLocation(requestedTarget) ?? '/assignments';

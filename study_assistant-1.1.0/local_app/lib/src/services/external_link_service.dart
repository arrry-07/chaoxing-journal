import 'package:flutter/services.dart';

import '../platform/generated/permissions_and_links.g.dart';

enum AssignmentLaunchTarget {
  chaoxing,
  browser,
  unavailable;

  String get message => switch (this) {
    chaoxing => '已请求学习通打开此链接，请在学习通核对作业详情和登录状态。',
    browser => '当前学习通未提供此链接的直接入口，已请求浏览器打开作业网页，可能需要另行登录。',
    unavailable => '未能打开学习通，请确认已安装并登录后重试。需要网页时可单独选择“打开作业网页”。',
  };
}

class ExternalLinkService {
  static final _api = ExternalLinksHostApi();

  Future<bool> openUrl(String url) => _open(() => _api.openUrl(url));

  /// A true result means the system accepted a browser launch. It gives no
  /// information about page loading, authentication, or homework submission.
  Future<bool> openBrowser(String url) => _open(() => _api.openBrowser(url));

  /// A true result only means Android accepted the request to open a mail
  /// draft. It does not mean the message was generated or sent.
  Future<bool> composeFeedbackEmail(String subject, String body) =>
      _open(() => _api.composeFeedbackEmail(subject, body));

  /// The native bridge wraps the original signed URL in Chaoxing's verified
  /// public share-back scheme. This action never silently opens a browser.
  Future<AssignmentLaunchTarget> openAssignment(String url) async {
    if (await _open(() => _api.openChaoxingAssignment(url))) {
      return AssignmentLaunchTarget.chaoxing;
    }
    return AssignmentLaunchTarget.unavailable;
  }

  Future<bool> _open(Future<bool> Function() call) async {
    try {
      return await call();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<Map<String, dynamic>> inspectApk(String filePath) async {
    final dto = await _api.inspectApk(filePath);
    if (dto == null) return <String, dynamic>{};
    return <String, dynamic>{
      'compatible': dto.compatible,
      'reason': dto.reason,
      if (dto.applicationId != null) 'applicationId': dto.applicationId,
      if (dto.versionCode != null) 'versionCode': dto.versionCode,
      if (dto.versionName != null) 'versionName': dto.versionName,
    };
  }

  Future<bool> installApk(String filePath) => _api.installApk(filePath);

  /// Launches the native browser verification flow and returns the harvested
  /// cookie rows, or `null` if cancelled by the user.
  static Future<List<Map<String, Object?>>?> verifySession({
    required String url,
    required List<Map<String, String>> cookies,
    String? userAgent,
  }) async {
    final seeds = <VerificationCookieSeedDto>[
      for (final entry in cookies)
        if (entry['url'] != null && entry['value'] != null)
          VerificationCookieSeedDto(url: entry['url']!, value: entry['value']!),
    ];
    final result = await _api.verifySession(url, seeds, userAgent);
    if (result == null) return null;
    return <Map<String, Object?>>[
      for (final item in result.origins)
        <String, Object?>{'url': item.url, 'cookies': item.cookies},
      if (result.userAgent != null)
        <String, Object?>{'userAgent': result.userAgent},
    ];
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:journal_core/journal_core.dart';

import '../platform/generated/files_and_backup.g.dart';

class PersonalFileService {
  const PersonalFileService();

  static final _api = PersonalFilesHostApi();
  static const _releaseAllChannel =
      'dev.flutter.pigeon.study_assistant_mobile.PersonalFilesHostApi.releaseAll';

  Future<PersonalLink?> pick() async {
    final data = await _api.pick();
    if (data == null) return null;
    final url = data.url;
    final label = data.label;
    if (!PersonalWorkspace.validFile(url) || label.length > 200) {
      throw const FormatException('文件信息无效');
    }
    return PersonalLink(label, url);
  }

  Future<bool> open(String uri) async {
    if (!PersonalWorkspace.validFile(uri)) return false;
    try {
      return await _api.open(uri);
    } catch (_) {
      return false;
    }
  }

  Future<bool> releaseAll() async {
    if (kDebugMode) {
      if (BindingBase.debugBindingType() == null) return false;
      try {
        final messenger = ServicesBinding.instance.defaultBinaryMessenger;
        if (messenger.runtimeType.toString() == 'TestDefaultBinaryMessenger') {
          final dynamic testMessenger = messenger;
          if (testMessenger.allMessagesHandler == null &&
              testMessenger.checkMockMessageHandler(_releaseAllChannel, null) ==
                  true) {
            return false;
          }
        }
      } catch (_) {
        // Fall through to the normal platform channel invocation.
      }
    }
    try {
      return await _api.releaseAll();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

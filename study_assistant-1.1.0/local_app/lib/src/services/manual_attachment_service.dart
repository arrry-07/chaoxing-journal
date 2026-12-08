import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:journal_core/journal_core.dart';

import '../platform/generated/files_and_backup.g.dart';

enum AttachmentPickIssue { none, tooLarge, noCamera, busy, invalid, failed }

@immutable
class AttachmentSingleResult {
  const AttachmentSingleResult({
    this.attachment,
    this.issue = AttachmentPickIssue.none,
    this.message,
  });

  final ManualAttachment? attachment;
  final AttachmentPickIssue issue;
  final String? message;

  bool get cancelled => attachment == null && issue == AttachmentPickIssue.none;
}

@immutable
class AttachmentBatchResult {
  const AttachmentBatchResult({
    this.attachments = const [],
    this.skippedTooLarge = 0,
    this.skippedFailed = 0,
    this.issue = AttachmentPickIssue.none,
    this.message,
  });

  final List<ManualAttachment> attachments;
  final int skippedTooLarge;
  final int skippedFailed;
  final AttachmentPickIssue issue;
  final String? message;
}

enum AttachmentOpenStatus { ok, missingFile, noApp, failed }

class ManualAttachmentService {
  ManualAttachmentService({ManualAttachmentsHostApi? api})
    : _api = api ?? _defaultApi;

  static final _defaultApi = ManualAttachmentsHostApi();
  static const _channelPrefix =
      'dev.flutter.pigeon.study_assistant_mobile.ManualAttachmentsHostApi.';

  final ManualAttachmentsHostApi _api;
  String? _cachedRootPath;

  String? get cachedRootPath => _cachedRootPath;

  @visibleForTesting
  void setCachedRootPathForTest(String? path) {
    _cachedRootPath = path;
  }

  static bool _isUnmockedTestMethod(String methodName) {
    if (!kDebugMode) return false;
    if (BindingBase.debugBindingType() == null) return true;
    try {
      final messenger = ServicesBinding.instance.defaultBinaryMessenger;
      if (messenger.runtimeType.toString() == 'TestDefaultBinaryMessenger') {
        final dynamic testMessenger = messenger;
        if (testMessenger.allMessagesHandler == null &&
            testMessenger.checkMockMessageHandler(
                  '$_channelPrefix$methodName',
                  null,
                ) ==
                true) {
          return true;
        }
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  Future<String?> getAttachmentRoot({bool refresh = false}) async {
    if (!refresh && _cachedRootPath != null) return _cachedRootPath;
    if (_isUnmockedTestMethod('getAttachmentRoot')) return _cachedRootPath;
    try {
      final root = await _api.getAttachmentRoot();
      if (root != null && root.trim().isNotEmpty) {
        _cachedRootPath = root.trim();
      }
      return _cachedRootPath;
    } on PlatformException {
      return _cachedRootPath;
    } on MissingPluginException {
      return _cachedRootPath;
    }
  }

  File? resolveLocalFile(String relativePath, {String? rootPath}) {
    if (!ManualAttachment.isValidRelativePath(relativePath)) return null;
    final effectiveRoot = rootPath ?? _cachedRootPath;
    if (effectiveRoot == null || effectiveRoot.isEmpty) return null;
    final tail = relativePath.substring(ManualAttachment.storagePrefix.length);
    final segments = tail.split('/');
    final normalizedRoot = effectiveRoot.endsWith(Platform.pathSeparator)
        ? effectiveRoot.substring(0, effectiveRoot.length - 1)
        : effectiveRoot;
    return File([normalizedRoot, ...segments].join(Platform.pathSeparator));
  }

  Future<AttachmentSingleResult> capturePhoto() =>
      _invokeSingle(_api.capturePhoto, defaultFailureMessage: '拍照失败，请重试');

  Future<AttachmentSingleResult> pickAttachmentFile() => _invokeSingle(
    _api.pickAttachmentFile,
    defaultFailureMessage: '选择文件失败，请重试',
  );

  Future<AttachmentBatchResult> pickImages({required int maxCount}) async {
    if (maxCount <= 0) return const AttachmentBatchResult();
    final capped = maxCount.clamp(1, ManualAttachment.maxImagesPerEntry);
    try {
      final raw = await _api.pickImages(capped);
      if (raw == null) return const AttachmentBatchResult();
      final skippedTooLarge = raw.skippedTooLarge;
      final skippedFailed = raw.skippedFailed;
      final parsed = <ManualAttachment>[];
      for (final item in raw.items) {
        try {
          parsed.add(_parseChannelAttachment(item));
          if (parsed.length >= capped) break;
        } on FormatException {
          // Skip malformed channel item rather than corrupting notebook state.
        }
      }
      String? summary;
      if (skippedTooLarge > 0 && skippedFailed > 0) {
        summary = '已跳过 $skippedTooLarge 张超过 20 MB 的图片和 $skippedFailed 张无法读取的图片';
      } else if (skippedTooLarge > 0) {
        summary = parsed.isEmpty
            ? '所选图片超过 20 MB 上限，无法添加'
            : '已跳过 $skippedTooLarge 张超过 20 MB 上限的图片';
      } else if (skippedFailed > 0) {
        summary = parsed.isEmpty
            ? '所选图片无法读取，请重试'
            : '已跳过 $skippedFailed 张无法读取的图片';
      }
      return AttachmentBatchResult(
        attachments: List<ManualAttachment>.unmodifiable(parsed),
        skippedTooLarge: skippedTooLarge,
        skippedFailed: skippedFailed,
        issue: parsed.isEmpty && skippedTooLarge > 0
            ? AttachmentPickIssue.tooLarge
            : parsed.isEmpty && skippedFailed > 0
            ? AttachmentPickIssue.invalid
            : AttachmentPickIssue.none,
        message: summary,
      );
    } on PlatformException catch (error) {
      return AttachmentBatchResult(
        issue: _mapPlatformIssue(error.code),
        message: _friendlyErrorMessage(error, fallback: '选择图片失败，请重试'),
      );
    } on MissingPluginException {
      return const AttachmentBatchResult(
        issue: AttachmentPickIssue.failed,
        message: '当前平台不支持选择图片',
      );
    }
  }

  Future<AttachmentOpenStatus> openAttachment(
    ManualAttachment attachment,
  ) async {
    if (!ManualAttachment.isValidRelativePath(attachment.relativePath)) {
      return AttachmentOpenStatus.missingFile;
    }
    try {
      final code = await _api.openAttachment(
        attachment.relativePath,
        attachment.mimeType,
      );
      return switch (code) {
        'ok' => AttachmentOpenStatus.ok,
        'missing_file' => AttachmentOpenStatus.missingFile,
        'no_app' => AttachmentOpenStatus.noApp,
        _ => AttachmentOpenStatus.failed,
      };
    } on PlatformException {
      return AttachmentOpenStatus.failed;
    } on MissingPluginException {
      return AttachmentOpenStatus.failed;
    }
  }

  Future<int> deleteFiles(Iterable<String> relativePaths) async {
    final validPaths = [
      for (final path in relativePaths.toSet())
        if (ManualAttachment.isValidRelativePath(path)) path,
    ];
    if (validPaths.isEmpty || _isUnmockedTestMethod('deleteAttachmentFiles')) {
      return 0;
    }
    try {
      return await _api.deleteAttachmentFiles(validPaths);
    } on PlatformException {
      return 0;
    } on MissingPluginException {
      return 0;
    }
  }

  Future<bool> deleteAllAttachments() async {
    if (_isUnmockedTestMethod('deleteAllAttachments')) return false;
    try {
      return await _api.deleteAllAttachments();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<AttachmentSingleResult> _invokeSingle(
    Future<ChannelAttachmentPayloadDto?> Function() invoke, {
    required String defaultFailureMessage,
  }) async {
    try {
      final raw = await invoke();
      if (raw == null) return const AttachmentSingleResult();
      final attachment = _parseChannelAttachment(raw);
      return AttachmentSingleResult(attachment: attachment);
    } on PlatformException catch (error) {
      return AttachmentSingleResult(
        issue: _mapPlatformIssue(error.code),
        message: _friendlyErrorMessage(error, fallback: defaultFailureMessage),
      );
    } on MissingPluginException {
      return const AttachmentSingleResult(
        issue: AttachmentPickIssue.failed,
        message: '当前平台暂不支持此附件操作',
      );
    } on FormatException {
      return const AttachmentSingleResult(
        issue: AttachmentPickIssue.invalid,
        message: '附件信息格式无效，未添加',
      );
    }
  }

  ManualAttachment _parseChannelAttachment(ChannelAttachmentPayloadDto raw) {
    final addedAtIso = DateTime.fromMillisecondsSinceEpoch(
      raw.addedAtMs,
      isUtc: true,
    ).toIso8601String();
    return ManualAttachment.fromJson({
      'id': raw.id,
      'kind': raw.kind,
      'name': raw.name,
      'relativePath': raw.relativePath,
      'mimeType': raw.mimeType,
      'sizeBytes': raw.sizeBytes,
      'addedAt': addedAtIso,
    });
  }

  AttachmentPickIssue _mapPlatformIssue(String code) => switch (code) {
    'file_too_large' => AttachmentPickIssue.tooLarge,
    'no_camera' => AttachmentPickIssue.noCamera,
    'file_busy' => AttachmentPickIssue.busy,
    'file_invalid' => AttachmentPickIssue.invalid,
    _ => AttachmentPickIssue.failed,
  };

  String _friendlyErrorMessage(
    PlatformException error, {
    required String fallback,
  }) {
    final msg = error.message?.trim();
    if (msg != null && msg.isNotEmpty) return msg;
    return switch (error.code) {
      'file_too_large' => '单个文件不能超过 20 MB',
      'no_camera' => '未找到可用的相机应用',
      'file_busy' => '上一次附件操作仍在进行，请稍候',
      _ => fallback,
    };
  }
}

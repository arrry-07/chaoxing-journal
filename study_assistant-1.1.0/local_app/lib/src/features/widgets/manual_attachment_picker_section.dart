import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../../services/manual_attachment_service.dart';
import 'journal_grouped_card.dart';
import 'manual_attachment_gallery.dart';

class ManualAttachmentPickerSection extends StatefulWidget {
  const ManualAttachmentPickerSection({
    super.key,
    required this.attachments,
    required this.service,
    required this.busy,
    this.rootPath,
    this.statusHint,
    required this.onCapturePhoto,
    required this.onPickImages,
    required this.onPickFile,
    required this.onRemove,
  });

  final List<ManualAttachment> attachments;
  final ManualAttachmentService service;
  final bool busy;
  final String? rootPath;
  final String? statusHint;
  final VoidCallback onCapturePhoto;
  final VoidCallback onPickImages;
  final VoidCallback onPickFile;
  final ValueChanged<ManualAttachment> onRemove;

  @override
  State<ManualAttachmentPickerSection> createState() =>
      _ManualAttachmentPickerSectionState();
}

class _ManualAttachmentPickerSectionState
    extends State<ManualAttachmentPickerSection> {
  String? _openingFileId;

  Future<void> _openFile(ManualAttachment attachment) async {
    if (widget.busy || _openingFileId != null) return;
    setState(() => _openingFileId = attachment.id);
    try {
      final status = await widget.service.openAttachment(attachment);
      if (!mounted) return;
      switch (status) {
        case AttachmentOpenStatus.ok:
          break;
        case AttachmentOpenStatus.missingFile:
          showJournalMessage(context, '附件文件已缺失或被清理，无法打开');
        case AttachmentOpenStatus.noApp:
          showJournalMessage(context, '未找到可打开此类型文件的应用');
        case AttachmentOpenStatus.failed:
          showJournalMessage(context, '无法打开附件，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _openingFileId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final attachments = widget.attachments;
    final service = widget.service;
    final busy = widget.busy;
    final rootPath = widget.rootPath;
    final statusHint = widget.statusHint;
    final onCapturePhoto = widget.onCapturePhoto;
    final onPickImages = widget.onPickImages;
    final onPickFile = widget.onPickFile;
    final onRemove = widget.onRemove;
    final journal = Journal.of(context);
    final images = [
      for (final item in attachments)
        if (item.isImage) item,
    ];
    final files = [
      for (final item in attachments)
        if (!item.isImage) item,
    ];
    final totalFull =
        attachments.length >= ManualAttachment.maxAttachmentsPerEntry;
    final imageFull = images.length >= ManualAttachment.maxImagesPerEntry;
    final canAddImage = !busy && !totalFull && !imageFull;
    final canAddFile = !busy && !totalFull;

    return JournalGroupedCard(
      title: '附件',
      padding: const EdgeInsets.all(14),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '图片 ${images.length}/${ManualAttachment.maxImagesPerEntry} · '
              '总计 ${attachments.length}/${ManualAttachment.maxAttachmentsPerEntry} · '
              '单个文件不超过 20 MB',
              style: journal.metadata,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('attachment-add-camera'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: JournalSpacing.md,
                      vertical: JournalSpacing.sm,
                    ),
                  ),
                  onPressed: canAddImage ? onCapturePhoto : null,
                  icon: const Icon(Icons.photo_camera_rounded, size: 18),
                  label: const Text('拍照'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('attachment-add-gallery'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: JournalSpacing.md,
                      vertical: JournalSpacing.sm,
                    ),
                  ),
                  onPressed: canAddImage ? onPickImages : null,
                  icon: const Icon(Icons.photo_library_rounded, size: 18),
                  label: const Text('相册'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('attachment-add-file'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: JournalSpacing.md,
                      vertical: JournalSpacing.sm,
                    ),
                  ),
                  onPressed: canAddFile ? onPickFile : null,
                  icon: const Icon(Icons.attach_file_rounded, size: 18),
                  label: const Text('文件'),
                ),
              ],
            ),
            if (totalFull) ...[
              const SizedBox(height: JournalSpacing.sm),
              Text(
                '已达单条 20 个附件上限，删除部分附件后可继续添加。',
                style: journal.metadata.copyWith(color: journal.ochre),
              ),
            ] else if (imageFull) ...[
              const SizedBox(height: JournalSpacing.sm),
              Text(
                '图片已达 9 张上限，仍可继续添加文档或压缩包文件。',
                style: journal.metadata.copyWith(color: journal.ochre),
              ),
            ],
            if (statusHint != null) ...[
              const SizedBox(height: JournalSpacing.sm),
              Semantics(
                key: const ValueKey('attachment-picker-feedback'),
                liveRegion: true,
                child: Text(
                  statusHint,
                  style: journal.metadata.copyWith(color: journal.ochre),
                ),
              ),
            ],
            if (images.isNotEmpty) ...[
              const SizedBox(height: JournalSpacing.md),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: images.length,
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 120,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 1,
                ),
                itemBuilder: (context, index) {
                  final item = images[index];
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Semantics(
                        button: true,
                        excludeSemantics: true,
                        label: '查看图片 ${item.name}',
                        onTap: () => showAttachmentImageGallery(
                          context,
                          images: images,
                          initialIndex: index,
                          service: service,
                          rootPath: rootPath,
                        ),
                        child: InkWell(
                          key: ValueKey('editor-attachment-image-${item.id}'),
                          borderRadius: JournalRadii.smBorder,
                          onTap: () => showAttachmentImageGallery(
                            context,
                            images: images,
                            initialIndex: index,
                            service: service,
                            rootPath: rootPath,
                          ),
                          child: AttachmentImageThumbnail(
                            attachment: item,
                            service: service,
                            rootPath: rootPath,
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Semantics(
                          button: true,
                          excludeSemantics: true,
                          enabled: !busy,
                          label: '删除图片 ${item.name}',
                          onTap: busy ? null : () => onRemove(item),
                          child: Tooltip(
                            message: '删除图片',
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  key: ValueKey('attachment-remove-${item.id}'),
                                  customBorder: const CircleBorder(),
                                  onTap: busy ? null : () => onRemove(item),
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: Padding(
                                      padding: const EdgeInsets.all(
                                        JournalSpacing.xs,
                                      ),
                                      child: Container(
                                        width: 28,
                                        height: 28,
                                        decoration: BoxDecoration(
                                          color: journal.mediaViewerBg
                                              .withValues(alpha: 0.72),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 16,
                                          color: journal.mediaViewerInk,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
            if (files.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (var i = 0; i < files.length; i++) ...[
                if (i > 0) const SizedBox(height: JournalSpacing.sm),
                Container(
                  key: ValueKey('editor-attachment-file-${files[i].id}'),
                  decoration: BoxDecoration(
                    color: journal.parchment,
                    borderRadius: JournalRadii.smBorder,
                    border: Border.all(color: journal.cardBorder, width: 0.7),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          button: true,
                          enabled: !busy && _openingFileId == null,
                          label: '预览文件 ${files[i].name}',
                          onTap: busy || _openingFileId != null
                              ? null
                              : () => unawaited(_openFile(files[i])),
                          excludeSemantics: true,
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              onTap: busy || _openingFileId != null
                                  ? null
                                  : () => unawaited(_openFile(files[i])),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 48,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    JournalSpacing.md,
                                    JournalSpacing.sm,
                                    JournalSpacing.sm,
                                    JournalSpacing.sm,
                                  ),
                                  child: Row(
                                    children: [
                                      if (_openingFileId == files[i].id)
                                        SizedBox(
                                          width: 19,
                                          height: 19,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: journal.accent,
                                          ),
                                        )
                                      else
                                        Icon(
                                          Icons.insert_drive_file_rounded,
                                          size: 19,
                                          color: journal.accent,
                                        ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              files[i].name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: journal.label,
                                            ),
                                            Text(
                                              _openingFileId == files[i].id
                                                  ? '正在打开…'
                                                  : files[i].formattedSize,
                                              style: journal.metadata,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        key: ValueKey('attachment-remove-${files[i].id}'),
                        tooltip: '删除文件',
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        onPressed: busy ? null : () => onRemove(files[i]),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: journal.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ],
    );
  }
}

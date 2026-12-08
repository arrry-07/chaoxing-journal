import 'package:flutter/material.dart';
import '../../app/journal.dart';
import '../../app/transient_feedback.dart';

import '../../domain/update/app_update_controller.dart';
import 'update_dialog.dart';

class AppUpdateScope extends InheritedWidget {
  const AppUpdateScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final AppUpdateController controller;

  static AppUpdateController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppUpdateScope>()?.controller;

  static AppUpdateController? readOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppUpdateScope>()?.controller;

  @override
  bool updateShouldNotify(AppUpdateScope oldWidget) =>
      oldWidget.controller != controller;
}

class UpdateDownloadBanner extends StatelessWidget {
  const UpdateDownloadBanner({super.key, required this.controller});
  final AppUpdateController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      if (!controller.showBanner) return const SizedBox.shrink();
      final progress = controller.progress;
      final label = controller.downloading
          ? '${controller.message}${progress == null ? '' : ' · ${(progress * 100).floor()}%'}'
          : controller.message;
      return JournalFloatingBanner(
        padding: const EdgeInsets.fromLTRB(
          JournalSpacing.lg,
          JournalSpacing.md,
          JournalSpacing.md,
          JournalSpacing.sm,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final journal = Journal.of(context);
            final status = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: !controller.downloading,
                  child: Text(
                    label,
                    style: journal.metadata.copyWith(color: journal.ink),
                  ),
                ),
                if (controller.downloading) ...[
                  const SizedBox(height: JournalSpacing.sm),
                  LinearProgressIndicator(value: progress, minHeight: 3),
                ],
              ],
            );
            final actions = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => showUpdateDialog(
                    context,
                    controller,
                    refreshOnOpen: false,
                  ),
                  child: Text(
                    controller.phase == UpdatePhase.ready ? '安装更新' : '查看进度',
                  ),
                ),
                if (!controller.busy)
                  IconButton(
                    tooltip: '稍后再说',
                    onPressed: controller.hideBanner,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
              ],
            );
            if (constraints.maxWidth < 400 ||
                MediaQuery.textScalerOf(context).scale(14) > 21) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  status,
                  const SizedBox(height: JournalSpacing.xs),
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: status),
                const SizedBox(width: JournalSpacing.lg),
                actions,
              ],
            );
          },
        ),
      );
    },
  );
}

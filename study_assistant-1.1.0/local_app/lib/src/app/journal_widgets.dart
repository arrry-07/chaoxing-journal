part of 'journal.dart';

/// Caps system text scaling for primary tab titles so every tab title keeps
/// the same size and never needs scale-down fitting.
class JournalTabTitleScale extends StatelessWidget {
  const JournalTabTitleScale({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: Journal.tabTitleMaxScale,
    child: child,
  );
}

class JournalHeading extends StatelessWidget {
  const JournalHeading(
    this.title, {
    super.key,
    this.bookTitle = false,
    this.trailing,
    this.trailingWidth = 48,
  });
  final String title;
  final bool bookTitle;
  final Widget? trailing;
  final double trailingWidth;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Semantics(
      header: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: bookTitle
                ? JournalTabTitleScale(
                    child: Text(title, style: journal.tabTitle),
                  )
                : Text(
                    title,
                    style: journal.pageTitle.copyWith(
                      fontSize: 28,
                      height: 1.28,
                    ),
                  ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: JournalSpacing.sm),
            trailing!,
          ],
        ],
      ),
    );
  }
}

// Map subject keywords to quiet single-tone linear icons.
final _courseIconRules = <(RegExp, IconData)>[
  (RegExp(r'数|微积分|代数|几何|概率|统计|离散'), Icons.functions_rounded),
  (RegExp(r'物理|力学|电磁|光学|天文|电路|模电|数电'), Icons.bolt_rounded),
  (RegExp(r'化学|生物|医学|实验|药'), Icons.science_rounded),
  (
    RegExp(r'计算机|信息|安全|软件|数据|程序|编程|算法|网络|人工智能|AI|ai|Python|Java|C\+\+'),
    Icons.terminal_rounded,
  ),
  (RegExp(r'英语|外语|口语|听力|语言|写作|语文|文学'), Icons.translate_rounded),
  (RegExp(r'史|纲要|马原|毛概|习概|思政|政治|法|哲学|思想'), Icons.account_balance_rounded),
  (RegExp(r'制图|机械|工程|建筑|设计|艺术|音乐|美术|影视'), Icons.architecture_rounded),
  (RegExp(r'经济|管理|金融|会计|市场|财务'), Icons.trending_up_rounded),
  (RegExp(r'体育|运动|健美|武术|篮球|足球|游泳'), Icons.directions_run_rounded),
];

IconData courseIconFor(String name) {
  for (final (pattern, icon) in _courseIconRules) {
    if (pattern.hasMatch(name)) return icon;
  }
  return Icons.menu_book_rounded;
}

class CourseMark extends StatelessWidget {
  const CourseMark(this.name, {super.key, this.size = 28, this.color});
  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Center(
          child: Icon(
            courseIconFor(name),
            size: (size * 0.72).clamp(18.0, 22.0),
            color: color ?? journal.ink,
          ),
        ),
      ),
    );
  }
}

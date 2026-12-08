/// 长沙理工大学（CSUST）校园只读查询纯 Dart 客户端包（零 Flutter 依赖）。
///
/// 调用方必须遵守的核心不变量：
/// 1. 周日首列动态表头映射：周课表解析必须按校方返回的实际表头列映射星期，
///    不得硬编码周一为首列，防止周日首列课表整体错位一天。
/// 2. 校园会话代次绑定围栏：校园认证与各子源查询必须绑定当前校园绑定代次，
///    解绑或换绑后迟到响应一律丢弃，且不得复用学习通账号会话。
/// 3. 零 Flutter 依赖与显式时钟：协议层不依赖 Flutter/Android 宿主，
///    时间换算统一遵循北京时间语义与调用方注入时钟。
library;

export 'src/campus_auth.dart';
export 'src/campus_card_api.dart';
export 'src/campus_education_api.dart';
export 'src/campus_http.dart';
export 'src/campus_markup.dart';
export 'src/campus_mooc_api.dart';
export 'src/campus_physics_api.dart';
export 'src/campus_time.dart';

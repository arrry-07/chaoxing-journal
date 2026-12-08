/// 学习通多源采集与协议解析纯 Dart 客户端包（零 Flutter 依赖）。
///
/// 调用方必须遵守的核心不变量：
/// 1. 读取失败 ≠ 零作业：网络错误、解析失败、429/9010 或熔断触发时必须保留已有本机课业快照，
///    严禁将失败结果视为空列表覆写快照。
/// 2. 9010 与断路器止损退避：命中 9010/风控或断路器开启后立即停止下游并发采集，
///    并按 `chaoxing_request_policy` 退避，禁止忽略止损信号继续高频请求。
/// 3. 会话代次与 Cookie 域校验：浏览器人工验证回写必须核对当前会话代次与允许的 Cookie 域，
///    过期代次或越域 Cookie 一律丢弃，防止跨号串写。
/// 4. HTML 与 UTF-16 安全处理：文本清洗与截断统一经 `journal_core` 的 `chaoxing_html_text`
///    解码实体并过滤孤立代理项，避免截断破坏表情或生僻字。
library;

export 'src/chaoxing_ai_practice_parser.dart';
export 'src/chaoxing_api_parser.dart';
export 'src/chaoxing_assignment_parser.dart';
export 'src/chaoxing_chapter_parser.dart';
export 'src/chaoxing_classroom_parser.dart';
export 'src/chaoxing_exam_parser.dart';
export 'src/chaoxing_exam_visibility.dart';
export 'src/chaoxing_local_client.dart';
export 'src/chaoxing_notice_parser.dart';
export 'src/chaoxing_param_helper.dart';
export 'src/chaoxing_request_policy.dart';
export 'src/chaoxing_sync_diagnostics_exporter.dart';
export 'src/sync_evidence_accumulator.dart';
export 'src/sync_timing_recorder.dart';

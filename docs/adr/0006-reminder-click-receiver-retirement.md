# ADR-0006 旧提醒点击接收器退役条件

状态：已采纳（2026-12-04）

## 背景

正式版从 1.6.72+54 起通过 `ReminderClickActivity` 接收新通知。保数据升级后，系统中已排程的旧通知可能继续持有指向 `ReminderClickReceiver` 的 PendingIntent。

## 决策

保留兼容 Receiver。稳定更新通道达到 1.99.0 或更高版本后，再发布至少两个正式版本并满 30 天，才进入退役。动手前先迁移三个 Intent 常量、调用方和契约测试，再删除 Receiver 和 Manifest 注册。以[验证规则](../ai-workflow/VALIDATION.md)为执行依据。

## 被否决的方案

仅凭新通知已走 Activity 就立即移除 Receiver，会破坏已排程旧通知的点击路径。手动更新通道的版本不能替代稳定通道覆盖和留存时间。

## 后果

以稳定清单实际晋升为计时起点。2.0.0 发布时稳定清单仍为 1.95.0+150，退役计时尚未开始。退役前继续验证老通知保数据覆盖后的点击兼容。[当前通道状态](../ai-workflow/PROJECT_STATE.md)

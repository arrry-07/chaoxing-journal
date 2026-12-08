# 霞鹜文楷屏幕阅读版

应用内置离线字体霞鹜文楷屏幕阅读版。默认文楷用于标题、正文、输入框、导航和弹窗等界面角色，也可以在「我的 → 外观与交互 → 显示与小组件 → 字体」选择系统字体。

- 原始字体：[LXGW WenKai Screen v1.530](https://github.com/lxgw/LxgwWenKai-Screen/releases/tag/v1.530)，文件 LXGWWenKaiScreen.ttf，未修改、未裁剪。
- SHA256：ABD13364163E3CD84372B333F2FDCEE9EFB848634668F1C0CE5788DCD059EE61。
- 实际字重 400，包含 47,883 个 Unicode 映射。引入时检查的 458 个汉字均有字形。强调文字由 Flutter 按请求字重绘制。
- SIL OFL 1.1许可保存在 OFL-WenKai.txt，并在应用开源许可页注册。保留作者版权与字体内部名称，不联网加载。
- 原Noto正文、粗体、宋体资产及旧许可已移入本地忽略的artifacts/archive/fonts，不再打包。

字体渲染回归覆盖 `RichText` 样式、`EditableText` 字体继承和系统字体切换。字体原始文件约 24.9 MiB。[字体测试](../../test/guards/font_role_contract_test.dart)

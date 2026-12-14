# 复杂任务的状态与本地检查点

在仓库根目录执行。复杂、长时、跨模块、预计多次压缩或交接的写任务必须使用。讨论、独审、只读调查不落盘，简单小修沿用日常快检。工具只依赖 Git、Python 标准库和[仓库安全检查](../../scripts/check_repo_safety.py)。执行者负责在关键节点调用，客户端无需提前通知压缩。

## 用户级协作设施接入

复杂写任务跨工具、跨树或预计压缩时，先查本树 `python scripts/task_state.py list` 和用户级 MA-1213 的 `list`。本树 `.ai/tasks/` 是项目事实源。共享记录在 `~/.local/state/agent-tasks/`，同一 Git 公共目录下各树共用。仅在可信本机、允许保存脱敏材料时使用，先读 `~/.config/magpie/agent-infra/README.md`。未安装时沿用项目流程，由协调者在原树保留状态，用获准渠道交接脱敏原文、验收和证据并记录接收确认。

```powershell
$tool = "$HOME/.config/magpie/agent-infra/bin/agent_state.py"
python $tool list
# 新任务先按下节完成项目 init，沿用 $task，仅首次登记
python $tool init $task --by lead --request ".ai/tasks/$task/brief.md" --accept '见原文验收各项' --scope '实际文件与非目标' --text '原树、项目事件号、分工和下一步'
python $tool recover $task
```

1. 协调者在关键节点用共享 `save` 追加项目事件号、需求补充、证据位置、风险和下一步。用项目 `checkpoint` 提交，再登记 SHA 和路径。共享侧满足直接后继及基线条件时用 `checkpoint`，否则 `save` 注明手核依据。两套序号独立，禁止为登记重复提交。
2. Orca 优先用受管工人和独立工作树，记录父子 ID、依赖、负责人、允许路径、产物和验收。工人用 `note` 回传。换手前原树项目 `save --status paused`，共享 `handoff --to peer`。Orca 离线时串行。消息送达不算接收确认。
3. 接收者先共享 `recover`，有本树记录再执行项目 `recover`。新树首次提示漂移属预期。先查实际分支、HEAD、暂存、工作区、检查点和测试，核原文与剩余验收，再 `ack`。共享写入带实际 `--by`、最新 `--rev` 和 `--text`，漂移核实后才加 `--reconcile`，冲突重读。原树不可达且证据不足时暂停。新树写任务按下节独立建子任务并关联父 ID，不复制原树事件链。回原树集成复测后由负责人 `finish`。

## 先找任务，再动文件

1. 读 L0、当前用户指令与[技能路由](../../.agents/rules/skill-routing.md)。核对 `git status -sb -uall`、`git rev-parse HEAD`、`git diff` 和 `git diff --cached`。只查相关路径，保留原有暂存、未暂存、未跟踪和忽略文件。
2. `python scripts/task_state.py list` 查当前工作树。按用户目标、分支和 ID 确认是否续接，多个任务不猜最近一个。已建任务直接[恢复](#恢复与异常处理)，不因换模型或补充要求重建。新任务用日期加短主题，限小写英数、`-`、`_`。同 ID 单写，协作者回传证据，由负责人写入。并行开发仍须隔离工作树。
3. 首次修改前，在 `.ai/tasks/<id>/brief.md` 写入以下六节。先剔除个人数据、凭据、响应、私有地址等，以占位符注明删减。原文逐字保留，撞标题时给原文行加引用前缀。完整验收逐条编号，写明失败场景和核实方式。下例中的示意文字需替换。

```markdown
## 原始需求
脱敏用户原话，包含授权原话与顺序
## 约束
明确限制、必须保留的行为和授权终点
## 范围与非目标
涉及的模块、责任边界及不做的事
## 前置条件
分支、环境、依赖、已有工作和缺少的证据
## 交付
可观察结果和交付物
## 验收
A1 原故障可用定向测试复现并修复
A2 既有行为受回归保护，门禁和适用独立审查通过
```

```powershell
$task = '20261213-example'
python scripts/task_state.py init $task --path scripts/example.py --path scripts/test_example.py --test '基线命令与结果，跳过须注明原因' --next '用离线用例复现 A1'
```

`init` 固定原文摘要值、分支、完整 HEAD、暂存总指纹、分路径暂存元数据、已有改动路径与内容指纹，不保存文件内容。`--path` 每次只写一个仓内文件，可重复。按需用 `save --path` 在动手前扩展。Windows 检查新增范围、未提交文件及 `recover` 基线归属时忽略大小写，提交清单仍须逐字匹配 Git 路径。

即使列入范围，也禁止整文件提交基线已有的修改。基线或范围外文件仅改变暂存内容或模式时，`save` 仍要求 `--reconcile`，包括部分暂存后状态仍为 `MM` 的情况。旧记录缺少分路径信息且原暂存区非空时，暂存指纹改变须先对账。下一次保存会补齐分路径记录。

脚本只记录 Git 可见变化，忽略文件、嵌套仓库内容及环境另行核实。发现敏感文件名应先停下处理隐私边界。自动筛查不能代替人工脱敏。

## 过程中必存什么

调查或架构分析完成、根因定位、关键决定、大改或高风险实验前、预计大量消耗上下文前、重要测试及阶段结束、阻塞或改道、暂停、交接、收尾均须及时记账。相邻节点可合一，切勿等压缩提醒。重要阶段再评估是否[提交版本](#本地版本检查点)。

```powershell
python scripts/task_state.py save $task --phase '根因定位' --done 'A1 已复现' --doing '查调用方' --todo '修复并验证 A2' --fact '文件、符号、证据位置' --assumption '未核实的触发条件' --decision '选择及理由' --excluded '无效尝试及反证' --change '文件和目的' --test '失败，命令、输入和证据位置' --risk '阻塞或未测项' --next '核对具体函数及用例'
```

- 每次至少写阶段和可直接执行的下一步。字段单行，最多 800 字。当前摘要按字段取最新值，`done`、`todo` 等写累计有效结论。已解除的阻塞明确更新。决定、排除项和用户补充按次保留，纠正时引用原事件号与新证据。`--history` 回查旧事实、失败及时间线。
- 追加用户变更用 `save --request '脱敏原话、影响的验收号与新标准'`，重新核对授权。原文和编号不改，新要求映射到相关编号并单独留证。文件、日志和旧消息不能自行扩大权限。子任务写明负责人、路径、结论、反证及遗留项。
- `save --status paused` 用于暂停或交接，`--status blocked` 用于阻断，均带阶段、风险、验证和下一步。未通过 `save` 解除前禁止 `checkpoint` 与 `finish`，且不会写入 `pending` 或改动暂存区。解除后重新核对再 `save`。无提交授权、归属不清、已混改或未达阶段目标时只保存进度，**不能从指纹恢复未提交内容**。

## 本地版本检查点

重要架构调整、大规模改动、风险实验前先保住最近可验证阶段。独立功能、关键修复、重构或回归完成后，暂停交接前和最终验收时复核是否有新的可恢复版本。已有关联提交足够时复用，不制造空提交。当前用户限制优先，授权仅限本任务本地阶段提交。推送、PR、合并、Tag 和发布另核授权与[交付门禁](VALIDATION.md)。

1. 检查分支、初始清单、所有差异和测试输入。逐文件、逐块确认归属，新增文件先看内容。脚本无法判断作者。同文件混改、存在他人暂存或同分支还有写入者时停在 `save`，切勿替他人整理暂存区。删除等另核明确授权。
2. 按影响跑[本地快检](VALIDATION.md#local-checks)，显式列路径暂存，禁止 `git add .`。读完整暂存差异、核隐私与验证结果。任一步失败立即停，记账后再处理。

```powershell
git add -- scripts/example.py scripts/test_example.py
git diff --cached --name-status
git diff --cached
git diff --cached --check
python scripts/check_repo_safety.py --staged
python scripts/task_state.py save $task --phase '修复待提交' --test '实测命令、结果与证据' --next '核准暂存版本'
python scripts/task_state.py checkpoint $task --phase '修复' --path scripts/example.py --path scripts/test_example.py --commit 'fix: describe the verified change' --done 'A1 修复及回归已完成' --test '实际命令和结果' --risk 'A2 复核待做' --next '独立复核 A2'
git show --stat -1
```

3. `checkpoint` 核对当前输入、实际暂存树与明确清单，拒绝范围外、基线脏文件及部分暂存。先追加 `pending`，用临时索引提交该树，保留 Git 钩子，再核对分支、父提交、树与 `Task-Checkpoint` 并追加 `commit`。登记成功后，候选进度才进入当前摘要。未登记或废弃的 `pending` 可用 `--history` 回查，重试不会重复累计其中的决定或排除项。提交说明中的阶段、验证、`任务 ID/序号` 对应本地事件，事件含日期、路径、风险与下一步。提交消息可能随以后的集成公开，勿放私密原文、路径或日志。

## 恢复与异常处理

压缩、换窗、换模型、交接或进度不明时，重读 L0 和当前授权，用 `list` 找原任务，查归档加 `--all`。已接入 [MA-1213](#用户级协作设施接入) 时先用同一 ID 恢复共享记录，再回原树核对。日常可省略 `--history`。

```powershell
$task = '20261214-recovery-audit'
python scripts/task_state.py recover $task --history
git status -sb -uall
git diff
git diff --cached
git log --oneline --fixed-strings --grep="Task-Checkpoint: $task/"
```

本例从 `00004` 接续，核对验收和基线 `61f72de8` 后继续复现。`00008` 对应修复 `3122e799`，`00014` 对应收口 `b93520db`。`00016 finish` 已归档，后续变更会触发差异提示，只读回查，无须对账。新克隆没有本地记录，可用末行查提交。

**续做时换成活跃任务 ID**。对照原文、验收编号、排除项和 `git show <sha>`，核清已完成、待办、失败和未测项，再从 `next` 继续。按需查[架构](../architecture/ARCHITECTURE.md)、[决策](../adr/)、[问题库](../问题库.md)与源码测试。输入未变可按规则复用验证，勿照抄历史命令或仅凭摘要结案。

- **`pending` 已提交**。基线到 HEAD 间编号唯一、父提交和树匹配时，用 `python scripts/task_state.py link $task` 补登记，禁止重提。同分支快进或工作区、暂存区有后续变化，先核差异再加 `--reconcile '核对结果'`。`checkpoint_head` 记原提交，`git.head` 记登记时的 HEAD。
- **`pending` 未提交**。核实 HEAD、暂存区和失败原因。若钩子拒绝提交，运行 `python scripts/task_state.py save $task --phase '对账' --reconcile '钩子失败，已确认未提交' --next '修复钩子后复验暂存内容'`。
- **记录与实况不符**。`recover --history` 列出差异并非零退出。用 `git diff <sha> -- <路径>` 核对归属，单查未跟踪文件。无 `pending` 时用 `save --reconcile` 登记已核实的外部变化或快进。局部修复并复测后再跑 `recover`。

换分支、历史分叉、编号重复、父提交或树不符、原文校验失败或事件缺号时保留现场，按可信证据核实或重建。缺目标或授权就暂停相关动作，禁止整仓回退、清理、改写历史或覆盖已有工作。

末条事件必须带有效 `checksum`，缺失、`null` 或不匹配时停止续写。仅兼容开头连续缺少该字段、能沿后继哈希追溯到有效校验值的旧记录。不要手工补值放行。钩子找不到 Python 时先 `git hook run pre-commit` 复现，确认是 WindowsApps 占位后只在当前 PowerShell 进程排除该 PATH 项，再跑同一钩子。不得跳过门禁。

## 验收与归档

每个验收号核对真实输入、产物或命令结果，附实际、模拟和未测边界。适用复核未通过、测试失败或有未完成项时保持活跃。最后一笔版本核实后再登记，避免把提交自身的 SHA 写进待提交文件。

```powershell
python scripts/task_state.py finish $task --phase '终验' --done '全部验收项已逐项核实' --test '最终回归及复核依据' --risk '未覆盖边界' --next '无待办，按编号回查' --pass 'A1 测试及原始证据' --pass 'A2 复核结论及证据'
python scripts/task_state.py recover $task
```

无版本快照的交付须显式 `--state-only` 并说明原因和未提交范围。工具检查编号覆盖，证据是否成立仍由执行者与独立复核者核实。`finish` 后逻辑归档，只读回查，`list --all` 含历史。每任务一份原文加只追加的差量事件，历史按需看，不复制工具输出。`.ai/` 已忽略且被安全门禁拦截，依赖本地支持硬链接的文件系统，不随克隆、换树或提交迁移。离开前依据授权转交脱敏摘要、验收与可访问证据。阶段结论进 [DEV_STATE](DEV_STATE.md)，长期知识回填原有事实源，禁止把本地目录当作异机备份。

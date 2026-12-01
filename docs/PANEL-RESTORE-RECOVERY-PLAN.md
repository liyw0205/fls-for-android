# 备份恢复与现场维护的跨重启恢复

2026-12-01 最新 APP 为 `1abae2d05690946e158e78fa79b9cd2e7a6b2a04` /
`0.1.153+167`，实际 HTTP 固定 FLS `17311bb4e70aa79345ae3aa209fe9b457c57396a`
/ `20261201.10`（241）。Android `46557844160` 终态成功：全部 2574 项、R3
180 项专项、R1/R2 各 108 项、20 份真实 HTTP 文件和 arm64 APK 通过，正式发布
跳过。新增 32 帧完整性检查及全部 8 张联系图有限实际审阅完成，准确产物见
[验收清单](APP-RENDERING-ACCEPTANCE.md)。四条 R3 的 scripts-only 自动化已通过；
data 事务的 APP 独立恢复入口及新端配对尚未完成，不能关闭整个 R3 或全量备份恢复。

后端接续 `6987647` / `20261201.12`（243）已推送 `develop`，提交前授权和受限
请求认证已实现；新增双平台授权专项及三次实际打包成功，Native `46572395810`
完整回归已终态 22/22 成功。APP 产品及当前 20 份配对 pin 保持上段基线，接续导航与真实
HTTP 点击退出条件见[data 方案](PANEL-DATA-RECOVERY-AUTH-PLAN.md)。

后端 `17311bb` 的 Native `46553965189` 终态为 20 成功、1 取消：Linux 长回归
推进至 94% 时触及 25 分钟上限。`db8500c840b7e57c3777efac3d1793d28d7c9bfc`
仅拆分该工作流，业务代码与 APP 固定端完全相同；Native `46557841857` 已终态
22/22 成功。原 80 份 Linux 文件逐项核对保留一次，拆为备份/任务 51 份（641 项、
760 子用例）及脚本/在线 29 份（616 项、1 skipped、470 子用例），分别约 9/11
分钟。其余 job 定义不变，不增加超时或删断言。产品 `17311bb` 三次实际打包
`46553965191`/`46553965193`/`46553965183` 已成功；`db8500c` 三打包 workflow
仅版本检查成功，实际打包和发布均 skipped，不能计作重新打包。

失败链保留：`13a7ba6` / `46555544033` 的 R3 为 150/30；`.153` 修正遮盖后
加载状态及 guard/能力夹具后，`08e6c82` / `46556844876` 的前置回归 36/5。
五项均为归档确认替换 manager 后，新页面流式 HTTP 尚未完成就等待动画结束。
`1abae2d` 明确等待新页面的初始文件结果，再执行原查询等待；没有放宽迟到回包、
零额外 POST、零自动当前查询或 401 隔离断言。新前置 41 项及最终全量均通过。
后端提交前授权、准确端点和锁内复核已由文首 `.12` 接续，下一批完成
[data 认证恢复方案](PANEL-DATA-RECOVERY-AUTH-PLAN.md) 的 APP 独立恢复入口与配对，
再推进其他 M5、全量 M6/M7 和用户手测。

上一完整配对为 APP `0d02e77ff24627beca261100f5c341f8cfeac70e` /
`0.1.151+165` 与 FLS `9434d6500204b183bec9f54dc7eee0a44957701a` / `.8`。
Android `46541561125` 终态成功：R1/R2 各 108 项专项、全部 2422 项、19 份固定
后端的实际 HTTP 文件及 arm64 APK 通过，正式发布跳过。新增 48 帧基础检查和
全部 16 张联系图有限实际审阅完成，产物与边界见[验收清单](APP-RENDERING-ACCEPTANCE.md)。
R1/R2 六条自动化闭合，备份 15 条写入口中 11 条已配对，剩余 R3 四条；其他
M5、全量 M6/M7、固定签名/覆盖升级和用户手测继续推进，不合并发布。

历史清理窗口候选：APP `0.1.150+164` 的全部 18 份当前 HTTP 测试
及工作流固定 FLS `a33aa1c971cbec128661f11f662c5d262260bc5b` /
`20261201.7`（238）。新增真实 Cookie/CSRF 清理门控：租约持有期间当前恢复仍为
`committing/active=true`，显式释放后再检查恢复终态并只发送一次调度器重载。
三条 R1 入口当时待验，已由文首最终候选闭合。

固定 `.7` 后端 Native `46529626646` 已全 21 jobs 成功：Linux 完整回归 1256
passed、1 skipped、1226 subtests，备份原结果双平台各 116 项（Linux 222、Windows
221 子用例）。Module/Desktop 实际打包成功；EXE API 限流由仅打包修正 `ffad5a1`
及 `46530448757` 实际构建/安装验证成功，正式发布跳过。Android `46529703250`
终态失败：R1 专项 102 通过、6 项替换 manager 查询超时，三个实际 HTTP 通过，
完整测试/APK 未执行。`a0469be` 驱动 widget 异步查询后六项前置回归成功；最终
`0d02e77` 的完整专项/全量/APK 成功，未放宽原结果、精确 POST 或零当前 GET 断言。

R2 后端 `9434d6500204b183bec9f54dc7eee0a44957701a` / `20261201.8`（239）
已推 `develop`。Native `46534626746`，Module `46534626742`、Desktop
`46534626748`、EXE `46534626757` 均终态成功，其中 Native 全 21 jobs 成功，
正式发布跳过。存储四协议合跑 32 passed、1 平台 skipped、102 subtests；新增/相关六
文件回归 61 passed、126 subtests，另外八个旧原生后续处理场景 8 passed、2 subtests。
这些测试集合存在重叠，不相加为全部测试数；当时 R2 三条尚未关闭，现已由文首
最终 APP 配对完成自动化验证，整体 Goal 继续开放。

APP `530da67` / `0.1.151+165` 已接 `backup_followup` 严格八字段 DTO、能力服务、
五字段手机索引、发送前持久登记/生命周期门禁及迟到响应隔离。原生备份页和统一
恢复页复用原结果/明确当前查询，区分安装受理、清理意图受理、资源已清理；当前
operation_id 更换不归因原请求，丢响应不自动查询当前记录或重发。19 份当前 HTTP
配对固定 `.8`，旧后续协议固定 `a33aa1c`，旧恢复 `6efd7df` 和最旧 `ec318d8`
保持固定。新夹具自测新端八场景/旧端四场景通过：真实 Cookie/CSRF、实际 scheduler
调用和受监管子进程、资源删除、租约释放、三种结果发布失败及跨进程清理意图。
跨进程场景在释放 owner 前后查询同一原结果并核对字节不变；损坏当前记录后原结果
仍可读。补充 pending/broken store、能力错误及目标混淆门禁测试。首轮
`46540613968` 与中间 `46540992528` 同为 R2 专项 90/18，非法 null 输入夹具被
推断为非空 Map，以及替换页异步未完成，造成六项类型错误和十二项等待超时。
`0d02e77` 修正 nullable 夹具及明确等待新页控件，另使 late capability401 真正
返回 401；十八项前置、完整专项、全量/API/APK 及本批有限画面审阅均通过。

上一 APP `c2320ed` / `.149` 的 Android `46526234854` 终态失败：旧预检查专项
54 通过、1 失败；真实备份配对在调度器重载收到意外 409，新增 R1 专项、全量测试
和 APK 均未执行。原失败没有记录响应错误码，不能把历史响应体视为已查获。
受控复现证明同类窗口：持久记录已是 restored，清理尚未完成且原租约仍持有，GET
却返回 inactive，随后重载实际返回 `restore_busy`。普通两归档 Cookie 探针通过，
修复前确切 `fc986f6` 在新增门控回归中失败，支持清理时序为实际缺陷。

FLS `.7` 只调整公开状态的完成边界，保留已有严格字段组合和持久目录结果；本机
运行标记清除与租约释放共用锁。人工确认及目录现场处理按实际动作标注租约身份，
避免复用旧 restore 身份造成误判。相关回归 104 项/230 子用例通过，另新增完成
状态/身份专项与发布说明 6 项/11 子用例通过。原 `.6` Native `46525864387` 终态
20/21 jobs 成功，一项 Windows storage busy 在 97% 时达到十分钟时限而取消，
此前 290 项/423 子用例通过、1 skipped；`.7` 将同专项预算改为十五分钟，不删测试。
原 `.6` Module/Desktop/EXE 三打包成功，正式发布跳过，不能称 Native 完整通过。

2026-12-01 R1 修正候选：APP `0.1.149+163` 接续三动作独立原结果、五字段索引、
确认与发送门禁、原生原结果/当前恢复及统一恢复入口。全部 18 份新端 HTTP 测试
固定 FLS `fc986f6ff94fcca6f3e75f4c51379ad21206b759` / `20261201.6`（237）；
上一协议 `6efd7df` 和未开放恢复的 `ec318d8` 保持固定。本候选尚未完整验证，
三条入口暂不关闭，备份剩余十条和全量 M5/M6/M7 继续开放。

上一 APP `6cd7976` / `0.1.148+162` 的 Android `46522831634` 终态失败：恢复
专项 86 通过、22 失败，后续全量测试/APK 未执行。十二项 manager 替换等待未
完成真实异步响应，八项断言误将合法 POST 算作当前 GET；另两项真实 HTTP 暴露
脚本事务 prepared 时的 Cookie 认证阻断及上一协议的相同限制，不能全归为测试问题。
修正测试等待和 GET 过滤后保留零额外 POST、迟到回包隔离及精确动作次数断言。

FLS `.6` 只为认证配置和只读原生会话显式允许未影响 data 的脚本事务，仍持有共享
目录租约；普通读写、会话写入、数据事务、坏事务和锁升级继续阻断。新增无环境
Token、Cookie/CSRF、安装身份、验证/过期/凭据变更、损坏事务和嵌套访问回归。
本机相关 135 项/161 子用例及另增嵌套访问 1 项通过；修复前确切 `6a972e7`
重新运行新增 Cookie 测试仍为 503。Native `46525864387` 和三打包正在验证。

FLS `6a972e7ad722ed79bd27defede1c5ced4b86eb65` 的 Native `46519706422` 已终态
21/21 jobs 成功；Linux 完整回归 1256 passed、1 skipped、1226 subtests，双平台
备份原结果专项各 108 项（Linux 206、Windows 205 子用例）。Module `46519706412`、
Desktop `46519706630`、EXE `46519706362` 实际打包成功，正式发布跳过。
前一 R1 后端 `9296e6f` / `.4` 的 Native `46514565988` 为 20/21 成功，Linux
1254 passed、1 failed、1 skipped；失败是旧在线安装停止测试假定请求线程先结束
进程。`.5` 以 Event 固定请求先停止和 worker 先停止两种路径，保留真实 SIGTERM、
线程退出和持久终态断言，产品停止逻辑未改；本机相关 119 项/43 子用例通过。

隔离 HTTP fixture 改用真实 Cookie/CSRF 自测：新 `.6` 八场景通过，包含真实归档、
脚本目录提交/回滚/终态收尾、人工声明保存和三动作效果后原结果保存失败。上一
协议五场景中四项实际完成，一项 prepared 脚本返回 panel_storage_busy，验证原
事务、记录和两份目录均未改变；不伪装为旧版恢复成功，也不绕过认证。最旧端能力
404 且 restore_enabled=false。请求在认证前计数，只遮蔽成功 POST 的响应，错误
保持真实；尚不等于 Flutter 配对测试或 Android 用户验收通过。

本方案接续[备份规格](PANEL-BACKUP-PLAN.md)中的预检查上传/取消，覆盖其余十条
写入口。预检查已由 APP `4e14746` / FLS `6efd7df` 的完整 CI/APK 和有限画面审阅
完成自动化配对。源码核对基线为 FLS `6efd7df37d06b95abdd53eca9eb8d1b6e4431511`，实际
后端文件为 `fls_manager/routes/backup/native_api.py`。这是后续实施计划，不能作为
已交付或已验证的证据；其他 M5、全量 M6/M7 与用户手动验收仍在总范围内。

## 复用现状

后端已有持久恢复事务、恢复历史、进程租约、受监管依赖进程，以及独立目录/依赖
现场维护。APP 已有恢复范围与影响确认、恢复进度、后续处理、现场维护和会话内原
请求入口。这批补的是每次写入的独立原结果及 APP 重启后的恢复，不重建已有页面
或事务执行器，也不把当前状态查询当成原请求执行证明。

预检查的 ready 快照可以由显式查询打开既有恢复确认页；打开页面只读取数据。
这不等于恢复提交已实现跨进程恢复，也不允许省略恢复范围、配置影响和依赖确认。

## R1 接口与接入点

R1 采用独立 `backup_restore` 协议，不扩大现有 `backup` 或 `backup_preflight`
的严格动作集合。已新增 `GET /restore-action-capabilities` 和
`GET /restore-action-requests/<request_id>`，路径前缀仍为 `/api/backup/native`。
能力版本为 1，动作集合固定为 `submit`、`resolve`、`recover_directories`，声明独立
原结果、4096 条及单条 16 KiB 上限、不自动淘汰；适用现有认证、安装身份和占用门禁。

公开 DTO 严格为 `request_id`、`kind`、`action`、`state`、`status`、`restore_id`、
`code` 七字段，`kind` 固定为 `backup_restore`。恢复提交的两个 ID 相同；人工确认
和目录处理必须使用独立新请求 ID，并由 `restore_id` 绑定原恢复。内部存储使用与
旧两协议分开的版本和签名域，继续共用有界私有存储及跨进程预留锁。

`POST /restores` 在原六字段上显式增加 `record_result: true`；`resolve` 和
`recover-directories` 在各自旧字段上增加该标记及本次 `request_id`。没有标记时
严格走旧协议；标记或身份类型错误不能静默退回旧协议。输入绑定覆盖原预检查、
归档摘要、规范化范围、依赖/影响确认，或本次人工声明/目录确认，不将这些正文
返回手机持久索引。未知、旧记录或已归档身份只返回独立原结果，不再次执行。

恢复受理的 `accepted` 必须在本次实际 `Thread.start` 返回后保存，保存失败不能
触发原异常清理或删除正在使用的归档。人工确认的 `completed` 只证明本次声明
持久保存。目录处理要区分本次 `recover/finish` 的直接返回与已有终态的验证/收尾；
事务已不存在时不补算本次恢复成功。具体错误码及状态组合在实现前与严格 DTO 和
测试同步列举，不能从任意 HTTP 200 或当前可变记录推断成功。

后端实码入口为 `api_backup_native_create_restore`、
`api_backup_native_resolve_restore`、`api_backup_native_recover_directories`；
在原锁和恢复通道内接入直接证据，原结果读取独立于这些入口。APP 复用
`PanelBackupManager.createRestore/resolveRestore/recoverRestoreDirectories` 和
`PanelBackupView` 的现有确认/进度页，补独立 actions/DTO、提交前索引与原结果页。
统一恢复入口须从五字段索引重建并只 GET；明确当前查询后再打开现有恢复页。

## 按依赖实施

| 批次 | 入口（省略 `/api/backup/native`） | 必须保留的边界 |
| --- | --- | --- |
| R1 恢复提交与目录处理 | `/restores`、`/restores/<id>/resolve`、`/restores/<id>/recover-directories` | 绑定预检查/摘要/范围/选项；人工声明和真实目录处理分别使用独立动作身份 |
| R2 后续处理 | `/restores/<id>/scheduler-reload`、`/restores/<id>/dependencies`、`/restores/<id>/dependencies/cleanup` | 原恢复身份、原后续操作身份及本次动作身份分开；受理、命令结果与资源清理分别显示 |
| R3 孤立现场维护 | `/dependency-maintenance/<id>/<operation_id>/cleanup`、`/directory-maintenance/<id>/recover`、`/directory-maintenance/<id>/finalize`、`/restore-maintenance/<event_id>/ack` | 保留现场版本确认、原始字节快照、既有归档意图及未确认副本，不由当前已结束状态补算本次成功 |

R1 的恢复提交目前先写可变恢复记录再启动 worker，返回时记录可能已变为终态。
独立受理证据须来自本次实际启动边界；已有旧记录或独立现场归档只能说明旧现场
存在，不能证明本次提交。人工 resolve 只证明本次人工声明已保存，不证明自动恢复
成功。目录 recover 的事务缺失分支可能进行启动核对，不能将事务不存在补算为本次
执行过恢复。

R2 复用 `_claim_restore_followup`、原操作保留上限及 `confirm_retry`。
`_replay_restore_followup` 返回的可变 operation 快照不能替代独立原结果。依赖清理
目前以原安装 `operation_id` 定位目标；新增清理动作身份不能覆盖它。跨 worker
发布清理意图与实际资源清理完成是不同结果，都不能证明依赖安装成功。

R3 复用 `dependency_maintenance`、`directory_evidence` 和现有恢复租约。
同一现场可能已有归档意图；明确继续时仍保留原意图和原始快照，同时记录这次动作。
不得因为当前已 finalized、版本仍匹配或事件已 ack，就将新请求标记为已执行成功。

## 前后端实施约束

每批先确定精确能力集合、DTO、动作及结果组合，再开放 APP 写入。不向已有严格的
`backup` 或 `backup_preflight` 协议直接追加不兼容动作。服务器证据绑定原恢复和
目标子操作，手机继续只存面板、安装身份、类型、请求 ID、时间五字段；不落盘保存
归档、路径、摘要、范围草稿、输出或凭据。

复用有界私有签名存储、输入绑定、原子发布与保存前预留。新请求须先预留，再允许
清理、修改记录、启动 worker/命令或改动目录；预留失败没有业务副作用。效果发生
后保存失败保留 unknown。同 ID 同意图只返回原证据，改变意图冲突，未知不重放。
原结果 GET 独立于当前恢复记录、历史、归档和事务，不进行清理、finish、启动核对、
worker claim 或现场补算。缺失、损坏、认证和安装身份变化分别处理。

保持原恢复锁顺序、目录独占和 `recovery=True` 通道。普通预检查上传在恢复或依赖
清理持有独占租约时应拒绝；恢复本身的处理入口不能机械套用普通
`directory_job_operation`，否则合法的现场恢复也会被阻断。

APP 复用当前表单与确认流程，派发前持久登记并再次核对身份和页面生命周期。
原请求结果与明确点击读取的当前恢复/现场分区展示；受理不显示为全部恢复完成。
后台、覆盖页、切面板或新会话后的迟到 200/401 不改写当前页面。重建 manager 后
从五字段索引恢复查询，查询未知结果不再次 POST；新尝试必须明确确认并使用新身份。

## R2 实施入口

本节已由文首 `.151` 完成自动化配对；不扩大 R1 的严格动作集合。历史源码核对
基线 `a33aa1c`：`_claim_restore_followup` 共用后续处理身份/
租约与有界操作记录，`_replay_restore_followup` 读取可变快照。调度器在路由内同步
调用 `reload_scheduler`；依赖路由启动 `_run_native_restore_dependencies`，命令退出
和清理分别在 worker 完成。清理路由既可能直接调用 `_complete_dependency_cleanup`，
也可能只向原 owner 发布 `_publish_dependency_cleanup_intent`。

新增 `backup_followup` 能力/原结果协议，路径为
`GET /followup-action-capabilities`、`GET /followup-action-requests/<request_id>`。
动作固定 `reload_scheduler/install_dependencies/cleanup_dependencies`，内部存储版本
4、独立 `followup-receipt/intent` 签名域；DTO 为
`request_id/kind/action/state/status/restore_id/operation_id/code` 八字段。手机仍只存
既有五字段索引；原恢复 ID 和目标后续 operation ID 由服务端结果绑定。启动动作的
新 request ID 与新 operation ID 相同且不同于 restore ID；清理使用独立新 request ID，
目标 operation ID 保留为原安装身份。旧 POST 无 `record_result` 时保留旧协议。
旧安装的 operation ID 可以等于原 restore ID，清理仍允许绑定该旧目标。

| 动作 | 可记录的直接证据 | 不得推断的结果 |
| --- | --- | --- |
| reload_scheduler | `completed/scheduler_reloaded` 或 `failed/scheduler_reload_failed`，来自本次实际返回/异常；当前记录保存失败不覆盖该直接证据 | 当前 scheduler_state 已 succeeded 不证明新请求重载过 |
| install_dependencies | Thread.start 返回后 `accepted/dependency_submitted`，启动异常 `failed/dependency_start_failed` | 受理不证明 pip 启动、命令成功或资源已清理 |
| cleanup_dependencies | 资源及原记录/租约收尾后 `completed/dependency_resources_cleaned`，或发布原 owner 意图后 `accepted/dependency_cleanup_requested` | 发布意图不是清理完成，清理完成不是安装成功；既有清理终态不是本次效果 |

继续复用 `backup_actions` 有界私有存储、独立签名域和预留锁，保留 RESTORE_LOCK /
进程租约顺序；不在原结果 GET 读取当前恢复、进程或现场。旧 operation 已存在、
原清理已完成或缺独立证据时返回原结果未知，不由当前状态补算。结果保存失败要在
旧执行器的异常清理之外处理，防止已启动依赖线程却释放其租约或删除归档。

后端精确结果组合与路由/worker 故障测试已加入候选，待完整平台验证后接 APP DTO、
manager、原生确认和独立原结果/明确当前查询。测试须覆盖跨 worker 的 intent 受理和真实 owner 完成、
Thread.start 后保存失败、实际受监管命令成功/失败、原记录损坏/删除、原 operation
被新尝试替换、缺归档、占用/容量/confirm_retry、认证和安装身份。新旧 HTTP 配对
核对进程退出、reader 关闭、工作目录清理及精确 POST 次数；通过后才关闭 R2 三条。

## R3 实施入口

APP `13a7ba6` 的 Android `46555544033` 已通过 R1/R2 专项各 108 项、预检查
专项 55 项；R3 首轮 150 通过、30 失败，新端正常、效果后保存失败和旧端三组真实
HTTP 均通过。4 项 guard 测试注入 `StateError` 却匹配 `Exception`，22 项归档确认
夹具未开启预检查能力；另 4 项遮盖场景暴露组件丢弃回包后不清除 busy，造成加载
持续。`.153+167` 修正同代查询结束时解除加载，但仍丢弃遮盖后的结果/401，且旧
manager 或后台代次不能影响新查询；增加重新可见后明确查询成功的断言。修正夹具
和错误类型，CI 增加前置回归覆盖这些失败项，保留零额外 POST、原结果/当前现场及迟到隔离
断言。完整测试/新 32 帧/APK 尚待验证，R3/data 限制和全量门槛仍开放。

APP 跟进 `6fdebee` 的 Android `46554508312` 终态失败于更早的预检查/备份专项，
54 通过、1 失败；原有备份 HTTP 的暂停点仍在 `backup_commit.finish` 内，新端此时
已持有清理独占锁，Cookie 查询应保护性返回忙碌，不能据此判定普通读取可用。
夹具现把新端暂停点移动到清理取锁前，并按唯一活动恢复绑定暂停目标；旧协议仍保留
原暂停方式。真实 Cookie/CSRF HTTP 本地两种归档、两次恢复及四次只读查询通过，
核对正在处理、原记录不变和完成后无待处理现场。业务断言、固定端和产品版本不变，
继续新提交的完整 CI；R1/R3、全量测试/APK 不能从本次失败推断通过。

APP `cf24dd2` / `0.1.152+166` 的首轮 Android `46550857555` 终态失败：R1 专项
107 项通过、1 项实际 HTTP 失败，人工确认收到 `directory_recovery_required`；R3
专项、完整测试和 APK 未执行。真实跨进程读锁已确定性复现提交后清理直接放弃的
同类窗口，data/scripts 都会保留终态事务。后端 `17311bb4e70aa79345ae3aa209fe9b457c57396a`
/ `20261201.10`（241）已在取得清理独占租约前有限等待短读，不持有模型/存储/
会话锁；持续占用则保留原始现场、释放作业租约，不重做提交。相关 118 项与 200
子用例通过，包括短读释放、持续读超时、明确恢复与只提交一次。Native `46553965189`
及三个打包正在验证；20 份当前 HTTP 文件和 APP 工作流已固定此提交，旧端固定值
保留。后续 APP 完整 CI/画面/APK 尚待验证，最新完整配对仍为文首 `.151`/`.8`。

后端 `f82bdabee6dbf6323c59e57e4c4a39f36da66b05` / `20261201.9`（240）已推
`develop`，实现四条既有维护入口的独立协议。本地相关回归 117 passed、1 skipped、
211 subtests passed；Native `46546385123`、Module `46546384970`、Desktop
`46546385071`、EXE `46546384940` 均终态成功；Native 21/21 jobs 成功，三打包的
正式发布均跳过。APP 完整配对及 data 认证恢复仍待完成，不计四条闭合。
基线为 `9434d65`，不改变 `.151` 的固定配对。
复用 `backup_actions` 私有存储版本 5、`maintenance-receipt/intent` 签名域，新增
`GET /maintenance-action-capabilities` 与只读 `GET /maintenance-action-requests/<id>`。
动作恰为 `cleanup_dependencies/recover_directories/finalize_directories/acknowledge_archive`。
公开 `backup_maintenance` 严格九字段为
`request_id/kind/action/state/status/restore_id/operation_id/event_id/code`：确认归档只用
event_id，其他动作用 restore_id，只有依赖清理使用目标 operation_id；无关目标为
null，新请求 ID 不等于任一目标。手机仍仅存原五字段索引，不持久保存版本或现场。

既有维护 POST 显式增加 `record_result: true` 和新 `request_id`，目录/依赖继续要求
原 `confirm/version`，归档确认不增加其他参数。先预留并绑定全部输入，再进入原
锁/租约和执行器；同请求只返回独立原结果，GET 不读可变现场或补做维护。

| 动作 | 本次直接证据 | 不能声称的结果 |
| --- | --- | --- |
| recover_directories | 实际从 prepared 回滚成功后 `completed/directories_rolled_back`，保留副本和写门禁 | 已有终态的核验不是本次回滚 |
| finalize_directories | 本次结束未完成归档后 `completed/directory_evidence_finalized`，续办保留原意图和原字节 | 已 finalized 不是新请求结束成功 |
| cleanup_dependencies | 发布持久意图后 `accepted/dependency_maintenance_requested`；续办已清理资源的归档为 `completed/dependency_evidence_finalized` | 受理不是资源清理完成；续办归档不证明本次清理或原安装成功 |
| acknowledge_archive | 原锁内实际确认写入返回后 `completed/archive_maintenance_acknowledged` | 已确认或事件缺失不是本次写入成功 |

缺少本次直接效果时为 `unknown/legacy_result_unavailable`；效果后独立结果保存失败
保留 `unknown/interrupted`，不进入旧执行器异常清理或重放。实际跨进程 owner 消费
意图后，原 accepted 不改写；原始损坏回执必须按原字节归档。

在本节原 scripts-only 配对基线中，原生会话对未完成 data 事务的认证仍保护性
拒绝；新增测试明确断言零预留，不能因维护 API 可用就视为该场景 APP 可用。
APP 接入前继续核对可用恢复通路，保留此前
仅脚本事务的认证例外范围，不读取旁路凭据或放宽验证。该限制、平台 CI、严格
APP DTO/发送门禁、原生页面、新旧 HTTP、截图与 APK 都仍属于 R3 退出条件。

提交前事务授权、准确请求白名单、普通认证优先和真实 data/APP 退出验证见
[data 认证恢复方案](PANEL-DATA-RECOVERY-AUTH-PLAN.md)。文首 `.12` 已实现后端支持，
APP 配对仍待完成，不能从已有 scripts-only 配对或服务启动回滚推断完成。

APP `0.1.152+166` 候选已接严格九字段 DTO、五字段手机索引、四个既有确认入口和
统一恢复入口。单次 POST 前持久保存身份，后台、被其他页面覆盖、manager 或会话
变化均拒绝迟到发送/回包；能力仅真实 404 或无手机存储才使用旧协议，能力异常不降级。
原维护回执与明确的当前现场查询分开，丢失响应不自动读取现场或重发。目录回滚、
结束、孤立依赖清理和归档确认均增加点击及生命周期回归。

新真实 HTTP 文件固定 `f82bdab`，旧端固定 `a33aa1c`；客户端只使用真实登录 Cookie、
CSRF 和安装身份，控制夹具仅在隔离临时目录制造 scripts-only 事务和遗留资源。
新端正常独立结果四场景、效果后结果保存失败四场景、旧端四场景的夹具自测已通过；
实际回滚、原字节归档、一次资源清理、租约释放和独立结果不变分别断言。夹具准备
使用的内部测试凭据不计作 APP 认证证据。Flutter HTTP/交互、完整 CI/APK 和 32 帧
实际图片审阅尚未完成；scripts-only 成功不关闭上面的 data 事务认证限制。

## 退出验证

1. 后端使用真实临时归档、目录、Event、进程租约及受监管进程；验证预留/保存失败、
   同 ID 竞争、进程中断与新进程查询。原记录、历史或现场损坏后，原结果仍能独立
   读取且原始字节不变；不可读取时不得误报成功或重放。认证、CSRF、安装替换、旧
   Web/客户端行为和 Linux/Windows 都回归。
2. APP 验证直接与丢失响应、严格 DTO/能力、存储失败零派发、manager 重建、迟到
   回包与确认失效；实际新旧 HTTP 保留真实目录/进程证据和精确 POST 次数。
   原生点击覆盖确认、查询原结果、显式当前查询及明确继续。
3. 浅深色、320/900、双倍文字画面检查并实际审阅；完整 Flutter 测试、全部固定 SHA
   HTTP 配对、后端完整回归及开发 APK 通过后，逐条关闭对应写入口。文档提交不能
   替代产物 SHA；用户手测单列，不做 ADB。

每个失败先定位具体断言及执行边界再修复，保留失败证据。不通过放宽业务断言、
重复 POST 或重跑旧提交消除失败。完成 R1-R3 后继续维护/控制/时间、在线脚本/调试
等剩余 M5、全量视觉/功能矩阵复核、固定签名/覆盖升级和最终配对手测；两仓仅使用
`develop`，全量验收前不合并 `main` 或正式发布。

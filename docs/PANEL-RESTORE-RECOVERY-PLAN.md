# 备份恢复与现场维护的跨重启恢复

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
的严格动作集合。计划新增 `GET /restore-action-capabilities` 和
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

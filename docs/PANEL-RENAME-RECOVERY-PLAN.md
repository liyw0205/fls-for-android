# 面板改名原请求与显式恢复

接续文件恢复`.6`/`.135`完整配对，属于M5；本批覆盖文件和目录改名、明确继续、
回滚及已保存后的单独调度器重载。继续使用既有改名预览、任务引用编辑、锁与状态页。
原请求结论与当前现场分开展示；不从当前文件/任务或可变改名记录推断原请求。

## 实码与契约

基线FLSc0816e0、APPa32e430，均fetch核对develop同步且tracked干净。
`script_rename.py`的begin/resume及`routes/scripts/native_files.py`的改名/恢复路由
是唯一写入路径；旧GET通过`_rename_operation_payload`读取当前路径/任务，仅用于检查现场。
APP现有失联404后重复POST必须取消，改名对话框也须绑定manager及生命周期。

- 新增专用`GET /api/script-rename-actions/capabilities`，返回`script_rename_receipts:1`；
  仅此能力404允许旧协议，其他HTTP/认证/格式错误不降级。
- 新增`GET /api/script-rename-actions/requests/<request_id>`，只读取独立签名回执。
  GET不读取路径、任务、改名现场，不修复/恢复/回滚/重载，不创建存储。
- 原POST改名/恢复增加可选`record_result:true,request_id`。首次改名request_id等于
  operation_id；恢复/回滚/重载使用全新request_id，仍指向同一operation_id。
- 八字段公开原结果：request_id、kind=script_rename、operation_id、action、state、
  saved、reload_status、code。action为rename/resume/rollback/reload；未知saved=null、
  reload_status=unknown、code=interrupted。明确写前拒绝saved=false/not_attempted；
  文件及任务提交成功saved=true，重载结果单列succeeded/failed。
- 原回执存request身份、意图HMAC和阶段/结论，不存路径、命令、配置内容或revision。
  先保存prepared，再进入既有写逻辑；原次完成后落盘独立结论，后续操作不覆盖它。
  完成回执持久化失败或进程中断保留unknown，同ID永不重放业务。
- 既有begin/resume增加可选写前/完成观察点；新协议在完成前flush任务、改名业务记录和
  目录项，失败不宣称完成。旧Web/API保持原参数及行为。
- 单独reload只接受有明确方向的tasks_saved记录，并校验文件身份与任务引用仍匹配；
  不移动文件或重新保存任务。旧无方向记录须显式resume/rollback，不猜方向。

## APP与验证

沿用五字段手机索引，新增script_rename类别；派发前保存，后台/manager替换或索引
失败阻止派发。不保存改名路径或任务引用草稿，重建后只GET原request ID。
文件页展示原结论与检查现场入口；从统一记录也能打开现场，并明确确认新resume、
rollback或reload操作。未知请求禁止重复POST，显式恢复不充当查询。

后端先Red验证能力、成功/拒绝/中断、后续恢复后原结果不变、单独重载零文件/任务写、
签名/损坏/链接/认证/安装身份/storage busy、跨worker同ID仅一次写与旧Web/API。
APP覆盖DTO、派发前索引、能力/存储等待、旧200/401、后台/替换/销毁、确认后失效、
窄屏/大字/横屏/浅深色。最后固定双方SHA做真实隔离HTTP、完整CI/APK及有限图像审阅。
每批产品递增版本并推develop；用户手测、剩余M5、全量M6和M7仍开放，不合并main。

## 执行检查点

沿用Python4空格/局部导入和现有结构化错误、Dart现有manager/严格DTO/生命周期保护。
规划A1-A10已映射本规格；B3/B5/B6/B8/B9/B10/B11适用，B1/B2/B4/B7不适用
（无DDL/新依赖/性能承诺/真实批量变更）。B8仅开发代码与临时fixture，产品内有确认，
不执行真实改名。C1/C2按后端契约、APP接入、精确配对三阶段记录。TDD和完整审查联动。
影响限新回执服务、既有改名服务/路由、统一reader/API、两仓测试/CI和原生恢复界面。
引用点已由rg实码确认，复用TASKS_MUTATION_LOCK→TASK_FILES_LOCK→storage顺序；
失败回到该阶段根因修复，不提高超时或删断言，不操作稳定服务/签名秘密/ADB。

## 当前验证进展

后端`1beeb38` / `20261130.7`（212）已推develop，Native工作流`46317333323`
全19 jobs及三打包`46317333318`/`46317333288`/`46317333447`成功。
APP初版`c39a37e` / `.136+150`已完成原生接入、派发前五字段记录、旧协议能力协商、
独立原回执、明确现场检查及三项恢复确认；所有11份配对测试固定后端`1beeb38`，
旧版仍固定`ec318d8`。本机format/analyze通过，新旧HTTP夹具自检通过。

首轮Android`46319885593`：前五项恢复专项及分析通过；改名专项112通过、6失败，
均为两种主题下320/360/900布局在ListView尚未滚动时等待屏幕外状态元素。
已按实际异步读取完成后滚动、再保留状态与点击断言修正；不改业务约束/超时/测试数量。
后续`.137+151`等待完整CI、实际新旧HTTP配对及APK，不将首轮记录为成功。

`.137` / `cd4f820`工作流`46320461228`改名专项118项全部通过，完整测试1723通过、
2失败。失败只在新旧改名HTTP配对最终计数：实际七个业务POST之外还有一个必要的登录POST，
原断言把登录也计入七项。修正为准确断言一次登录及完整七个业务路径，保留其他证据断言。
同时补齐明确写前拒绝后直接返回文件列表的原生入口及回归，避免没有业务现场时卡在恢复页；
该入口保留手机索引和原回执，不触发现场GET或新POST。后续`.138+152`待完整验证。

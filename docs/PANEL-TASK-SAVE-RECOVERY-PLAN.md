# 任务新建与编辑的原请求恢复

本批接续通知配置及投递恢复，属于 M5。两仓仅推进 develop，不合并 main，
不替换稳定面板，不做 ADB，也不执行真实任务。

## 契约与兼容

现有 POST /api/tasks 使用 request_id 作为任务 ID，重复请求仍读取当前任务并重载
调度器；PUT /api/tasks/<id> 只有 expected_updated_at。保持这些旧调用语义。
新增专用 GET /api/task-save/capabilities，声明 task_save_receipts: 1。
新版保存请求增加 record_result: true，编辑同时增加 request_id，进入独立原回执协议。
仅专用能力接口 404 可回退旧保存接口；401、业务 404、错误结构或 5xx 不触发写入回退。
旧候选路径 /api/tasks/save-capabilities 在真实 ec318d8 上被 PUT 任务路由匹配为 405，
已复现后改用独立路径，旧后端为 404；保留后端旧能力别名，不将普通 405 作为降级信号。

GET /api/task/save-requests/<request_id> 仅读原签名回执，不读当前任务、合集、
调度器或配置，不修复、不重放。返回 request_id、kind=task_save、action=create/edit、
task_id、state=recorded/unknown、saved=true/false/null、reload_status、code。
prepared 的保存结果未知；saved 阶段只确认任务保存，调度器仍未知；completed
才有原次重载 succeeded/failed；仅明确写入前拒绝可报告 saved=false。

服务端记录不含名称、命令、环境变量或路径，意图和完整回执分别使用域隔离 HMAC。
重复 ID 必须同时匹配 action、目标及输入意图；既有回执不可被覆盖或从当前值推断。
同进程及跨 worker 使用既有任务文件锁，并维持 model -> task-file -> storage 顺序。
记录写入在副作用之前，保存阶段在调度器之前；中断保守返回未知，不自动恢复执行。
手机仍只存面板、安装身份、kind、request ID 和时间五字段。

## 验证与执行

1. 后端先写 Red：新建/编辑、当前任务删除后只读原结论、重复请求零副作用、
   写前失败、保存后重载失败/中断、回执写入失败、并发、认证/安装身份/storage busy、
   HMAC/重复字段/超限/链接拒绝。实现后运行旧 API/Web、任务并发和统一回执回归。
2. APP 复用操作索引和查询页，能力探测之后检查派发代次；新增严格独立 DTO。
   表单保留原 ID，只读核对保存/重载结果；后台、销毁和 manager 替换后旧响应无效。
   manager、Widget 和真实 HTTP 配对验证不重放、不保存草稿及旧版兼容。
3. 双方版本递增并提交推送 develop；后端 Linux/Windows 与三打包、APP 格式/分析/
   完整测试/APK 工作流到终态。配对测试固定后端提交，保留旧版 ec318d8。
4. 下载 APK 和有限视觉证据，回填精确 SHA/CI/边界。用户手测及全量 M6/M7 仍开放。

实现前已读 routes/tasks/pages.py、models.mutate_tasks、action_receipts、task-file 锁、
APP manager/API/表单及操作记录页；图谱仅辅助，rg 复核实际引用。
后端影响面为新 task_saves 服务、任务/API 路由和 action_receipts；APP 为任务 manager、
API 分类、索引/DTO、表单和操作记录页，测试及 CI 随契约增加，不改旧 Web 表单。
无新依赖、DDL 或运行数据迁移；暂存和提交只包含本批源码/测试/方案。
每阶段失败回到对应测试定位，保留原证据，不提高超时或跳过业务断言。

规划自审：A1-A10 已逐项覆盖，B3/B5/B6/B9/B10/B11 适用；B1/B2/B4/B7/B8
不适用（无数据库迁移、新依赖、性能承诺、批量业务操作或运行数据删除）。
C1/C2 按后端、APP、配对交付三个检查点执行；TDD 与完整代码审查均适用。

## 当前验证状态

- 产品候选：FLS `094ebb5e6c75fbfeaed438fb9241787b21cbf74b` / `20261130.5`（210）；
  APP `9b5ad6f04307e7ef44fcb0feaf37e7b3fbdf98f1` / `0.1.131+145`，只推 develop。
- 后端 `.4` / `9394b38` 的 Native `46300721917` 全17 jobs和三打包成功。
  改独立能力路径后，本机聚焦回归44项、109子用例通过，2项平台跳过；
  新 Native `46303332968` 验证中，Module `46303332964`、Desktop `46303333024`、
  EXE `46303332993` 已成功。新提交不能沿用前一提交的最终通过结论。
- 本机原回执真实 HTTP：两个写入、两次受控重载、清空当前任务后两份原结果及回执
  字节不变通过；真实旧版 `ec318d8` 的新建/编辑、专用能力404和两次重载通过。
  均使用隔离临时数据，禁真实任务、通知及外部请求，两个 fixture 正常退出。
- APP 格式、`dart analyze --fatal-infos` 和 diffcheck通过；Termux Flutter tester
  明确报宿主不支持，Widget、manager及实际 APP/HTTP 配对以
  [Android 46303361337](https://github.com/liyw0205/fls-for-android/actions/runs/46303361337)
  终态为准。当前新增门禁运行中，没有本批已验证 APK 或截图。
- 下一批按[文件恢复方案](PANEL-FILE-RECOVERY-PLAN.md)推进；全量 M6、M7 固定签名/
  覆盖升级/最终配对/用户手测仍开放，不合并 main、不正式发布。

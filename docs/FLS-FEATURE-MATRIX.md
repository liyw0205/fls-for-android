# FLS Web 到 APP 原生功能矩阵

最新完整配对为FLS `d986611` / `.17`与APP `3d9edb3` / `.140+154`：Android
`46364259204`完整1838项、99项传输专项、13份实际HTTP及APK成功；Native
`46358008053`完整19 jobs与产品`6626c32`三真实打包成功。file/repo/import开始及
各自取消的派发前索引、独立原结果与原生查询分区已实现，原结果GET不读可变现场。
22项页面生命周期回归通过；截图取景跟进已通过并实际查看24帧，准确失败/画面边界见
[传输恢复规格](PANEL-SCRIPT-TRANSFER-RECOVERY-PLAN.md)。下一批
[运行环境恢复](PANEL-ENVIRONMENT-RECOVERY-PLAN.md)尚未实现；全量M5/M6/M7仍开放。

任务保存、文件写操作、改名及目录删除/显式恢复的持久原结果已完整配对验证，
原请求GET独立于当前对象；准确失败修正、APK及剩余长作业缺口见
[任务保存规格](PANEL-TASK-SAVE-RECOVERY-PLAN.md)、[文件恢复方案](PANEL-FILE-RECOVERY-PLAN.md)
和[改名恢复规格](PANEL-RENAME-RECOVERY-PLAN.md)。

上一目录成功配对为`.16`/`.139`（FLS`578518d`/APP`1e702c7`）：Android [46349542212](https://github.com/liyw0205/fls-for-android/actions/runs/46349542212)全部1752项/APK、51/87/73/69/113/121/26项专项门禁及12份实际HTTP文件；Native `46345825383`全19 jobs及三打包成功。APK `15345928221`与12帧基础检查/有限实际审阅见[目录规格](PANEL-DIRECTORY-DELETE-PLAN.md)。测试跟进`2db40df`的Android `46352610259`通过22项点击专项及完整1752项/HTTP/APK，两处旧hit-test警告在原场景关闭；2228图基础检查与剩余M6缺口见[验收清单](APP-RENDERING-ACCEPTANCE.md)。入口覆盖及CI通过不代表全部操作、恢复和全量视觉验收完成。

M6首批 APP `a8fcb47` / `.98+112` 已实做并验证五域导航、任务/合集及文件/在线脚本分组、管理入口、访问后状态保留、宽屏侧栏及外观选择，准确验证见 [工作区规格](PANEL-WORKSPACE-PLAN.md)。其他域持久恢复、全部适用Web操作与页面适配、正式签名及用户验收仍需逐项完成，不合并main、不正式发布。下文各批CI为对应历史证据。

检测恢复各轮失败与修正已由文首完整CI关闭；准确范围和边界见代理恢复规格。

在线脚本、源导航、变量、配置/运行环境、代理、通知、备份现场维护及维护/控制/时间布局子批已有完整成功CI。变量、应用配置及代理配置/检测恢复已完整CI通过。接续全量视觉/功能矩阵复核、M5[通知恢复](PANEL-NOTIFY-RECOVERY-PLAN.md)及其他域和M7，不将规划或CI全绿等同全量完成。

## 基线与证据范围

- 历史启动身份批：APP `7927990` / `.91+105`、FLS `7d9a2dd` / `20261129.2`（194）的 Android `46168172325` 已完整通过411项/APK，产物下载核验、未安装；Native `46168117697` 全部15 jobs成功，三打包成功。之前配对为 APP `09e2ed3` / `.90+104`、FLS `c1addc9` / `.1`。失败/取消及实际终态见 [维护规格](PANEL-MAINTENANCE-PLAN.md)。后续控制/时间、恢复与导航证据见文首和各域规格，不能将本历史批次当作最新候选。

- M3 有限 B4 自动化退出项已由 APP `1c771cf` / FLS `24a85ee` 的 `46141620619` 完成，376 项测试及 APK 成功；五组真实 HTTP 覆盖主流程、取消故障、暂存保留、实际监管依赖失败/显式清理和真实旧 FLS `ec318d8`。准确证据见备份规格，当前 `.91` 继续回归这些场景，不重复开发 B4。物理断电未验证，内存恢复不等于跨 APP 进程恢复。

- 历史 B2 配对基线：FLS `ec318d8` / `20261126.12` 已推 `develop`，三个打包 workflow 全绿；APP 修正提交 `394993b` / `0.1.56+70` 的 Android CI `45832261224` 通过 214 项测试及 arm64 APK/artifact `15122689366`。M2a/M2b、M3 B1/B2 自动化候选已通过；M3 B3-B4、M4-M7 与真实面板手动验收仍待推进。最新候选见下段。

- 2026-11-28 两仓继续使用 `develop`。上一完整配对 FLS `4c7b4b5` / `20261128.30` 的独立依赖资源维护、坏回执归档及交接修正已由 Native `46120102509` 完整 15 jobs 和三打包验证。APP `2c01629` / `0.1.82+96` 增现场维护内的独立依赖入口，Android `46120056742` 完整成功，328 项测试/APK，artifact `15254135470` 已下载核验、未安装。准确失败、修正和产物见 [备份规格](PANEL-BACKUP-PLAN.md)。最新后端见下段；APP 当前会话全流程已由 `.84` 接续，B4/M4-M7 未完成，物理断电未验证。

- 接续后端 `24a85ee` / `20261128.31`（186）修正概览/任务/通知缓存、任务原回执及调度器完整重载的恢复占用边界；Native `46123675083` 完整 15 jobs 成功，双平台专项各 214 项/356 子用例，Linux 长回归 1181 项/1163 子用例，三打包成功，准确证据见备份规格。该后端子批未修改 APP；随后 `.83` 接创建/删除，`.84` 补其余当前会话原请求流程，仍不能据原生入口或独立 CI 标记真实配对和全量交付。

- 最新通知完整候选：FLS `1350cdf` 已通过 117 项通知相关回归及 Module/Desktop/EXE `45798747950`、`45798748017`、`45798747894`。APP `137e813` 的 Android CI [45800247716](https://github.com/liyw0205/fls-for-android/actions/runs/45800247716) 通过格式/分析/208 项测试、arm64 APK 和 [artifact 15107625629](https://github.com/liyw0205/fls-for-android/actions/runs/45800247716/artifacts/15107625629)，到期于 2026-12-10 10:24:55 UTC；配置保存、测试发送和重试分离，详见 [通知规格](PANEL-NOTIFY-PLAN.md)。正式 Release 均跳过；跨 APP 进程恢复与真实面板手动验收仍待完成。

- 最新代理诊断候选：FLS `1344fa5` / `20261126.8` 已通过 116 项相关回归和三个打包工作流；APP `6ad8279` / `0.1.50+63` 在原生配置基础上接入草稿/单项/批量检测、历史/重试。Android CI [45741020922](https://github.com/liyw0205/fls-for-android/actions/runs/45741020922) 通过格式、分析、187 项测试、arm64 APK 及 [artifact 15081412300](https://github.com/liyw0205/fls-for-android/actions/runs/45741020922/artifacts/15081412300)，到期时间 2026-12-10 02:19 UTC。跨 APP 进程恢复仍待补齐；真实面板待用户手动验收。
- 前批应用配置候选：FLS `418640f` / `20261126.6`、APP `1af4357` / `0.1.48+61`；新增配置 JSON API、原生分组表单、认证变更和保存/应用恢复。FLS 定向及相关回归 81 项通过，Module/Desktop/EXE 工作流 `45730070050`、`45730070074`、`45730070116` 成功。APP Android CI `45730187486` 通过格式、静态分析、166 项测试和 arm64 构建，[artifact 15075239851](https://github.com/liyw0205/fls-for-android/actions/runs/45730187486/artifacts/15075239851) 对应 APP 代码 SHA。此候选仍待用户手动验收。

- 前批全局变量候选：FLS `fa5361c` / `20261126.5`，APP `37862c6` / `0.1.47+60`。FLS 环境 API/恢复及依赖/运行时回归 42 项通过，Module/Desktop/EXE 工作流 `45710477900`、`45710477624`、`45710477863` 成功。APP Android CI `45709589161` 通过格式、分析、157 项测试和 arm64 构建，artifact `15067671072`。
- 前批依赖/运行时基线：FLS `5da1491` / `20261126.3`，APP `29d90cd` / `0.1.46+59`；Module/Desktop/EXE 工作流 `45701269659`、`45701269937`、`45701269593` 和 APP Android CI `45701974657` 均成功，artifact `15064197507`。更早调试子批 FLS `5c5c0ae`、APP `9b73207` 的证据保留在对应矩阵项。
- 两仓均在 `develop`。以下历史子批证据按各自提交记录；CI 通过不等于真实面板手动验收。真实隔离面板验收由用户完成，不做 ADB 测试。
- 本表是按 Flask route、内嵌页面实现与 `fls_manager/static/fls.js` 做的第一轮静态盘点。路由存在不等于 API 契约适合 APP；请求字段、错误语义、分页、认证和操作生命周期仍需逐项由实现及测试确认。
- `main` 仅作稳定基线。APP 与 FLS 的改造在各自 `develop` 上纵向交付；全量原生页面和配套接口完成前不合并到 `main`。

## 功能矩阵

任务保存行接续证据：`.5`/`.133`已完整验证新建/编辑的独立原回执、保存和原次重载
分开、五字段手机索引、重启只读恢复，以及真实旧版能力404回退。69项门禁和全部
1490项/APK、9份实际HTTP文件见任务保存规格；下表任务初次迁移证据为历史记录。
文件行接续证据：`.6`/`d4a9bf7`增加文件/目录创建、编辑和普通文件删除的原回执，
接续`c0816e0`全部19 jobs/三打包成功；APP`.135+149`已接索引与原生文件页，
113项专项、全部1605项、新旧HTTP配对及APK通过，不计本批全域交付。
改名行接续`.7`/`.138`：独立八字段原结果、五字段索引、单独现场检查及明确新ID的
resume/rollback/reload已完整配对，121项专项及全部1726项/APK通过，见改名规格。
目录递归删除后端持久执行器`.15`/`b3b266e`已通过Native `46343409029`全部19 jobs
及三打包。最新FLS `578518d` / `.16`与APP `1e702c7` / `.139+153`候选补齐原生
目录菜单、完整范围/引用确认、当前作业进度、原回执查询和新ID显式继续。
Native `46345825383`全19 jobs及三打包成功；Android `46349542212`目录26项专项、
完整1752项/APK均通过。12份实际HTTP固定`.16`，新APK及成功配对见文首。
[目录删除方案](PANEL-DIRECTORY-DELETE-PLAN.md)
记录准确失败修正、用户手测待办与保留现场边界；不以单批代替全量交付。

文件/Git拉取和上传导入的跨进程索引、独立回执、multipart身份/派发代次及
原生原结果/当前作业分区已由文首`.17`/`.140`配对补齐，见
[传输恢复规格](PANEL-SCRIPT-TRANSFER-RECOVERY-PLAN.md)。原结果不通过可变历史
或现场检查推断；运行环境、日志清理、备份和维护等恢复继续按各域推进。

脚本拉取在首次交付后已继续加固：FLS `160a78a` / `20261126.1` 新增本地上传/归档导入作业；本批 `5c5c0ae` 再新增面板调试运行 JSON 契约，APP `0.1.45+58` 增加原生运行/日志和历史页。下方较早的提交/workflow 是各子批历史记录；真实面板手动验收仍待用户。

| FLS 业务域/页面 | APP 当前覆盖 | FLS 可复用接口证据 | 原生迁移与后端工作 |
| --- | --- | --- | --- |
| 全量面板导航与外观 | 五域入口、任务/合集及文件/在线脚本标签、管理分组、访问后状态保留和宽屏侧栏；系统/浅/深外观 | 复用当前面板session及已有manager；管理页本身不新增业务API请求 | M6首批实做与精确CI/截图见[工作区规格](PANEL-WORKSPACE-PLAN.md)；全部业务页面适配、功能缺口和用户手测仍需推进 |
| 登录、Token 登录、验证、首次设置、退出 | 原生登录/session/二次验证/退出及 `PanelSetupView`；明确初始化状态、确认 Token、HTTP 信任及失联登录核对 | 既有原生认证接口；新增 `GET/POST /api/auth/setup`，签名 Flask bootstrap/CSRF 与管理员会话分离，Web/native 共用跨 worker 检查保存 | 首次设置完整配对历史见设置规格；`.100`修复退出动画中控制器提前销毁，成功验证及取消/重开回归通过，见概览规格。不自动重放初始化或绕过二次验证，凭据仅在认证完成后安全存储；用户手测待执行 |
| Dashboard、面板运行状态、调度器 | 独立原生概览：运行时/CPU/调度器、完整任务计数、RAM/磁盘/RSS/负载/峰值周期、最近8条异常及详情和任务/记录入口；本机和远程共用 | `/api/dashboard/runtime`新增可选v1资源和异常白名单，缺测null；保留完整 `/api/status`、`/api/scheduler/jobs`、`/api/scheduler/status`、`POST /api/scheduler/reload` | `.9`/`.100`完整配对497项/APK、17 jobs和三打包成功；刷新绑定API/manager/生命周期，旧200/401不改新会话，后台隐藏/恢复重读。真实HTTP和双倍文字/浅深色截图见[概览规格](PANEL-DASHBOARD-PLAN.md)，旧后端降级及真实零保持，用户手测待完成 |
| 任务列表、创建/编辑、详情、启停、手动运行 | 远程与本机共用原生服务端分页任务页：搜索、运行/启用/停用筛选、Web 同款排序；单项运行/停止/启停/复制/删除/置顶；跨页选择与批量运行/停止/启停/删除 | 新增 `GET /api/tasks?q=&status=&sort=&order=&page=&limit=`，返回白名单 DTO、运行态、页数且禁用缓存；显式 `POST /api/task/action/pin/<id>` 使用 `pinned: bool` 和 `request_id`，旧 Web form toggle 保持兼容；批量写复用 `/api/task/bulk-action` 逐项恢复。既有 `/api/status` 继续为概览摘要，`GET /api/task/<id>` 提供详情/最近 10 条历史，创建/编辑 API 与之前一致 | FLS `e4a46e6` 任务列表/置顶/合集归属定向测试 42 项通过；APP `0.1.35+40` 已实现任务管理和 manager/widget 契约，Android CI `45519285447` 通过。操作确认、未知结果同 request_id 恢复、逐项结果、调度器重载及服务端刷新已接入；真实测试面板待用户验收 |
| 任务配置文件内容 | 任务详情原生编辑、缺文件创建、冲突草稿对照/合并、保存失联原ID查询；管理页可跨APP重启查询保存结果，手机不存路径/正文 | `GET/POST /api/tasks/<id>/config-file`、原逐任务requests及统一只读 `/api/task/config-requests/<request_id>`；1MiB有界UTF-8、签名回执及Web兼容 | FLS `fd8d636` / APP `f79a6f6` 已完整配对通过462项/APK、Native17 jobs和三打包；任务删除后也只查原回执，准确历史及契约见[任务配置规格](PANEL-TASK-CONFIG-PLAN.md)，用户手测待完成 |
| 普通任务跨 worker 执行与清理 | 列表/详情显示启动、延迟、重试等待、正在停止和终态；详情每 2 秒只读刷新至 active 清理结束；后台隐藏正文/变量/日志，切面板与当前/旧 401 隔离 | 任务详情 runtime 增 history_id/active/stop_requested，列表增 execution_status；首次历史/日志前真实身份、独立命令监管、定时/手动/延迟/重试共享受理、持久停止及历史事务，日志按运行回执读取 | FLS 实现 `f84388a`、Windows 测试修正 `4f47e9e`；APP `269c16c` 的 CI 268 项测试和 APK 成功，后端实际终态见 [任务执行规格](PANEL-TASK-EXECUTION-PLAN.md)。该身份不替代全日志写删协调，日志清理、B3/B4 及用户验收未完成 |
| 任务合集、任务分组、批量任务操作 | APP `develop` 原生合集搜索/分页/创建/编辑/删除、查看成员与候选任务、加入/移出；任务页选择任务后可批量加入指定合集/批量移出 | `GET /api/collections`、`GET /api/collection/<id>?view=members|available`；`/api/collection/save`、`/api/collection/add-task/<id>`、`/api/collection/delete/<id>`；bulk clear 接受 `expected_collections` 避免清掉过期选择，assign/clear 复用 request_id 逐项恢复 | FLS 本批定向测试含批量移出 expected membership 与恢复；APP 集合 manager 加入/移出与原生列表多选动作已接入。此前 FLS 37 项合集/恢复和 APP 88 项 CI 通过；任务管理扩展批次已由 `45509036217` 通过 94 项 CI 测试/分析/构建；真实面板验收待完成 |
| 任务运行日志、执行历史、历史导出 | APP 原生记录页支持历史筛选/分页、状态详情、CSV 导出；系统日志文件筛选/分页、尾部读取、内容搜索和受限下载；任务详情仍展示最近 10 条历史与任务日志。`.105`共用头部/列表滚动区，历史详情按宽度及字号排列 | `GET /api/history`、`/api/history/export` 提供有界白名单分页/导出；`GET /api/logs`、`/api/logfile/<filename>?format=json`、`/api/logfile/<filename>/download` 提供有界日志摘要/尾部/脱敏下载；所有接口复用 session/权限 | 8 MB 下载上限、5000 行尾部、路径限制和脱敏保持；Android `46211985059` 完整562项/APK通过，包括分页/搜索、原行号、完整bytes/filename及失败重试。四尺寸/双倍文字/浅深色截图范围见记录规格；真实面板验收待完成 |
| FLS 面板脚本文件、拉取、导入、改名、删除、调试 | APP `develop` 原生面板文件目录、搜索/分页、UTF-8 读取、编辑/新建与冲突草稿；改名确认/恢复、普通文件删除确认、单文件/Git 拉取、代理选择、作业进度/取消/恢复、文件及归档上传已接入。`0.1.45+58` 再新增文件编辑页调试启动、运行/日志页和历史恢复；停止需用户确认，离开页面不会停止脚本。APP 本机容器脚本安装不是远程面板脚本管理 | `/api/scripts/tree`、`/file`、`/rename/*`、`/delete/preview`、`/pull*`、`/repo-pull*`、`/import*` 提供相应文件/作业契约。调试使用 `GET/POST /api/scripts/debug-runs`、`GET /api/scripts/debug-runs/<id>`、`POST /api/scripts/debug-runs/<id>/stop`；写入依赖原生 session/CSRF，启动以 `request_id` 幂等且先持久化，有限历史和状态/日志仅返回白名单字段。日志有行数/字节上限并清理服务器路径和敏感文本；面板重启后无法确认的作业标为 `unknown`，APP 不调用有副作用 Web GET `/scripts/debug/<path>` | FLS 调试 API 本地定向及相关脚本恢复/改名回归共 34 项通过，Module/Desktop/EXE workflow `45682749082`、`45682748710`、`45682748871` 全绿；Release job 按 develop 分支策略跳过。APP manager/widget 与文件入口的调试测试由 Android CI `45683315548` 验证，全 suite 142 项通过，arm64 artifact `15055777025`；Termux Flutter tester 不支持 Android 宿主。真实隔离面板验收仍待用户；脚本域和全量原生迁移均未验收完成 |
| FLS 面板在线脚本市场与安装/更新 | APP `develop` 已有目录/详情/文档/安装进度/历史、源同步及历史、源 JSON 编辑、独立任务导入、外部任务源同步与失败项恢复、任务操作历史/确认/调度器恢复/归档；区别于不启动面板的本机容器脚本市场 | `/catalog`、`/detail/<id>`、`/install-options/<id>`、`/doc/<id>`、安装日志/历史、`/refresh*`、`/import-tasks*`、`/task-link*`、`/source`、`/refresh-options` | FLS `5d54e68` 加入源缓存大小限制、`cache_revision` 冲突保护、代理白名单及 `has_task_source` DTO；409 项用例/305 个 subtests及三项打包 workflow 通过。APP `6afa14c` 的 Android CI #45568326814 已通过 116 项测试、静态分析和 arm64 APK 构建；真实隔离面板验收待用户完成。它不是全量原生迁移完成证明 |
| 依赖管理、Python/Node 运行时 | 原生运行环境页：依赖搜索/分页、核心依赖刷新、依赖安装/卸载确认、运行器检测/安装、作业日志/取消/重试/历史；本机 Python/Full 容器镜像管理仍为独立能力 | `GET /api/deps/packages`、`POST /api/deps/refresh`、`POST /api/deps/uninstall`、`GET /api/runtime/status`；安装/取消/重试/日志/历史复用既有作业 API，operation 兼容旧记录 | 初始API及历史147项CI见域规格；`.115`/`32d5b85` 的 `46235256767` 完整794项/APK通过，含本域40项多尺寸流程、共同滚动/确认及诊断全文与选项断言。最新96图基础检查与有限实际审阅见[运行环境布局规格](PANEL-ENVIRONMENT-LAYOUT-PLAN.md)。跨进程恢复、平台能力和真实面板手动验收仍待完成，此域不代表全量原生完成 |
| 系统日志、日志文件与清理 | 原生列表/详情/搜索/下载及单文件/多选/分组清理；固定预检查、确认、逐项结果、清理记录及会话内原 ID 恢复已接入，跨进程恢复归 M5 | `e1c4083` 的 capabilities、preview、提交、只读原请求与显式 reconcile；最多 200 文件/20 组、600 秒 TTL、版本与目录绑定、逐项持久删除意图，相同 ID 永不再删除；旧 Web/自动清理和有界下载保持 | 日志后端完整 Native `46085389388`、APP `99d1c9b`/`46088657554` 为历史交付；当前`.105`完整562项/APK继续回归，新增文件/分组固定版本预检查、全部删除说明可见/命中和取消零删除断言。截图范围见记录规格，真实面板验收及M5恢复仍待完成 |
| 全局环境变量 | 原生搜索/分页、新增/编辑/删除/全文替换/任务导入；冲突保留内存草稿，`.124`增加跨重启原操作记录和只读恢复 | 既有env读写兼容；`.10`新增`GET /api/env/action-requests/<id>`，仅查原回执，不读当前变量或重放；completed才确定完成，prepared/failed保持unknown | 初始`.5`/`.47`证据保留；`.10`/`.124`完整Native/三打包和1078项/APK通过，含本域27项及六POST真实配对。五字段手机索引不存变量名/值/来源/指纹，后台或存储失败阻止延迟派发；原ID不再POST。16图基础检查及有限审阅见变量恢复规格，真实面板手动验收待用户 |
| 应用配置 | 原生分组设置、只写凭据、冲突合并及独立应用；`.125`增加保存/应用分别持久索引与跨重启原请求查询 | 既有settings/enrollment/apply兼容；`.11`新增`GET /api/config/action-requests/<save\|apply>/<id>`，仅读原回执，不读当前配置推断或重应用 | 历史表单/布局证据见[配置契约](PANEL-CONFIG-PLAN.md)与[布局规格](PANEL-CONFIG-LAYOUT-PLAN.md)。`.11`/`.125`完整Native/三打包及1126项/APK通过，本域48项新增回归和十POST实际配对见[配置恢复规格](PANEL-CONFIG-RECOVERY-PLAN.md)。新登录不因历史认证标记再退出，未知/缺失不重POST；48帧基础检查与有限审阅不替代用户手动验收 |
| 代理配置、测速/质量、诊断 | 配置/冲突/检测/历史/批量及布局保持；`.126`配置及`.127`检测/显式新attempt五字段索引和历史分项恢复已验证 | 既有settings/checks/retry兼容；`.12`配置原回执与`.13`新增`GET /api/proxy/check-requests/<id>`均不读当前代理、不探测、不写回或重放 | `.13`/`19b2f4b`完整Native17 jobs/三打包及1258项/APK通过；17POST实际HTTP仅用隔离probe，48图基础检查/有限审阅见[恢复规格](PANEL-PROXY-RECOVERY-PLAN.md)。用户手动验收仍缺 |
| 通知渠道、测试发送、投递历史 | 配置/默认选择、冲突、发送确认、历史/正文及显式新attempt；配置五动作与投递test/retry跨重启原请求恢复已验证，后台/旧回包隔离 | settings/旧查询兼容；配置原回执与 `.3`新增`GET /api/notify/delivery-action-requests/<id>`仅读签名原结果，投递不依赖当前历史/渠道/ACTIVE | `.3`/`191ad89`完整Native17 jobs/三打包及1419项/APK；73项投递门禁及两丢回复POST、同delivery两attempt/清历史后重建只读配对；16帧基础检查及有限审阅见[恢复规格](PANEL-NOTIFY-RECOVERY-PLAN.md)。配置22POST仍零发送，投递仅2次注入sender，无真实通知；用户手动验收待完成，上游受理不等于最终送达 |
| 备份、导入、恢复、删除 | B1-B4有限自动化候选通过，五组实际manager/HTTP覆盖主流程、故障取消、保留、依赖清理和真实旧版；现场维护分目录/依赖资源 | `.126`继续回归现有协议；GET只读，资源清理不改变未知安装结论 | 本域`.120`的64项多尺寸场景、208图基础检查和18帧有限审阅见备份布局规格；最新`.126`完整1207项/APK继续通过。有限B4不重复开发；跨进程恢复、用户验收及物理断电未完成 |
| FLS 版本信息、更新、面板控制、时间同步、后台操作日志 | 原生信息/最近10条提交、源码作业/阶段日志、控制；时间四模式/请求/历史/独立调度恢复，窄屏源码工具行、原请求滚动、选择器销毁及日期全文已回归 | 持久 source-jobs、control-requests及time-requests；实际启动身份、独立控制交接、签名记录；时间保存和调度结果分开，GET不执行Git/控制/取时/修复 | `.123`/`10bd101`本域81项及288图基础检查/29帧有限审阅见维护布局规格；最新`.126`完整1207项/APK继续回归。M5跨进程恢复及用户手测未完成，源码选择不代表运行版本生效 |

脚本调试的 `c5bcb2e`、`722c61b` / APP `d6a54e3` 证据保留于备份规格，本表调试行较早的 CI 仍是历史证据。普通任务首次历史/日志、延迟/定时、独立监管/watch/retry 到日志关闭已在 `f84388a` 接入，Windows 修正与平台终态见任务执行规格；不能继续列为未实现，也不能据此认为自动清理和全日志写删协调已完成。

面板脚本调试、依赖/运行时、全局变量、应用配置、代理及 M2a/M2b 通知已有上述 JSON API、APP 原生入口和验证记录。FLS 有副作用的 Web GET 启动路由仅为 Web 兼容保留，APP 不调用；长任务结果未知时显示未知，不自动重放或停止。接下来迁移备份和维护，同时补齐任务/集合/日志及跨 APP 进程恢复缺口，再统一全量导航和主题。任何子批或单域交付都不代表全量原生渲染完成。

## 原生 API 基础契约

现有 API 仍兼容 Web/脚本使用的管理员 `X-Token`，但原生 APP 使用独立的服务端会话：`POST /api/auth/session` 以 JSON 提交 Token，返回随机不透明 HttpOnly cookie 和 CSRF token；FLS 服务端 SQLite 会话表只保存管理员 Token 的 HMAC 指纹、CSRF 值、验证状态和过期时间，不把 Token 放入客户端 cookie。开启二次验证时待验证 session 不能访问业务 API，通过 `/api/auth/verify` 后才可访问。验证码登录可调用 `/api/auth/resend-code`，退出用 `/api/auth/logout`。所有写请求要求 `X-CSRF-Token`。原生端不读取 WebView cookie，也不再持久化管理员 Token；会话按面板隔离保存在 Android 安全存储。

Goal 1 的会话提供器与原生认证纵切已在两个 `develop` 工作区实现，基础认证 API 有回归测试。会话提供器与原生认证验收覆盖 Token 失败/限流、验证码/TOTP、session cookie、CSRF、退出、过期和旧版 Token 存储迁移清理；不得回退到普通偏好设置或 `X-Token` 管理员凭据方案。

统一客户端至少需处理：请求超时/取消、JSON 与非 JSON 错误响应、401/403 与登录过期、CSRF/验证失败、服务端字段错误、重试安全边界、服务器切换时丢弃旧请求，以及所有日志的凭据脱敏。所有写 API 都需确认幂等性和真实副作用。

## 自动化与集成验收

- 后端每新增/变更 API：在 FLS `develop` 增加路由/服务契约测试，覆盖认证、CSRF、权限、参数校验、错误状态和副作用；长任务覆盖状态恢复、重复请求及取消/重试。
- APP 每迁移业务域：增加 manager/DTO 单测和 widget 工作流测试；使用注入 HTTP 客户端的契约 fixture 验证方法、路径、headers、请求体、响应解析和错误态。
- Mock/fixture 只证明协议处理，不证明真实面板兼容。对接真实测试面板的联调由用户选择隔离 FLS `develop` 实例及非生产数据后执行；不得对稳定主面板执行破坏性写操作。
- 保留 WebView 作为该业务域迁移验收期间的可用回退；功能矩阵中每项仅在关键读写流程和自动化测试完成后改为“原生已迁移”。

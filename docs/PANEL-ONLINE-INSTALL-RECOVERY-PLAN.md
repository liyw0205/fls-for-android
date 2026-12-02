# 在线脚本安装与更新恢复实施规格

`465f870` 安装专项 601 项通过，已复核当前安装进度的 12 帧，
已知字节、未知总量和 Git 的显示见[验收清单](APP-RENDERING-ACCEPTANCE.md#2026-12-02-开发包复核)。

本组接续任务导入/同步八条恢复，覆盖安装及其六种后续写操作。后端候选
`e983b051a0a99e2439b7c1158c5fe10a8ff0549c` / `20261202.2`（249）已在 develop
提交推送，接入独立原结果、七路包装和实际检查点；APP 候选 `0.1.167+181`
已由 `cd17107` 提交严格回执、七条生产入口和独立原结果/当前安装页，测试跟进
`de57337` 的 Android `46785565379` 已终态成功：安装专项 594 项、完整 4392 项、
28 份实际 HTTP 文件和 arm64 APK 通过；七动作四模式的 28 场景实际生产点击通过。
本组恢复自动化完成，有限画面审阅与新进度展示跟进见下节，不等于全量 M6/M7 完成。两仓只在 develop 推进，用户
手动测试 Android，不做 ADB，不替换稳定面板，不读取或上传签名密钥。

候选本机扩展 22 文件 481 项、486 个子用例通过，3 项平台用例跳过；随后新增
真实命令停止、旧协议 ID 保护和子安装 ID 冲突后的专项为 23 项、71 个子用例
通过，Termux 不支持硬链接的子用例跳过。七动作均验证登记前失败不执行、终态
保存失败保持 prepared、重放先于认领、现场变化后只读原结果。Linux/Windows
Native `46773222043`、Module `46773222121`、Desktop `46773222315`、EXE
`46773222117` 已确认终态成功：Native 全 22 jobs 成功，三项实际打包成功，
正式发布跳过。Termux 硬链接跳过不改记为本机通过。后端契约：
[ONLINE_INSTALL_ACTION_RESULTS.md](https://github.com/liyw0205/fls/blob/e983b051a0a99e2439b7c1158c5fe10a8ff0549c/docs/ONLINE_INSTALL_ACTION_RESULTS.md)。

## 七条生产路径

路径均以 `/api/online-scripts` 开头，方法为 POST。

| 动作 | 路径 | 必须保留的区别 |
| --- | --- | --- |
| 安装/更新 | /install/&lt;script&gt; | 受理安装不等于下载、脚本发布或任务导入完成 |
| 停止 | /install-stop/&lt;install&gt; | 停止请求落盘不等于进程树已退出 |
| 新安装重试 | /install-retry/&lt;install&gt; | 新动作、原安装与新子安装分别标识；已有子安装不算本次新建 |
| 启动回执重试 | /install-start-retry/&lt;install&gt; | 沿原安装恢复启动，不能与新子安装重试混用 |
| 安装任务确认 | /install-task-confirm/&lt;install&gt; | 确认当时的任务发布证据，不导入任务或重载调度器 |
| 安装任务重试 | /install-task-retry/&lt;install&gt; | 仅恢复任务导入，保持产物一致性、原选择校验和去重 |
| 调度重载 | /install-reload/&lt;install&gt; | 只应用已确认保存的任务，不重新下载安装 |

APP 实码入口在 `panel_online_scripts_view.dart` 的 `_install`、
`_openNewInstallOperation`、`_openInstallFollowup` 和安装页 `_perform`；manager 对应 `startInstall`、
`stopInstall`、`retryInstall`、`retryInstallStart`、`confirmImportedTasks`、
`retryImportedTasks`、`reloadScheduler`。当前安装状态/日志/历史为可变现场，
不能用它们补写原操作结论。

后端路由均在 `routes/online_scripts/install.py`。继续复用
`_start_install_job`、`_retry_unstarted_install_receipt`、`_claim_install_operation`、
`_retry_install_tasks`、`_confirm_install_tasks`、`_reload_install_scheduler` 和
`request_stop_online_install`；既有目录租约、跨 worker 认领、命令监管和产物
校验保持原责任边界。`logs.py` 只提供用户明确打开的当前作业/日志/历史。

## 原结果与派发约束

1. 沿用 installation、原生 session/CSRF、receipt_io 及五字段手机索引。为本组
   增加独立能力接口和只读原动作结果接口；不把安装历史当原回执数据库。
2. 每个用户确认后的动作有独立客户端动作 ID。初次安装可与安装 ID 相同；
   后续动作绑定路径原安装，重试还须记录确切子安装关系。不能把服务端返回的
   child ID 当作手机动作 ID，也不能因 GET 缺记录重新 POST。
3. 回执仅保存有界白名单的身份、动作和确定检查点。受理、停止请求、脚本发布、
   任务发布和调度器应用分别表达；异步安装原提交只承诺已验证的受理结果。
   未知不推断成功，旧记录或已有子作业不冒称本次新效果。
4. 在实际受理、停止请求持久化、任务发布和调度调用处采集证据。最终回执写入
   失败时保持可查询的未知记录；不靠响应状态码或后来当前值推导成功。
   原 GET 不启动/停止进程、不读取现场、不修复回执、不重载或写入。
5. APP 能力/身份/存储门禁都在唯一 POST 之前，接收前复核 session、manager、
   route、tab 和生命周期。原操作页最多首次提交一次，后续只 GET；当前安装页
   明确打开，才开始有界状态/日志轮询。后台隐藏正文并停止接收旧会话回包。
6. 覆盖确认使用新动作 ID 和原选择；拒绝或失联的旧动作不换参数重放。弹窗
   取消、切面板、后台或 manager 替换均不得延迟派发。普通重试和沿原安装恢复
   仍采用各自后端语义，手机不自行复制安装或任务。

后端 DTO 字段、合法结果组合及具体观察点已在上述单一契约和回归中固定；
Flutter 必须逐组合严格解析，不能把候选本机通过当作配对或发布验收完成。

## APP 接入顺序

1. `panel_online_install_receipt.dart` 实现严格十一字段 DTO：拒绝额外字段、
   非法状态组合及动作/原安装/子安装混用。受理、停止保存、任务发布、调度应用
   各自显示原检查点；未知不提供自动重发。能力接口固定六字段和全部七动作。
2. `panel_action_store.dart` 增加 `online_script_install`，仍仅保存既有五字段。
   `panel_api_client.dart` 七路识别动作 kind，并在持久化动作索引后、唯一 POST
   前复核 installation、session 和页面派发门禁。错误响应中的原回执也须按
   request/action/install 绑定解析；服务端 child ID 不覆盖手机动作 ID。
3. `panel_action_recovery.dart`、`panel_action_recovery_view.dart` 接只读原结果
   路径和种类。`panel_online_scripts_manager.dart` 接独立 generation、attempt/
   dispatched 集合及原结果缓存；原结果重建只 GET，不读取当前安装或历史。
4. `panel_online_scripts_view.dart` 的初次安装、覆盖确认及六后续动作均先生成
   新动作 ID，进入独立原操作结果页后最多派发一次。覆盖弹窗取消零 POST；
   接受覆盖时使用新 ID 与原选择。新子安装重试和原安装启动恢复显示不同动作。
5. 原结果页仅在用户点击后打开当前安装：retry 优先展示确切 child 安装，其余
   展示原 install_id。当前页保留下载字节/总量/百分比和日志的有界轮询；返回、
   切 tab、后台、切面板或 manager 替换时停止接收并隐藏旧正文。
6. 七动作实际生产点击各覆盖 normal/lost/unknown/legacy 四模式，共 28 场景；
   同时覆盖覆盖确认新 ID、已有 child、停止仍运行、任务已写调度失败及只读
   重建。固定本后端产品 SHA，保留 POST/副作用计数及原回执字节断言，再做
   全套 CI、新图实际审阅和 APK 构建，不以 DTO/manager 单测替代生产入口。

## APP 候选验证状态

- 成功跟进 `de5733759f7b4673a146d7dd5ced3eab9d1421a2` 的 Android
  `46785565379` 已完整成功，格式/analyze、594 项专项、全部 4392 项和 APK
  构建上传通过；完整日志无 hit-test 警告或失败标记。实际 HTTP 安装文件的
  28 场景全部通过，原选择、单 POST、取消零新增写、五字段索引、原 GET-only
  重建断言保持。其他域后端 pin 不迁移，不计最终同一对全域配对。
- APK artifact `15560927173`，11,746,225 bytes，摘要
  `488f01027c86a9d86ca53ee1b70fde424cd8e839c8a3922d6c1cd56f3fc13b43`，
  到期 `2026-12-16T01:48:42Z`；仅元数据核对，未下载、安装或核对证书，仍 debug
  签名。UI `15560611310`，148,741,046 bytes，摘要
  `0851b3912e8a1538bb0bf8eeba48445338dbab7c6f93cba74ecebc9c36a91ad3`，
  到期 `2026-12-16T01:42:59Z`；完整下载且 GitHub digest/本机摘要/ZIP CRC 一致。
- 原恢复管理页 28 帧、独立原操作页 28 帧、当前安装已知/未知/Git 12 帧，共 68
  帧准确名称/PNG/尺寸/非空检查通过，20 张联系图全部实际查看。可见长 ID 换行、
  查询/当前入口和字节数值可读，部分顶部内容滚出视口；不证明整页无裁切或 Android
  实机验收。当前页暴露英文阶段码，以及未运行 Git 仍显示进行中/动画的问题。
- 产品 `.168+182` 跟进仅修当前安装展示：本地化阶段，区分下载完成/停止/失败与
  安装是否运行，不以下载完成推断安装完成；未知且未运行不显示活动动画，已知
  数值保持静态百分比。新增七个状态组合回归，既有 12 帧检查更新，等待新精确
  CI/APK/新图。不得把旧图记为本展示修正已验收。
- 第二轮 Android `46784017938`（`25083a4`）终态失败：固定 SDK 全量格式、
  源管理专项及 analyze 通过，安装专项 584 项通过、10 项失败，后续完整测试
  与 APK 跳过。四个真实 HTTP 初次安装用例只等按钮出现，未等选项加载完启用；
  六个较小视口的覆盖用例在滚动前等待尚未构建的下方动作，原覆盖拒绝回执已
  正确显示。跟进仅改两处测试：等待生产按钮启用后真实点击；等待拒绝回执后
  用既有滚动助手点击覆盖。保留全部模式、原选项、单次写入、取消与重建断言，
  不扩大超时、不直接调用回调。尚须新精确提交的完整 CI、APK 和实际画面审阅，
  不能以本机静态检查或旧版本成功包计安装组完成。
- 首轮 Android `46782372298`（`cd17107`）终态失败：格式、源管理回归及
  analyze 通过，安装门禁失败，后续全套与 APK 跳过。失败包含请求字段数旧
  断言、进度一位小数/夹具 Map 类型、覆盖布局未配手机索引存储，以及真实
  脚本夹具无安装命令导致 `has_install=false`、安装按钮不显示。
  跟进仅修四个测试/夹具文件：请求改为完整字段相等断言，进度类型及文字与
  实际格式一致，布局提供 SharedPanelActionStore，夹具使用无副作用安装
  命令并自测目录/详情均可安装。修后 28 场景隔离自测、三个改动 Dart 文件
  格式及 analyze 通过；本机全量格式检查在未修改的 manager 报两处既有差异，
  本机 Flutter 3.44.0/Dart 3.12.2 与 CI Flutter 3.47.5 不同，因此保留首轮
  CI 已通过的原格式，由新 CI 按固定 SDK 检查。Flutter 生产点击、完整
  CI/APK 和新图审阅仍待新提交验证。
- 严格十一字段与七动作组合、五字段索引、能力/身份/存储派发门禁和错误回执
  已实现；401/403 不采信回执，原结果重建只 GET，未知不重发。
- 安装、停止、两种启动重试、任务确认/重试和调度重载都进入独立原结果页。
  覆盖确认创建新动作 ID 并保留原选择；当前安装明确打开后才读取进度和日志，
  新子安装使用确切 child ID。后台、遮盖与 manager 更换均拒绝迟到响应。
- 隔离 loopback 后端夹具 28 场景自测已通过；任务重试保留“发布已写入”和
  “调度已应用”两个真实观察点。旧端真实 HTML 404 不误当作 JSON 回执。
  自测本身不是 Flutter 生产点击证明；文首成功跟进已另行实际执行全部 28 场景。
- 新增派发前退出、原 GET/当前状态/日志迟到、覆盖取消/失效、实时字节/百分比
  变化回归，以及独立原结果/恢复管理页/当前进度的浅深色窄屏横屏大字取景。
  工作流固定安装后端 `e983b05`、旧端 `6f9c86c`；其他域 pin 不整体迁移，
  尚未达到同一对最终提交的全域配对。

## 已核对的观察点与兼容约束

- `_start_install_job_inner` 先持久化启动记录，再调用 `start_install_thread`。
  只有实际调用成功才记录本次受理；启动回执、线程启动或后续状态读取失败分别
  保留各自证据。`_api_install_replay_response` 是旧记录查询，不能据其 200
  推断本次启动。沿原安装恢复启动与初次安装共享 helper，但绑定不同动作 ID。
- `api_online_scripts_install_retry` 的 `_claim_install_operation` 在旧路由主体
  外层。原结果包装必须先于认领和业务校验，已保存动作的重放直接返回原结果，
  不能在原安装后来运行或被归档时变成另一个结果。新子安装 ID 由服务端生成；
  既有 `retried_by` 返回的是旧关联，只能报告已存在关系，不能报告本次新建。
- `request_stop_online_install` 位于 `online_scripts/install.py`。停止观察点是
  `_persist_install_state` 确认保存之后、发信号之前；其后中断失败仍可保留
  “请求已保存”，但不报告进程退出。已有停止请求的快捷返回需单列为未新增，
  不能把内存中的 `stop_requested` 本身视为新持久化证据。
- `_retry_install_tasks` 的 `before_publish` 只证明写入前证据保存，不证明任务
  已写入。`import_task_if_needed` 经 `mutate_tasks` 写文件和重载调度后还会
  追加日志；日志失败可能发生在业务效果之后。需在实际任务写入和调度调用处
  独立采集检查点，不能只看 helper 返回或异常。无新增任务时不会重载调度。
- `_confirm_install_tasks` 的 `task_import_publication_state` 能给出当时发布
  结论；后续确认回执保存失败仍保留已验证结论及 HTTP 错误。已确认旧记录的
  `replayed` 分支不冒充本次新核实，也不自动导入或重载。
- `_reload_install_scheduler` 先核对原恢复身份；旧安装可以缺 publication
  证据。仅在实际 `reload_scheduler` 调用处记录应用/失败；其后旧安装回执保存
  失败不能抹去已应用的检查点，早于调用的校验错误也不能算调度器执行失败。
- 原结果 GET 不调用 `get_online_install_job`、日志、历史或产物核对；这些入口
  可能整理可变现场。仅用户明确打开当前安装后才使用既有状态/日志 API。

## 实施与退出

1. 后端先补独立动作回执、七条 API 包装和实际检查点。对照 Web 兼容、早期
   拒绝、认领失败、重复动作、已有子作业、停止持久化与真实退出分别验证。
   复用 `test_online_install_{recovery,scheduler_recovery,storage_recovery,workers,lifecycle,directory_jobs}.py`
   的隔离夹具，加本组原结果回归；仅使用受控 loopback 源及测试进程。
2. 后端产品递增版本，运行 Linux/Windows Native 及三个实际打包，保持准确
   产品 SHA；配置提交的版本检查成功或打包 skipped 不记作新产品打包成功。
3. APP 接严格 DTO、独立 kind/index/manager、原结果页和全部七条生产入口；
   原结果与明确打开的当前安装保持分区，受理后仍能查看真实下载进度和日志。
4. 真实 HTTP 覆盖七动作正常、丢回复、原结果持久化失败和旧端缺能力场景。
   实际点击生产入口，重建 APP 后删除/改变可变记录，断言只 GET 原回执、
   原字节不变且没有第二次副作用；任务与调度结果、停止与退出单独核对。
5. APP 递增产品版本，专项/全套/格式/analyze/APK 全部成功；新增浅深色、窄屏/
   横屏、双倍文字截图并实际审阅。达到这些条件才计本组自动化完成。

此后仍要完成全量 M6 的真实跨页导航、DeepSeek 主题与功能矩阵复核，再绑定
同一对最终 APP/FLS 提交完成 M7、固定签名/覆盖升级及用户手测。单域通过不
触发合并或正式发布，总 Goal 保持 active。

# 在线脚本安装与更新恢复实施规格

本组接续任务导入/同步八条恢复，覆盖安装及其六种后续写操作。当前仅完成实码
盘点和方案，后端独立原结果与 APP 接入尚未实现。两仓只在 develop 推进，用户
手动测试 Android，不做 ADB，不替换稳定面板，不读取或上传签名密钥。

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
`_startForcedInstall` 和安装页 `_perform`；manager 对应 `startInstall`、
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

后端 DTO 字段、合法结果组合及具体观察点在实现前形成单一契约并用测试固定，
再由 Flutter 严格解析；不预先将本方案描述视为已存在的 API。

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

# 运行环境操作的跨进程恢复

本批接续[脚本拉取与导入恢复](PANEL-SCRIPT-TRANSFER-RECOVERY-PLAN.md)，属于M5。
以下为依据FLS `d986611`与APP `3d9edb3`实码核对的实施方案，尚未实现新协议，
不把现有安装历史或本文算作原请求恢复已经完成。两仓继续使用develop；全量
Flutter页面、主题、M6视觉验收和M7发布条件保持原范围。

## 已核对的行为与缺口

APP `lib/services/panel_runtime_deps_manager.dart`已有依赖安装/卸载、运行器安装、
取消、重试和进程停止确认。`PanelRuntimeDepsView._submit`将未知操作保存在
页面内存，原恢复按钮再次调用`_submit(_pendingAction)`；APP进程退出后记录丢失。
`PanelInstallJobView`位于同一`panel_runtime_deps_view.dart`文件，取消/重试ID也
仅在页面中保存。安全确认当前复用安装ID，不能表达独立的一次用户确认。

FLS已有`install_records.py`持久安装作业、重试父子关系及`InstallProcess`监管，
不另建安装执行器。下列查询会协调可变现场，不能直接当作独立原请求查询：

- `routes/deps.py:deps_install_result`调用`_poll_install_process`，可关闭日志、
  改写终态并保存安装记录；`recover_receipt=True`还会补写失败回执。
- `_install_cancel_status`会调用上述协调，并把失去活动句柄的取消改为unknown后写盘。
- `_install_retry_status`会读取当前父子记录并通过`deps_install_result`构造响应。
- `install_records.py:get_install_job/list_install_jobs`可将无存活句柄的running
  记录改为unknown并落盘；历史可被`_bounded_install_jobs`裁剪。

安装成功只能表达本次安装进程有确定的成功退出证据，不能通过当前包/运行器版本、
日志末行、记录缺失或安全确认反推。取消受理、进程最终停止、允许重试及新重试结果
须分别表达。用户确认原进程停止不证明上一次安装成功。

## 操作范围

| 现有入口 | 原请求应表达的动作 |
| --- | --- |
| `POST /api/deps/install` | 本次依赖安装开始及最终进程结果 |
| `POST /api/deps/uninstall` | 本次依赖卸载开始及最终进程结果 |
| `POST /api/install/runtime/<runtime>` | 本次运行器安装开始及最终进程结果 |
| `POST /api/deps/install-cancel/<install_id>` | 独立取消请求是否受理，不替代开始请求结果 |
| `POST /api/deps/install-retry/<install_id>` | 独立新请求与实际子安装绑定，查询不启动重试 |
| `POST /api/deps/install-recovery-confirm/<install_id>` | 独立用户确认的原次保存结果，不执行安装 |

核心依赖检测`POST /api/deps/refresh`保留为显式检测，不自动重试，也不借当前
检测结果证明历史安装。包列表、运行器状态、历史、当前作业及日志继续复用既有
原生页面，但与新的原请求结果查询分开。

## 冻结的原结果v1契约

先实现独立存储和只读查询，再接六条写路径与进程监管，最后接APP；在六条写路径
及监管完整验证前不注册能力路由，旧APP仍按能力404处理。分阶段提交不表示本域完成。

| 接口 | 契约 |
| --- | --- |
| `GET /api/deps/action-requests/<request_id>` | session/安装身份校验；`ok: true, receipt: ...`；缺失404、坏ID/查询参数400、损坏/不可读503；`Cache-Control: no-store` |
| 后续`GET /api/deps/action-capabilities` | 仅全六路径接入后开放；v1、`original_results: true`、六个action及下面容量参数；当前阶段不提供 |
| 后续六条现有POST | 显式`record_result: true`；32位小写hex独立`request_id`，必需`X-FLS-Installation`；不支持/失败时不去flag重发；旧无flag调用保持原行为 |

receipt恰好八字段：`request_id`、`kind: environment`、`action`、`state`、`status`、
`install_id`、`code`、`returncode`。action为`install/uninstall/runtime/cancel/retry/confirm_stopped`。
两个ID均32位小写hex；尚未持久绑定时install_id为null，不从历史补算。安装/卸载/
运行器/重试绑定其新作业，取消/人工确认绑定原作业；重试父ID仅进入输入HMAC。
不返回包名、URL、命令、路径、日志、输入摘要或异常文本。

- prepared公开为`state: unknown/status: unknown/code: interrupted/returncode: null`。
- finished公开`state: recorded`。四类开始的`succeeded/exit_zero/0`或
  `failed/exit_nonzero/非零整数`只来自本次监管进程的直接退出证据；退出码限制在
  有符号32位负值至无符号32位正值范围。无证据保持unknown，不依据安装状态推断。
- 取消`accepted/cancel_requested`只表达原取消受理，不能推断进程最终停止；
  人工确认`confirmed/stop_acknowledged`只表达本次确认保存，不证明安装成功。
  两种操作的returncode均为null，且必须绑定作业。
- rejected仅允许`invalid_request/not_found/busy/not_cancellable/confirmation_required/unsupported/launch_failed`；
  只有证明副作用未开始时才能使用。unknown仅允许
  `interrupted/supervisor_failed/receipt_persistence_failed/stop_unconfirmed`，returncode为null。
  不匹配动作/阶段/状态的组合拒绝解析。

存储位于`BASE_DIR/.environment_requests`，不属于可恢复data；每份最多16KiB、最多
4096份（所有阶段合计），不自动过期或淘汰。容量满拒绝新副作用，原ID仍可查询；
不提供隐式删除/重用入口。输入及记录使用各自域隔离的HMAC，不持久化key。
沿用receipt_io的稳定读句柄、原子替换及目录同步，单一跨worker锁负责容量与变更；
GET不创建目录/锁/身份、不读作业历史、不poll进程、不写盘。
记录锁内不等待安装锁；开始先预留再释放记录锁，安装域锁内允许记录绑定/完成，
始终保持同一锁顺序。最终回执不可变；写入或同步失败不能向调用方确认持久成功。
原子替换后的目录同步若报错，新回执可能已可见；只读查询可返回其中已签名的直接
退出证据，但不保证其能抗物理断电。保留原ID，不回退为可重新执行，不据现场补成功。

开发验证采用失败测试、独立存储/查询、六写路径/监管、APP、实际新旧HTTP的顺序。
本机测试仅临时数据和受控进程；Windows/Linux特性由对应CI验证。新存储沿用现有
模块风格和安全原语，无新依赖/数据库/后台任务；已有实现不重构。失败时保留原
记录，从首个未证明的阶段继续，不能为通过测试收缩最终范围。

### 独立存储与查询开发检查点

FLS`39bda77`/`.18`/code223已实现`environment_actions.py`和上述request-only查询，六写路径、
退出监管及APP接入尚未实现，能力接口未开放。单条原结果不读安装历史、日志、包
列表或进程状态；不保存明文输入或key。查询复用现有安装身份及恢复门禁。

首轮Red为32失败/4通过（缺模块/路由，含子用例）；基础实现后12项/24子用例通过。
扩展认证、恢复占用、链接、刷新失败和读者跨原子替换后，六文件定向回归为
99项通过、2项平台跳过、59子用例通过；新增原子替换后目录同步失败及非法预留后，
六文件最终回归101项通过、2项平台跳过、59子用例通过。此处只记录本机已完成结果，后续测试及
Linux/Windows完整工作流另行回填；不将独立存储算作运行环境恢复已交付。
最终专项为19项通过、1个Termux硬链接子用例跳过、25子用例通过；Windows/Linux
工作流会实际执行硬链接边界，Windows符号链接则按权限边界跳过。

## 实施顺序

1. 冻结专用能力、只读原请求GET、严格白名单DTO、独立动作ID、容量及保留策略。
   沿用安装身份、session/CSRF及五字段手机索引；索引不保存包名、安装需求、
   地址、路径、日志或凭据。新能力仅在上表全部写路径接入后开放，只有能力404
   才允许保留旧协议；401/403/503不降级、不去掉协议字段重发。
2. 在任何包管理命令、日志暂存或重试认领前预留独立记录，绑定动作与输入摘要。
   复用现有作业锁、监管和父子事务，实码检查锁顺序；独立原结果不随安装历史
   裁剪、备份恢复或现场变化改写。最终结果只来自本次进程/确认的直接证据。
3. 处理`_poll_install_process`目前依赖读取触发终态的问题：由监管/显式写路径
   记录直接证据，新GET不poll、不保存、不扫描日志、不执行pip/运行器命令。
   无证据的中断保持unknown；记录或清理失败不能转为确定未执行。
4. 手机先保存索引再派发；覆盖能力、安装身份、索引等待及HTTP的会话/页面代次。
   原生未知入口改为只读查询；统一操作记录重建manager后只需request ID恢复。
   取消、重试和确认均有独立ID；明确新操作再次确认并生成新ID，不重放原操作。
5. 原结果与当前作业/日志分区显示。后台隐藏正文、停止页面轮询；旧200/401和
   set-cookie不能影响新面板、导航或会话。确认弹窗跨后台、切面板或关闭后失效。
6. 完成隔离的新旧后端HTTP配对、页面生命周期与布局回归、全部CI及APK，回填
   精确SHA、有效期和有限审阅范围。用户手测单列，不做ADB或安装APK。

## 验证与边界

测试只使用临时目录、loopback、固定小文件和受控假包管理进程。不得真实安装/
卸载包、运行业务脚本、探测代理或替换稳定面板。先写失败回归，再实现新契约。

- 六类动作覆盖派发前持久失败、响应丢失、重复ID和输入冲突；未知不重复POST。
- 开始/取消/重试/确认相互独立；受理取消后作业仍可正常成功，确认不等于成功。
- 删除可变历史、重建当前包或运行器状态后，原回执字节和结果不变，GET零命令/
  写入/日志扫描。旧能力404可用，401/403/503及坏DTO保持错误。
- 监管退出、无退出码、强制终止、线程/进程启动失败、每个落盘失败点及双worker
  认领必须有准确证据；保留现有备份/依赖资源维护及Windows进程监管回归。
- 手机前后台、manager/面板替换、关闭页面、迟到200/401及确认弹窗失效；恢复
  成功不触发导航到旧作业或自动读正文。浅深色、窄屏/横屏和双倍文字可操作。

新接口最终路径、DTO和错误码须在实现前补入此方案并逐分支追踪，当前不假定
后端已支持。不得用这一子批关闭全量M5/M6/M7、固定签名、覆盖升级或用户验收。

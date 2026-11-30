# 脚本拉取与导入的原请求恢复

本批接续目录删除之后的M5。FLS后端候选`6626c32` / `20261130.17`（222）
已实现以下独立回执、只读查询及六条写路径。三打包成功；测试修正`d986611`的
Native `46358008053`已通过两平台原回执专项，完整终态仍待收取。
APP `.140+154`已接入五字段索引、严格原回执、六写路径、上传派发/回包代次与原生查询区；
当前为未完成配对的开发候选，页面/全量CI及实际HTTP配对仍需验证，不能据此宣布本批完成。
基线为FLS `578518d` / `20261130.16`及APP `.139+153`；两仓继续使用develop。
完整目标仍是全量Flutter新前端、主题一致性和配对验收，不以本批替代M6/M7。

## 已核对的缺口

- `PanelScriptPullManager.submitFile/submitRepository`已有request ID，但
  `PanelApiClient._actionKind`未识别两条提交路由，手机没有派发前持久索引。
- `PanelScriptImportManager.submit`走`postMultipartFile`；该HTTP路径未接入
  `_recordAction`、安装身份绑定及完整派发代次检查，须复用JSON路径的相同约束。
- 后端`native_pull.py`、`native_repo_pull.py`、`native_import.py`均通过
  `DirectoryJobLock`刷新可变作业历史；各自只保留最近200条及活动项。
  历史丢失不证明请求从未受理。
- 文件/Git拉取的`_refresh_locked`会检查当前目标，并可清理失联作业的临时现场。
  现有状态、历史或按request ID搜索列表均不能替代独立原请求结果查询。
- 导入表单当前严格要求`request_id/path`及单个文件；新字段须由后端显式支持，
  不能由APP直接发送后靠404/校验失败自动重传文件。
- 两个页面的`_submit`会复用内存`_pendingRequestId`，异常后仍从提交入口发送POST。
  当前轮询和回包主要检查mounted/刷新代次，没有覆盖前后台、manager更换及所有
  上传准备等待点。新协议须把未知提交入口切为原结果查询，并补齐这些实际页面边界。

实码入口：APP `panel_script_pull_manager.dart`、`panel_script_import_manager.dart`、
`panel_api_client.dart`、`panel_action_store.dart`、`panel_action_recovery.dart`；
FLS `routes/scripts/native_pull.py`、`native_repo_pull.py`、`native_import.py`、
`directory_jobs.py`及既有签名回执/安装身份实现。文件路径相对于各自仓库。

## 用户流程

保留当前拉取、上传进度、作业历史及取消入口。新提交先核对后端能力和安装身份，
手机保存既有五字段索引后才派发。索引不增加URL、代理、服务器路径、本地文件路径、
文件名、内容、上传字节或凭据。手机记录失败、后台、切面板或身份更换均阻止迟到派发。

丢失响应或APP重启后，统一操作记录只用原request ID读取原回执，不搜索当前历史
推断结果，不重新下载、clone或上传。原结果与当前作业分开展示；用户明确检查当前
作业时才读取现有状态/日志。过期或缺失回执保持未知，不能提示可安全重复提交。

取消请求与作业最终停止分别表达。原取消被受理不等于文件已经停止写入，开始请求
的结果也不能被一次取消请求覆盖；取消本身须有独立新request ID及原请求回执。
新重试是重新确认目标和输入后的新操作，不提供自动重放或自动恢复上传。

## 后端实施顺序

1. 先冻结独立能力及request-only查询契约。查询只读自己的有界签名记录，复用
   会话、安装身份、目录恢复门禁和no-store；禁止读取作业历史、scripts、任务、
   Git、代理配置、上传暂存或会创建/退休身份的probe。
2. 记录覆盖文件拉取、Git拉取、文件/归档导入和各自取消；内部绑定request ID、
   job ID、操作类型及输入HMAC，公开只返回白名单原次状态和有界错误码。
   公开不包含路径、URL、主机、代理、内容、SHA或输入指纹。
   prepared/运行中未形成终态证据时保持未知；最终回执冻结，后续现场变化不能改写。
3. 复用现有DirectoryJobLock/owner、工作区和命令监管，不另起持久执行器。
   对新协议在副作用前保存受理意图，在实际发布、取消受理或确定未启动后保存结果。
   上传临时文件的接收、摘要和清理也纳入时序，不能先发布再建立原请求记录。
4. 结果发布失败或worker中断保持未知；禁止借当前目标相同或不存在补算原次成功。
   同ID不同类型/输入冲突；相同原请求不得再次启动下载/clone/导入/取消。
   独立回执不随最近200条作业历史裁剪，容量与保留策略须在写码前固定并覆盖测试。
5. 新协议显式协商，旧Web/旧客户端保持现有行为。能力不存在时只禁用不受支持的
   新恢复能力，不自动换用Web写操作；401/403/503不能当作版本不兼容。

最终路由、字段白名单、取消状态及保留数值须在服务实现前补入本规格，并实码追踪
所有受理、线程启动、发布、异常、取消和回执失败分支；本文不提前宣称supported。

## 冻结的v1契约与实施边界

以下v1已由文首后端候选实现；自动化平台验证与APP配对状态单列，不将契约当作验收。

| 接口 | 约定 |
| --- | --- |
| `GET /api/scripts/transfer-action-capabilities` | `ok`及`capabilities`；v1明确返回`version: 1`、`original_results: true`、三种transport和`start/cancel`动作、`max_records: 4096`、`max_record_bytes: 16384`、`automatic_expiry: false`。仅全部六条写路径接入后开放能力 |
| `GET /api/scripts/transfer-action-requests/<request_id>` | `ok: true`及`receipt`；只读独立签名记录，缺失404、无效ID400、损坏/不可读503；200中的unknown仍为未知 |
| 现有file/repo开始POST | 原字段加`record_result: true`；显式协商，不能忽略错误flag。请求携带既有`X-FLS-Installation`，旧无flag客户端保持原契约 |
| 现有import开始POST | multipart原字段`request_id/path`、单file，加唯一`record_result`且值严格为`true`；其他值、重复/未知字段拒绝，不能失败后去flag重传 |
| 三种现有cancel POST | 新协议body严格为`request_id/record_result`，后者为bool true；目标job ID仍在URL。取消ID与开始ID不同，各自记录原次结果；旧空body行为保留 |

公开`receipt`严格八字段：`request_id`、`kind: script_transfer`、`transport`（`file/repo/import`）、
`action`（`start/cancel`）、`state`（`unknown/recorded`）、`status`、`job_id`、`code`。
两个ID均为32位小写hex；尚未持久绑定作业时`job_id`为null，不猜作业ID。
不返回时间、输入指纹、路径、URL、文件名或内容；手机沿用原五字段索引，kind为
`script_transfer`。UI只能从原回执取得job ID，检查当前作业须另行明确触发。

- prepared公开为`state: unknown/status: unknown/code: interrupted`，即使作业ID已绑定也
  不表示执行完成。GET不会判断worker是否存活、读取历史或把当前目标补算为成功。
- finished开始回执的status为`completed/failed/cancelled/rejected/unknown`；只有实际本次
  发布完成并形成持久终态证据才能completed，code为`published`。拒绝/确定未启动与
  开始后确定失败分别表达；发布或清理边界不明为unknown，不使用当前目标推断。
- finished取消回执的status为`accepted/rejected/unknown`；accepted的code为
  `cancel_requested`，只证明本次取消受理已持久化，不证明worker已停止。开始回执
  的cancelled只能来自该worker确认取消后的终态；取消回执不能改写开始回执。
- rejected的code限定为`invalid_request/target_exists/not_found/not_cancellable/busy/worker_start_failed`。
  入参各类错误统一映射`invalid_request`，活动数量/父目录占用映射`busy`；原接口
  仍可在直接响应中保留现有校验code。只有明确未开始副作用的分支才能rejected。
- failed的code按transport限定：file为`download_failed/too_large/target_exists/path_changed`，
  repo为`clone_failed/target_exists/path_changed`，import为`import_failed/too_large/target_exists`；
  均须证明本次尚未发布。取消终态固定`cancelled`；unknown限定为
  `interrupted/job_persistence_failed/cleanup_failed/publish_unknown`。未列出的状态、
  错误或不符合阶段的组合拒绝解析，禁止透传异常文本、远端正文或任意历史字符串。

记录位于`BASE_DIR/.script_transfer_requests`，独立于可恢复的data和scripts；单记录
16KiB、最多4096份（prepared与finished合计），不自动过期、淘汰或随200条历史裁剪。
达到上限拒绝新的副作用，已有ID仍可查询；不提供隐式清空或用旧ID再执行的入口。
写入和容量预留用单一跨worker记录锁，保留原文件字节及签名校验。原结果GET不取
写锁、不创建目录或身份。开始预留记录后释放记录锁，再进入现有作业域锁；
允许域锁内写回记录，禁止持有记录锁反向等待域锁。

import先设置现有65MiB请求上限；Werkzeug有界接收的临时流仅在当前请求内读取，
在FLS显式上传暂存、作业历史写入或启动worker前完成输入摘要和prepared回执。
摘要后复位临时流，沿用现有分块暂存/校验和清理；不把文件读入手机或服务端整块内存。
接收中断、摘要失败及prepared失败均不得启动导入；APP已保存的索引仍查询原ID，
没有回执也不能自动再上传。临时流和显式暂存的不同阶段分别测试，不能只测最终发布。

### 已追踪的关键分支

| 实码 | 新协议接入要求 |
| --- | --- |
| `native_pull.py:api_script_pull_submit/_run_pull/_finish_or_fail` | owner与历史保存前预留原记录；在线程启动前绑定job；实际publish后的直接证据单独收尾。`_finish_or_fail`目前可用`_target_matches`推断complete，禁止将该推断写入独立原回执 |
| `native_repo_pull.py:api_script_repo_pull_submit/_run_clone/_finish_or_fail` | 复用原目录owner、stage和命令监管；对线程返回、publish和清理分别留证。原helper会用`_repo_target_matches`检查当前目标，不能作为独立原结果的来源 |
| `native_import.py:api_script_import_submit/_run_import` | 表单校验/摘要/prepared/显式上传暂存/作业绑定/worker按序推进；file及ZIP/TAR两类publish均接入。`terminal`与实际发布意图分开，通用异常不能把发布后失联报告为确定未写入 |
| 三个`api_*_cancel` | 先保存独立取消prepared，再在域锁内持久cancelling，最后记录受理；末次记录失败保留unknown。GET及重复ID不再调用cancel.set或保存cancelling |

线程所需签名上下文显式作为内存参数传入，不把key保存到job历史或回执。
进程退出后prepared维持unknown；旧Web的现场协调可继续使用原路径，新原结果GET
不触发该协调。后端实现须逐分支测试后再宣称能力开放；本文冻结不计为已实现。
完成发布后、写completed前还须同步本次目标及父目录，沿用已有Linux/Windows持久
发布原语；同步失败仍未知。测试覆盖发布前后、目录同步及终态回执的各失败点，
不能只以线程返回、历史保存成功或下载字节100%作为完成证据。

### 后端候选验证检查点

FLS `6626c325ad83ff10907129f710998ab22cb66bcd` / `20261130.17`（222）已推develop。
独立记录为`fls_manager/script_transfer_actions.py`，路由适配为
`routes/scripts/native_transfer_actions.py`，六条既有写路径及三个worker已接入；
key只传内存，历史不保存key或原回执副本。原结果与现场推断代码分离，能力只在
该六路径接入后加入。Windows私有Git暂存的只读对象在同步时暂时解除只读并还原，
发布使用不覆盖的写穿透移动；旧客户端沿用既有发布路径。

初始缺失实现的Red为8失败/1通过，存储及查询实现后4项/5个子用例通过。
定向扩展覆盖旧file/repo/import、跨worker、通用原回执、安装身份、工作区及夹具：
89项通过、2项平台跳过、94个子用例通过；最终新增两文件19项/26个子用例通过。
multipart前置解析曾绕过旧可配置请求上限，修正后又由原断言发现超限错误码差异；
两项均按旧上传上限/CSRF断言修正，没有放宽测试或自动去掉flag重传。

[Native 46357013337](https://github.com/liyw0205/fls/actions/runs/46357013337)
曾暴露Windows故障夹具只patch Linux发布函数：199通过/10跳过/453子用例通过及1失败。
`d986611`改为按平台patch实际发布函数并断言调用次数，产品不变；旧run被新push并发取消，
不能计成功。新[Native 46358008053](https://github.com/liyw0205/fls/actions/runs/46358008053)
两平台原回执专项成功，完整终态仍需收取。Module `46357013291`、Desktop `46357013326`、
EXE `46357013317`在产品`6626c32`均真实打包成功，正式发布跳过。
APP `.140+154`本机静态检查完成，自动化和HTTP配对结果后续回填，不更改`.139`旧成功证据。

## APP接入与验证

复用统一五字段索引和恢复列表，新增严格DTO及领域manager。multipart路径在任何
网络派发前完成记录及身份绑定，等待异步本地文件准备/索引时仍受页面代次保护。
响应和set-cookie亦须拒收旧会话回包；上传字节进度继续显示，不把发送完毕当作导入完成。
跨页返回、后台隐藏敏感信息、401退出及新旧面板切换沿用已有原生页面约束。

验证只使用临时目录、loopback测试服务、固定小文件和受控Git夹具，不运行真实业务
脚本或触发真实代理探测。先留以下失败证据再实现：

- 三种开始操作在派发前记录失败/等待、失联回复、worker中断及重启只读查询。
- 各种取消的原受理结果、重复ID、作业继续完成/已终止和独立新取消ID。
- 终态回执不变；删除/裁剪可变历史及重建目标后原GET仍不读现场、不重放。
- 回执写入各失败点、签名/重复字段/大小/链接异常、跨worker和安装身份不一致。
- multipart索引未保存时零网络上传；后台/切面板/迟到401不派发或污染新页面。
- 新旧真实HTTP配对，原请求与当前作业分区的浅深色、窄屏/横屏/大字及确认交互。

完成后递增两仓产品版本、提交推送develop并核对完整Native、三打包、Android全套
测试和APK；回填确切SHA、工作流、产物、有限视觉审阅及用户手测待办。
发布签名、覆盖升级、最终全量矩阵及用户手动验收仍由M7完成，不提前合并或发布。

# 面板文件与脚本作业的持久恢复

本计划接续任务保存恢复，属于 M5。最终范围包含文件新建、目录新建、编辑、
普通文件删除、文件或目录改名，以及拉取、导入和调试等已有长作业。
按文件写操作、改名、长作业三批完成；不重新实现已有文件页面或下载进度。
两仓只推进 develop，不执行真实脚本，不替换稳定服务，不做 ADB。

## 实现前实码与缺口

2026-11-30 实现前检查后端 `094ebb5` 及 APP `9b5ad6f`；本批已完成项以末尾检查点为准：

| 操作 | 当前实现 | 需要补齐 |
| --- | --- | --- |
| 文件与目录新建 | POST /api/scripts/file；独占创建，文本上限 2 MiB | 没有原请求 ID、签名回执或跨 APP 重启索引 |
| 文件编辑 | PUT 同路径；revision 冲突与暂存发布保护 | 当前 APP 失联后读取现值并比较正文，不能证明原保存结果 |
| 普通文件删除 | DELETE 同路径；revision 含引用预览，运行中拒删 | 没有原请求回执；不能用当前不存在证明原次删除成功 |
| 文件与目录改名 | operation_id、持久记录、显式恢复或回滚 | 旧状态 DTO 读取当前路径和任务生成 actual，不能作为独立原回执；手机未持久记录 |
| 单文件与 Git 拉取 | request_id、作业 ID、下载进度、历史、取消 | 查询通过内存作业及加载逻辑；发布中会检查当前目标来推断完成，不能直接复用为历史原结果 |
| 文件与归档导入 | multipart、request_id、持久作业与发布保护 | 需核对原请求只读查询、上传前记录、进程恢复和取消请求身份 |
| 脚本调试 | 显式启动/停止、持久作业、日志与历史 | 需核对统一索引及原启动/停止结论，不以活动进程推断原受理 |

依据为 FLS `routes/scripts/native_files.py`、`script_files.py`、`script_rename.py`、
`routes/scripts/native_pull.py`、`native_repo_pull.py`、`native_import.py`；
APP `panel_script_files_manager.dart`、`panel_script_files_view.dart`、
`panel_script_pull_manager.dart`、`panel_script_pull_view.dart` 和 import manager/view。
表中未核对完的契约保持待完成，不把旧 history GET 或重复 POST 当作新协议。

## 第一批：文件新建、编辑与删除

实现影响面固定为 FLS `script_file_actions.py`、`action_receipts.py`、
`routes/api.py` 和 `routes/scripts/native_files.py`，以及对应回归测试和 CI。
复用旧文件写处理函数；新增可选写前观察点，仅用于判断错误发生在副作用前还是后，
不另写一套路径/revision/运行及引用校验。外层仍按任务锁、文件锁、storage 顺序执行。
专用 `GET /api/script-file-actions/capabilities` 与
`GET /api/script-file-actions/requests/<id>` 不进入文件目录或任务读取。
七字段原结果为 request_id、kind=script_file、action、state、saved、changed、code。
action 为 create_file/create_directory/edit/delete；未知阶段的 saved/changed 均为 null。
完整原回执及输入分别域隔离 HMAC，记录不含路径、正文、引用或 revision。
原调用成功且文件目录完成 flush 后才能记录完成；副作用开始后的任何错误均保持未知。
明确副作用前的业务拒绝可持久记录 rejected；重复 ID 返回旧结论且不进文件逻辑。

规划自审：A1-A10 均对应本节与验证章节；B3/B5/B6/B9/B10/B11 适用。
B1/B2/B4/B7/B8 不适用：无 DDL、新依赖、性能承诺、批量业务操作或真实数据删除。
C1/C2 分后端契约、APP 索引/页面、实际配对三个检查点。TDD 和完整审查均适用。
图谱已检查后端导入影响，实际 rg 复核文件路由、TASK_FILES_LOCK 的重入与目录门禁；
无既有 tracked 改动。失败回到对应测试定位；开发代码通过 Git 保留可审查差异，
不操作稳定服务或运行数据，不扩大为目录递归删除。

增加独立能力 GET，路径避开旧动态路由；仅其 404 可回退旧协议。
新版显式启用 record_result，并提供独立 request_id；保留现有 Web 与旧 JSON 行为。
复用现有路径、文本上限、revision、任务引用、运行状态和文件发布校验。
持久原回执由意图 HMAC 和回执 HMAC 保护，只保存身份、阶段及结论；
不保存路径、正文、任务命令或环境变量。

手机仍只保存面板、安装身份、kind、request ID、UTC 时间五字段。
专用 request-only GET 不依赖当前文件、任务、引用或草稿；路径改名、删除、
同名重建或正文后续变化都不改变原结论。GET 不创建、修复、清理、重试或恢复执行。
存储占用、损坏、丢失及中断均保持未知，未知不授权重复写入。

写前回执、文件发布、完成回执之间存在中断窗口：没有可靠完成 checkpoint 时
必须保守报告未知，不比较当前文件推断成功。拒绝结论只在可证明没有写入时记录。
使用现有目录作业门禁、任务锁和跨 worker 文件锁的既定顺序，不另建竞争锁序。

APP 复用文件列表和编辑页，新增原结果查询与统一操作记录入口。
新协议下失联后停止当前值比较和重复写入；已确认失败后重新编辑属于新的显式操作。
能力等待、索引等待和派发前均检查原生命周期代次；后台隐藏正文，旧 200/401、
切换面板、manager 替换和销毁不得刷新或退出新的页面。
目录递归删除仍须单独对照真实 Web 行为及影响确认，不能通过扩大普通文件 DELETE 暗中加入。

## 后两批

改名批已接续实现，当前验证与精确配对见
[改名恢复规格](PANEL-RENAME-RECOVERY-PLAN.md)。以下保留设计约束；改名不再是未实现项。

改名保留已有恢复与回滚，额外提供不读取 actual 的原请求结果；
恢复、回滚及调度器重载均为明确的新操作，不能覆盖原次结论。
路径与引用内容仍只在服务端现有业务记录中，手机索引不落盘。

拉取、导入和调试先逐项确认持久作业存储及请求到作业的映射，再提供 request-only GET。
启动和取消的原受理、当前作业进度及最终执行结论分别展示，不混用。
multipart 在任何上传字节派发前记录索引；不得持久化源文件路径、下载 URL 或凭据。
原请求缺失时不能重传上传、重启拉取或重新运行调试脚本。

2026-11-30对`c0816e0`进一步实码核对：`script_rename.py`的同一记录会依次写入
prepared/moved/tasks_saved/succeeded，显式回滚还会改为rolled_back；现有GET的
`_rename_operation_payload`会读取当前源/目标及任务生成actual。后续独立原回执不能
直接映射这个可变记录，须保留原次完成/中断结论，并将resume/rollback视为新的明确
写操作；只读原结果不进入`script_file_target`、任务加载或`resume_script_rename`。

另已确认目录删除是实际Web功能：`routes/scripts/helpers.py`有“删除目录”表单，
POST `/scripts/delete/<path:rel_path>`在`routes/scripts/files.py`调用`shutil.rmtree`。
当前原生delete preview明确仅接受普通文件，APP菜单也不显示目录删除。这是全量原生
覆盖的已证实缺口，后续须另批设计目录范围/数量上限、任务引用和运行占用预检查、
确认与revision失效、部分删除/中断的原结果及恢复；不得标不适用或靠WebView验收。
本批普通文件DELETE不扩大到递归删除，未执行真实目录删除。
接续范围与验证要求见[目录递归删除方案](PANEL-DIRECTORY-DELETE-PLAN.md)，该批尚未实现。

## 验证与退出

1. 后端 Red 先覆盖新建文件/目录、编辑、删除，以及当前对象改变后原结果不变。
   覆盖冲突、运行中、引用确认、中断、各阶段落盘故障、跨 worker 同 ID 零重复副作用、
   签名损坏、重复字段、超限、链接、认证、安装身份、storage busy 和旧 Web/API。
2. APP 验证派发前索引、丢回复后重建 manager 只查原 GET、零草稿存储、零重放，
   并覆盖能力/索引等待、后台/替换/销毁后旧 200/401、窄屏/大字/浅深色。
3. 固定新后端 SHA 和真实旧版本运行 HTTP 配对；验证同名重建后原回执字节不变，
   且业务写入次数与明确提交次数完全一致，不仅断言当前文件内容。
4. 两仓递增版本、提交推送 develop，后端完整双平台与三打包、APP 完整测试和 APK
   到终态，保留失败与修正证据，再更新矩阵。用户手测、M6 全量复核和 M7 继续开放。

## 当前检查点

后端实现 `d4a9bf703f49096b6302451cb2fc60e7a267d8b9` / `20261130.6`（211），
接续CI拆分 `c0816e0d791b50d60f7bd25a86387f3c8c207a4c`，均已推develop。
实现第一批文件写操作原回执。APP `8cdb71d` / `.135+149`已实现七字段DTO、
派发前五字段索引、统一操作记录查询与文件新建/编辑/删除页恢复。
Android `46313071992`的113项文件专项、全部1605项及APK通过，第一批完整配对。
改名、长作业、目录删除、全量视觉和M7仍开放。

后端Red为专用能力404及record_result写入400；实现后新旧接口首批14项通过。
扩展新旧文件、storage busy、原请求和任务保存组合72项/171子用例通过、3项平台跳过；
最终补严格字段、引用/运行/版本、no-op及限制后聚焦27项/39子用例通过，
本机1项硬链接跳过。两真实worker同ID仅一次文件变更，测试最初误用了复制的Token而
失败CSRF；改为argv传入实际fixture TOKEN后通过，未放宽认证或改产品校验。

中断覆盖写前与写后、两阶段回执落盘失败、发布后读取失败及目录flush失败；
均不从当前文件推断。完成/拒绝只读回执保持原字节；签名、重复字段、矛盾类型、
超限、链接、安装身份及恢复占用均拒绝写入或返回未知，旧Web/API回归保持。
首轮Native `46306924644`终态cancelled：16/17 jobs成功，Windows storage busy
作业达到10分钟上限；实际日志为355通过/8跳过/700子用例，无失败断言，
Linux主回归1253通过/1跳过/1222子用例、两项既有tar警告。不能记为完整通过。
上一`.5`同Windows作业耗时9分49秒，新增测试后原作业过大；接续将8份原回执
测试拆成独立双平台作业，并加入既有统一reader回归。结构化比较确认原34份测试
文件全部保留，两作业仍各10分钟；增加逐项输出、耗时及60秒仅打印栈的诊断。
不增加测试/作业超时，不跳过业务断言，不以重跑掩盖终态。

最新Native [46309361942](https://github.com/liyw0205/fls/actions/runs/46309361942)
全部19 jobs成功；Linux主回归1253通过/1跳过/1222子用例，Windows storage
296通过/1跳过/437子用例；Linux/Windows独立原回执分别92通过、84通过/8跳过，
均287子用例。Module `46309361832`、Desktop `46309361841`、EXE `46309361781`成功，
均核对同一`c0816e0`。旧超时及修正链保留，不重跑已成功后端。

APP `.135+149`候选复用API的索引和安装身份校验；POST/PUT/DELETE明确启用新协议，
只有专用能力404回退，删除也在派发前复核页面代次。文件结果未知时禁止重复写，
只查询原ID；后台、面板替换、销毁后的旧提交/查询200与401不得改页面或登出新会话。
后台编辑器隐藏正文，拒绝结论须显式重新读取后开始新请求；普通目录递归删除未增加。
新增32项服务/DTO与81项Widget场景（含32帧四尺寸/双倍字体/浅深色候选截图），
另有2组真实新旧HTTP配对；113项服务/Widget及完整1605项已由Actions通过，
不将本机分析记作Flutter测试通过。

本机`panel_script_file_fixture.py --self-test`已在精确`c0816e0`和旧`ec318d8`
执行真实loopback HTTP：各4次文件写调用；新协议4次mutate与4份原回执，同名重建后
只读GET不触及当前文件/任务、不修改回执；旧版专用能力为HTML404，全部旧写参数不含
record_result/request_id。初次旧版自检误将HTML404解析为JSON，已按实际Content-Type
解析后保留404断言并通过；未改服务端或放宽APP能力降级。所有fixture正常退出。
APP完整CI/APK及有限图像审阅见下节；改名/长作业产品代码本批未改，M6/M7继续开放。

首轮APP`6ae56c2`/`.134`的Android `46312530224`终态failure：文件门禁80通过/33失败，
32项服务/DTO全部通过；其余既有专项通过。20项编辑场景因`byTooltip`实际定位到
`RawTooltip`却强转`IconButton`失败，13项后台/确认场景因直接paused→resumed
被`AppLifecycleListener`拒绝。接续`.135+149`精确定位IconButton，并按
paused→hidden→inactive→resumed模拟恢复；业务断言和测试数量均保留。修正后的
Android [46313071992](https://github.com/liyw0205/fls-for-android/actions/runs/46313071992)
113项文件专项及完整1605项、APK已通过，未因观察等待重启工作流。

## 完整配对与开发产物

APP精确SHA `8cdb71d9e98a3c8c606433e659a2b3201f8280d4`的Android
`46313071992`终态success：格式、静态分析、51/87/73/69/113项专项、完整1605项、
APK和develop artifact上传全部成功；三项正式版本/发布步骤skipped。
完整日志保留本机`.ai-memory/20261130/file-app-46313071992-success.log`。
10份实际HTTP配对文件均通过，其中新旧文件各验证4次明确写入；新协议丢回复后
重建manager，只读原ID查询且不读取当前文件/任务、原回执字节不变，旧版仅专用能力404回退。
旧脚本取消/控制等hit-test警告仍须按原场景核对，不以本批通过宣称全部点击有效。

- [开发APK artifact 15330794198](https://github.com/liyw0205/fls-for-android/actions/runs/46313071992/artifacts/15330794198)，到期`2026-12-13T21:48:54Z`；已下载、未安装。
- 本机`.ai-memory/20261130/apk-8cdb71d/app-release.apk`，11,867,513 bytes；SHA-256 `305314b499870f8db3956dc69e3b2b82896d3133de0dfae4eacdca9a3ec5c0ad`。
- 包`top.fls.fls_for_android`，versionName`0.1.135`/code149，minSdk24/target35；`apksigner verify`成功，v2签名。
- 仍为Android Debug，公开证书SHA-256 `9eee711c5b39ec43a89b6af4f97693b3c5528b2b7dd67c88128087bb8bca987d`，与`.133`不同；相异签名不能直接覆盖安装，M7固定签名及数据保留验收未完成，未读取或生成私钥。

UI artifact `15330114776`的文件恢复32帧已核对完整名字、尺寸及非空；范围为
records/edit/create_file/delete、浅深色、320x640/360x640/900x360/1280x720及双倍字体。
实际查看light320/dark360/light900/dark1280四张contact的16帧，未发现文字重叠；
只计有限实际审阅，不替代全部32帧或全APP视觉、真机键盘和用户验收。
文档提交不改变以上APK代码SHA。两仓仍在develop，main未改，不正式发布。

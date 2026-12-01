# 维护、控制与时间的跨 APP 重启恢复

控制子批候选 `0.1.159+173` 已接入 `panel_control` 五字段索引和统一原记录页。
`submit` 区分尝试/实际派发，安装身份和手机记录必须先于唯一 POST；后台、页面、
manager 或会话变化会阻止派发并保留已保存的原 ID。原记录只查询安装身份和
`control-requests/<id>`，不先读 `/info`、不进入控制页、不轮询或自动重启/停止。
签名 `phase` 与当前 `status`/boot 分开展示，原进程释放或失联不证明停止成功。

本机隔离真实 HTTP 自测已通过重启/停止各五场景：正常、丢回复、效果后终态写失败、
缺记录和坏签名。只读重连后仅两次 GET，原文件摘要和实际启动次数均不变；真实
旧端 `ec318d8` 的登录及缺安装身份接口也已验证。本机 Dart 静态分析通过，Flutter
行为/点击、32 帧新布局、完整 CI 与 APK 尚待工作流验证，不计控制子批已验收。
控制 HTTP 继续固定 `17311bb`，其他原 pin 不变；后端产品没有修改。源码子批既有
验证如下，时间、在线脚本/调试、全量 M6/M7 和手动验收继续开放，不合并发布。

源码子批已通过 APP 自动化和有限画面审阅：APP
`7665da869e03558acf23139b3aa24262ce9b0648` / `0.1.158+172` 的 Android
[46586016365](https://github.com/liyw0205/fls-for-android/actions/runs/46586016365)
终态成功：源码专项 63 项、全部 2715 项、22 份实际 HTTP 文件和 arm64 APK
通过；其中源码刷新/切换各五种新端和一种真实旧端，共 12 个 HTTP 场景通过。
正式发布跳过。以下后端产品和 APP 对接方式不变。

后端 `0fb046fadffa7974871d7438fb224980df20c490` /
`20261201.13`（244）已推 `develop`。单项 GET 增加可选 `checkpoint`，直接呈现
签名行的状态/错误，不改变存储或执行器；与 owner/resource 的当前观察分开。
本机源码/维护/安全更新 38 项与 40 子用例、加入控制/时间后的 65 项与 60 子用例
通过，测试集重叠不相加。Native `46583957246` 终态失败，21/22 jobs 成功；
Windows 日志测试在等待 owner 就绪时失败，随后临时日志锁清理遇到 WinError 32。
三实际打包 `46583957340`/`46583957341`/`46583957271` 均成功，不能据此称回归全绿。

测试修正 `ce80e4a77f1037fcc7310874c4e5713232e217fa` 已推后端 develop，仅改
`tests/test_directory_process.py`，产品版本及源码 pin 不变。真实子进程确定复现
共享输出游标导致 `OWNER_READY` 首字节被换行覆盖，以及半条 JSON 被提前解析。
夹具改为独立打开的只读句柄和完整换行分帧，保留原超时及所有进程树/日志锁断言，
补充失败时的退出码/stdout/stderr。两项回归在原 helper 上均再次失败、修正后通过；
本机相关 46 项和 35 子用例通过、1 项平台跳过。新 Native
[46588023735](https://github.com/liyw0205/fls/actions/runs/46588023735) 已终态 22/22
成功。原先失败的 Windows 日志步骤 31 项与 13 子用例通过，包含两项新回归的完整
目录进程/脚本步骤 69 项与 182 子用例通过、1 项平台跳过。三个版本检查工作流
`46588023743`/`46588023880`/`46588023631` 成功，但实际打包和正式发布均跳过；
实际产品构建成功证据仍属于上述 `0fb046f` 的三次打包，不算 `ce80e4a` 重打包。

[开发 APK 15458875585](https://github.com/liyw0205/fls-for-android/actions/runs/46586016365/artifacts/15458875585)
对应上述准确 APP SHA，11,687,638 字节，到期 `2026-12-15T06:12:56Z`，仅核对
元数据，未下载、安装或核对本包证书，release 仍用 debug 签名。
[UI 15458087012](https://github.com/liyw0205/fls-for-android/actions/runs/46586016365/artifacts/15458087012)
132,056,929 字节，到期 `2026-12-15T06:07:39Z`，完整下载 SHA-256
`6dc45670032e1e3204bb2468c28e7d0a340b78998a64a9cddd47e67c5b2ca35b` 与 GitHub
一致。ZIP CRC、新增 24 帧的准确名称、有界 PNG/解码/尺寸/非空检查通过；全部
8 张联系图实际查看，覆盖成功、未知、旧端，浅深色、320x640/900x360、双倍文字
的阶段/结果取景。可见区域未见明显重叠；长内容依靠滚动，不能证明全页同时可见，
也不是 Android 手测或全量 M6 验收。

APP `.158+172` 接入 `source_job` 五字段索引、派发前持久门禁、唯一派发与页面/
会话守卫；统一原记录页展示已保存阶段与当前观察，旧端缺字段不推断最终成功。
新增 exact HTTP 仅使用 `.13` checkout，原 21 份当前 HTTP pin 不整体迁移。
隔离本地 bare remote 的五种实际 HTTP 自测已通过：正常、丢回复、效果后终态丢失、
缺文件、坏签名；执行后源码另行变化，GET 仍只查原 ID、零 Git/线程派发、原文件
不变。Flutter 点击、生命周期、浅深色双倍字布局和完整 CI/APK 已由上述准确提交
通过，有限审阅边界单列。控制/时间子批仍未实现，其余 M5/M6/M7 门槛不变。

APP 首轮 `5c1ba46` / Android `46585356981` 的源码专项 61 通过、2 失败，
12 个真实 HTTP 场景（刷新/切换各五种新端和一种真实旧端）全通过。两项失败
为测试从 paused 直接切 resumed 的非法生命周期；改用既有完整生命周期辅助函数，
不放宽迟到 200/401、零登出或零重放断言。首轮未执行后续完整测试/APK。

后续控制和时间接入已核对：两者原单项 GET 都直接返回签名行 `phase`，可以与
当前 `status` 分开呈现，不应重复新增 checkpoint 或存储。控制 `start_returned`
只证明启动命令返回，`restart_observed` 是当前 boot 观察；时间 applying 阶段在
派发前已保存 apply_status=unknown，saved 与 apply 的结果继续分开。先复用原
DTO/接口；仅发现现有字段无法表达的具体缺口时再扩展后端。

2026-12-01 按 APP `c47dd78`、FLS `6987647` 实码核对。本文件是下一批 M5
实施规格，以下保留实施前盘点，接续进度见文首；data 恢复的候选、失败修正和 CI 另见
[data 方案](PANEL-DATA-RECOVERY-AUTH-PLAN.md)。总目标仍是全量原生前端，
本批之后继续在线脚本/调试等剩余 M5、全量 M6 和 M7；两个 `develop` 不合并发布。

## 实码与缺口

| 操作 | APP 现有实现 | 后端持久接口 |
| --- | --- | --- |
| 源码刷新/切换 | `PanelMaintenanceManager.prepare/submit/query`，`PanelSourceRecovery` 仅内存 | `POST source-jobs`、`GET source-jobs/<id>`，历史及阶段日志 |
| 重启/停止面板 | `PanelControlManager.prepare/submit/query`，内存恢复绑定 instance/boot | `POST control-requests`、`GET control-requests/<id>` |
| 时间四模式及单独应用调度 | `PanelTimeManager.prepare/submit/query`，内存恢复绑定配置 revision | `POST time-requests`、`GET time-requests/<id>`，历史 |

以上路由均在 `/api/about/native/` 下。后端 `source_jobs.py`、`panel_control.py`、
`time_jobs.py` 已在根目录独立存储签名请求，16 KiB 单项上限、1000 项容量满拒绝，
不按当前列表淘汰未知记录。相同 ID 不改变意图，后台进程派发有独立授权与监管；
GET 不发 Git、控制命令、网络取时或调度重载。复用这些执行器和持久存储，不另写
一套维护任务或引入手机持久草稿。

APP 的 `PanelActionRecord.kinds`、`PanelApiClient._actionKind`、
`PanelActionReceipt.fromJson` 和管理页当前未接入上述三类。关闭 APP 后只靠服务器
历史或手工输入 ID 查回，不能算已完成派发前索引与统一恢复。

还需保留原请求和当前观察的语义区别：源码 `_public` 根据 owner/resource 锁显示
运行或中断；时间 `_public` 对无 owner 的 applying 显示 unknown；控制 `_public`
读取当前 instance/boot 后可能显示 restart_observed。以上是查询时的观察，不是原
签名记录新增的完成证明。尤其 stop 后服务失联不等于停止成功，源码切换成功不等于
运行版本生效，时间配置 saved 不等于调度已应用。

## 采用的接入方式

1. 五字段 v1 索引增加 `source_job`、`panel_control`、`panel_time` 三类。仍只保存
   panel、installation、kind、request ID 和 UTC 时间；不保存源码 hash、控制身份、
   时间配置、自定义日期、日志或 Cookie。使用当前串行 store 和容量/损坏保护。
2. 以现有三个准确 POST 路由识别操作，复用 `_recordAction` 在派发前保存。安装身份
   无法核对、记录失败/已存在、后台/会话/页面变更时零 POST。已有记录不得重放；
   当前会话 operation 保留原 ID，明确区分“未派发”和“已派发但回复未知”。
3. 原请求查询只走安装身份 GET 与准确的三种单项 GET，适配已有严格 DTO。无需先
   加载 `/info`、源码历史、时间现值或当前控制能力；`/info` 会调用本地 Git 元数据
   读取，不可拿它当恢复的前置条件。安装身份不符、401、403、404、503 和损坏均
   保留索引；这些错误不允许重新 POST 或切换到 Web 写操作。
4. 管理页统一记录展示原动作和持久阶段，同时单列当前活动/启动观察。查询不打开
   全功能维护页、不轮询或自动确认。需要读取当前源码/启动/时间时，由用户明确
   进入对应页面，重新读取并确认；不能据当前值改写原请求结果。
5. 若沿用现有 DTO 无法清晰分离持久阶段和当前观察，则在现有单项 GET 增加可选
   白名单检查点字段及静态协议能力，继续复用签名 `_read`。新字段不泄漏签名、
   部署命令或路径；GET 不创建、修复或更新请求记录。旧客户端和 Web 继续兼容。
   实施前先以现有测试证明具体缺口，不预先创建新的原回执存储。

## 分批实施与验证

先实现源码刷新/切换完整纵向流程，再用同一索引模式覆盖控制和时间。每个子批都要
包含 manager/API、原生统一记录、生命周期保护和实际 HTTP 重建点击，不能只增加
kind 后宣称整个域完成。提交前重读当前双方源码与引用点，递增实际变更仓库版本。

| 边界 | 必须取得的证据 |
| --- | --- |
| 派发顺序 | store 写入完成早于唯一 POST；store 失败/容量满/损坏/重复均零 POST |
| 重建 | 丢回复后销毁 APP manager，保留 session 和五字段索引；只用原 ID GET 查回 |
| 只读 | 查询时封住执行器、Git、取时/调度和控制派发；签名文件逐字节不变 |
| 当前变化 | 源码后来变更、不同 boot、配置后来变更仍查原请求；当前观察独立呈现 |
| 未知 | accepted/running 无 owner、效果后终态写失败、缺失/坏签名均不推断成功或重发 |
| 生命周期 | 后台、遮盖、切换面板/manager、重登、dispose 后迟到 200/401 不污染新页面 |
| 兼容 | 确切旧端的缺能力和缺记录分开；认证/普通业务错误不误判不支持 |
| 布局 | 浅深色、320x640/900x360、双倍文字、长阶段和错误/确认，截图实际审阅 |

源码实际 HTTP 使用隔离临时仓库和本地 bare remote；不拉真实生产源码。控制使用
现有隔离 dispatcher 夹具，不停止/重启真实服务。时间使用受控取时和调度函数；
不改设备/宿主时钟。复用 `panel_maintenance_fixture.py`、`panel_control_fixture.py`
和 `panel_time_fixture.py` 的隔离边界，按需要扩展丢回复与重建验证。

后端若有改动，执行现有 source/control/time 的 Linux/Windows 回归、签名/容量/
并发测试和旧 Web 兼容；APP 完整 analyze/test/arm64 构建并固定配对 SHA。已有
20 份 `17311bb` HTTP pin 和新增 data `6987647` pin 不随本批批量迁移。新的端点
能力确有需要时单独加精确 checkout，避免把不同版本的通过结果合并计算。

本批所有适用操作自动化配对、有限画面审阅通过后，更新功能矩阵和六份总体文档，
标明准确 SHA、测试/产物与未验收边界。用户手测、全量 M6、发布签名和覆盖升级
属于独立门槛，不做 ADB、不操作签名密钥、不提前合并 `main`。

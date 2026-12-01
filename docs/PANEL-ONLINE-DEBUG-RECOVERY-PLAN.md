# 在线脚本与调试的跨 APP 重启恢复

2026-12-01 调试两条自动化配对完成：APP
`e3628d560e226916314b2680b10250fda5a80a72` / `0.1.162+176` 的
[Android 46629319939](https://github.com/liyw0205/fls-for-android/actions/runs/46629319939)
已终态成功，调试专项 235 项、完整 3008 项、25 份实际 HTTP 测试文件和 arm64
APK 通过。新增调试启动/停止各六种新端场景及各一个旧端场景共 14 项，在专项和
全套均实际执行。完整日志没有 hit-test 警告。调试固定 FLS `6d8a6bc` / `.14`，
其他域 pin 保持不变，不作为单一最终全域配对。

[开发 APK 15481065939](https://github.com/liyw0205/fls-for-android/actions/runs/46629319939/artifacts/15481065939)
11,699,382 字节，到期 `2026-12-15T11:06:47Z`；仅核对元数据，未下载、安装或
检查本包证书，release 仍使用 debug 签名。
[UI 15480775047](https://github.com/liyw0205/fls-for-android/actions/runs/46629319939/artifacts/15480775047)
138,437,959 字节，到期 `2026-12-15T11:02:10Z`；完整下载 SHA-256
`65a39b33095c28649a2acfd3e3cc335d5fa9e5ba791d350ea502777cdca9374a`
与 GitHub digest 一致。ZIP CRC 和新增 40 帧准确名称、有界 PNG 解码、尺寸及
非空检查通过；全部 8 张联系图实际查看。覆盖启动/停止、受理/未知/读取失败、
浅深色、320x640/900x360 和双倍文字，可见结果与当前作业入口未见明显重叠。
900 横屏为滚动后取景，顶部日期部分在视口外；320 长身份换行。有限审阅不替代
整页、全量 M6 或用户 Android 手测。其他 20 条在线脚本恢复及 M6/M7 继续开放。

APP `.162+176` 补齐调试安装身份查询的接收守卫：普通带守卫的查询不再
复用无守卫身份 Future，调试提交/原结果恢复在接收 cookie、CSRF 和身份正文前
校验页面与 manager。新增启动/停止、提交/原结果、迟到 200/401 共八项回归，
验证页面失效后会话不被替换、零 POST/原结果 GET，已有五字段记录保留。
上述完整 CI 已验证八项守卫回归。

## 历史验证与后端契约

上一测试修正 `4230041` 的 Android `46627975371` 已终态
226 项通过、1 项失败：六项字体/后台问题通过，取消确认等待用例把 Flutter
`RawTooltip` 错转成 `IconButton`；改为直接查找可用的 IconButton。接续
`fb1e8f9` 的 Android `46628573209` 为 234 项通过、同一旧等待断言失败。
`e3628d5` 直接查找可用 IconButton 后专项 235 项及全套通过，保留全部业务断言。

APP `.161+175` 首轮 `eb070dd` / Android `46625112799` 终态失败：调试专项
220 项通过、7 项失败，其中新旧端 14 个真实 HTTP 场景均通过。两项历史后台
用例的 HTTP 回调断言与恢复时 `pump` 冲突，一项取消确认后等待活动轮询页面
完全静止超时；另四项既有在线脚本窄屏布局在专项缺少 Noto 字体的环境溢出。
改用同步回调断言、等待停止按钮恢复可用，并为专项配置与完整 suite 相同字体；
接续验证保留全部业务断言，该轮不计全量通过，也未执行完整 suite 或 APK 构建。

2026-12-01 APP 接续候选 `.161+175`：调试启动/停止已接严格能力与七字段回执、
派发前五字段索引、独立停止 ID、只读恢复及明确打开当前作业。新增真实 HTTP
重建点击、保存期间页面替换/后台/遮盖/销毁及迟到响应、浅深色双倍文字画面用例。
真实后端夹具启动/停止各六种场景和两个旧端场景已在本机通过，原结果 GET 不改变
真实命令效果、启动/停止次数或回执字节。Flutter 专项、完整 CI、APK 和新图审阅
当时尚未完成，后续完成情况见文首。当前组 HTTP 固定 `6d8a6bc`，其他域 pin 不变。

2026-12-01 后端接续：FLS `6d8a6bc` / `20261201.14`（245）已推送 `develop`，
实现本组调试启动/停止两条的独立结果，APP 配对完成证据见文首。新增能力为
`GET /api/scripts/debug-action-capabilities`，原结果为
`GET /api/scripts/debug-action-requests/<id>`；POST 使用 `record_result: true`。
七字段 DTO、冻结结果、容量及错误边界见后端
[固定契约](https://github.com/liyw0205/fls/blob/6d8a6bcec60bf349bf7185ef352f4b45374e5118/docs/SCRIPT_DEBUG_ACTION_RESULTS.md)。
停止期间当前记录消失已补未知结果/禁止重放回归。修正后本机调试五文件 44 项及
27 个子用例通过，1 项因 Termux 缺少硬链接能力跳过；修正前扩展七文件 137 项及
83 个子用例通过，两者不能相加。Native
[46618633530](https://github.com/liyw0205/fls/actions/runs/46618633530) 最新核验为
已终态成功，22/22 jobs 全部通过。原结果任务 Linux 为
270 项/512 子用例通过、3 跳过，Windows 为 261 项/505 子用例通过、12 跳过，
其中本批两文件用例均执行，Windows 仅跳过 POSIX 权限/链接专用用例。
Module `46618633452`、Desktop `46618633280`、EXE `46618633366` 均实际打包
成功，正式发布全部 skipped。本轮 APP 版本和 HTTP pin 不变；其他 20 条尚未
实施，不计整个在线脚本域完成。调试两条配对完成后，接续下方源管理五条。

2026-12-01 按 APP `438bbb3`、FLS `ce80e4a` 实码盘点。本文是后续 M5 实施规格，
不是已实现声明。现有原生目录、详情、Markdown、安装进度、源管理和调试页面继续
复用；本批补跨进程原请求恢复，不重建脚本市场或执行器。时间候选 Android
`46604060141` 已终态通过 2898 项/127 项时间专项/24 份实际 HTTP/APK，新增
40 帧及 8 张联系图有限审阅完成，准确证据见[维护恢复规格](PANEL-MAINTENANCE-RECOVERY-PLAN.md)。
接续按下列批次推进；全量 M6、新主题、最终配对和 M7 发布验收保持独立开放。

## 实码盘点

APP `PanelOnlineScriptsManager` 有 20 个写路由，`PanelScriptDebugManager` 有 2 个。
下表路径分别省略 `/api/online-scripts` 和 `/api/scripts`。安装/更新共用 install，
普通任务导入和安装附带任务导入分开；同一方法分出的两个 task-link 路由分开计数。

| 域 | 写入口 | 当前原请求/作业读取与缺口 |
| --- | --- | --- |
| 源 JSON | `PUT /source` | 只有当前 JSON/revision；提交没有 request_id，不能用当前相同内容证明原保存成功 |
| 源刷新 | `POST /refresh` | 有 request_id 与 refresh-status；状态按当前源/失败项增加观察，不是独立原动作结果 |
| 刷新重试 | `POST /refresh-retry/<original>` | 已有新 request_id；原刷新与重试结果须分开 |
| 刷新确认 | `POST /refresh-confirm/<original>` | 当前不携带独立动作 ID，会改变确认状态 |
| 刷新恢复 | `POST /refresh-recover/<original>` | 当前不携带独立动作 ID，属于显式写操作 |
| 独立任务导入 | `POST /import-tasks/<script>` | 有 request_id，后续确认/重载/归档会改变该记录 |
| 导入确认 | `POST /import-tasks-confirm/<original>` | 缺独立动作 ID |
| 导入重载 | `POST /import-tasks-reload/<original>` | 缺独立动作 ID，不能用当前调度器成功证明原重载成功 |
| 导入归档 | `POST /import-tasks-archive/<original>` | 缺独立动作 ID，保留明确 archive 确认 |
| 任务源同步 | `POST /task-link/<script>` | 有 request_id，后续确认/归档会改变该记录 |
| 刷新失败项同步 | `POST /refresh-task-link/<refresh>/task-link/<script>` | 有 request_id 和 origin_refresh_request_id，不能串到另一刷新 |
| 同步确认 | `POST /task-link-confirm/<original>` | 缺独立动作 ID；当前 status 还会检查现有缓存，不可充当原结果 |
| 同步归档 | `POST /task-link-archive/<original>` | 缺独立动作 ID，保留 archive 确认 |
| 安装/更新 | `POST /install/<script>` | 有 request_id/install_id；log/state 包含可变恢复、停止及后续任务结果 |
| 安装停止 | `POST /install-stop/<install>` | 缺客户端动作 ID；停止受理与进程树实际退出须分开 |
| 安装重试 | `POST /install-retry/<install>` | 缺客户端动作 ID；原作业/新作业 ID 关系须保留 |
| 启动回执重试 | `POST /install-start-retry/<install>` | 缺独立动作 ID，不得在 GET 中启动 |
| 安装任务确认 | `POST /install-task-confirm/<install>` | 缺独立动作 ID |
| 安装任务重试 | `POST /install-task-retry/<install>` | 缺独立动作 ID，保留发布前任务检查及去重 |
| 安装调度重载 | `POST /install-reload/<install>` | 缺独立动作 ID |
| 调试启动 | `POST /debug-runs` | 有 request_id，managed 作业 ID 与之相同；debug-requests 从可变历史查找原提交 |
| 调试停止 | `POST /debug-runs/<debug>/stop` | 服务端生成 stop_request_id，手机无法在发出前索引；同作业后续停止会改变原记录 |

关键来源：APP 两个 manager 及 `panel_online_script_admin_view.dart`、
`panel_online_scripts_view.dart`、`panel_script_debug_view.dart`；后端
`routes/online_scripts/{source_json,refresh,install_select,task_link,install,logs}.py`、
`routes/scripts/{native_debug,debug}.py`。开始各子批时再次对照 Web 和 API 调用，
新增写入口必须纳入清单，不以这个静态计数代替全量矩阵核对。

## 原结果契约

沿用现有 installation、session/CSRF、五字段手机索引和 `receipt_io`；不新建
作业执行框架，也不改变监管进程、目录租约、发布事务或取消边界。

1. 新客户端以可选 `record_result: true` 请求独立动作结果；后端能力显式声明。
   每个实际写操作在副作用之前持久化原动作 ID。首次作业沿用其 request_id，
   后续确认/重载/停止/归档使用新的 request_id，关联父作业/请求由服务器保存。
   相同 ID 和不同意图冲突拒绝；APP 已记录过的 ID 只 GET，不通过重 POST 恢复。
2. 独立 `online-script-action-requests/<id>`、`debug-action-requests/<id>` 只读接口
   仅读该域原结果，不先读当前缓存、脚本路径、历史列表或日志。GET 不取文档、不
   访问下载源、不扫描输出、不发命令、不修复记录、不取当前缓存推断成功。
   调试两条已按文首提交固定，在线脚本接口仍为拟定；各组开始实现前分别固定
   最终路由和 DTO，不把调试后端完成计作 APP 或其他 20 条完成。
3. 原结果包括白名单 action、原 ID、父 ID/作业 ID（适用时）、持久阶段、受理/
   保存/发布/调度/停止受理等有限结果及稳定错误代码。执行器可推进未终结记录；
   已终结的原结果不随后续确认、归档、重载或重试改变。当前活动、输出一致性和
   日志必须由用户明确打开当前作业后另查，并与原结果分开展示。
4. 调试启动受理不等于脚本执行成功，停止受理不等于整树退出；源缓存保存不等于
   任务已同步，任务发布不等于调度已应用，安装完成不等于附带任务导入完成。
   后续显式新操作不能回填或覆盖先前未知操作的结果。
5. 使用独立持久结果，避免历史裁剪、同路径新作业或删除原脚本使查询误指向其他
   操作。容量满拒绝新写，不自动淘汰未知结果。确定每域条数/单条字节上限、签名
   校验和新旧行为兼容后写入规格；手机仍只存 panel/installation/kind/id/time，
   不存脚本路径、JSON、任务内容、命令或凭据。
6. 旧 Web/API 不要求新字段，原响应兼容。新 APP 仅在确认缺能力时限制新写操作，
   不把普通 401/403/业务 404 当版本不兼容。副作用后的保存失败显示未知，不能
   返回“未执行”并开放自动重试。

## 分批交付

调试第一组 APP 的实码接入点：

- `panel_script_debug_manager.dart` 先校验能力，再复用安装身份和 session 派发守卫。
  新启动/停止都传 `record_result: true`；停止单独生成动作 ID。已尝试的 ID 只查询
  原结果，不能因网络异常或重建 manager 再 POST。区分 ID 已登记与请求已派发。
- `panel_action_store.dart` 增加 `script_debug`，手机仍只持久化五字段；
  `panel_api_client.dart` 同步两 POST 识别、所有严格 kind 集合、派发前持久化和
  调试 GET/POST 的旧会话回包守卫。身份/存储/可见页门禁失败须保持零派发。
- `panel_action_recovery.dart` 新增严格七字段解析及合法状态组合校验，确认启动
  ID 等于调试 ID、停止 ID 不同；统一恢复页只查 installation 和原结果 GET。
  当前作业/日志另设明确入口，受理和退出结果分别展示，不从当前历史推断原结果。
- `panel_script_debug_view.dart` 加入后台、遮盖、替换/销毁和 manager/session
  变化的派发前守卫。保留独立 pending start/stop ID；停止未知不能被自动刷新得到
  的当前状态改成成功。普通当前作业轮询与原结果查询分开处理。
- 保留旧 Web/API 兼容回归，APP 确认缺能力时限制新写，不回退成无记录派发。更新
  manager/store/widget/文件入口夹具，补零/唯一派发、生命周期及新旧端真实 HTTP
  重建点击测试；HTTP 仅为新调试组固定该后端 SHA，不批量改其他域 pin。随后 APP
  递增版本、完整 CI/APK、浅深色窄屏/横屏大字画面实际审阅，才能计两条配对完成。

先做调试启动/停止两条，固定后端原结果契约并配对 APP。再按源保存/刷新五条、
任务导入/任务源同步八条、安装七条推进，四组共 22 条。
每组须完成后端回归、APP 索引/门禁/原结果页、准确 SHA 的真实 HTTP 重建点击和
完整 CI/APK 后再计自动化通过。不要用第一组成功关闭整个在线脚本域。

### 下一组：源管理五条

已按当前 `source_json.py`、`refresh.py`、`online_scripts/constants.py` 和
`source_coordination.py` 核对接入边界，以下仍是实施要求，不代表后端已支持：

- 源 JSON 保存保留现有 4 MiB 缓存/8 MiB 请求限制、规范化及 revision 冲突保护。
  独立回执只在实际保存和后续读取均成功时确认该次保存；副作用后的异常保持未知。
  手机索引不存 JSON 或 revision，恢复查询不读取当前源 JSON 来推断原保存成功。
- 刷新与重试的原结果先固定提交受理及新旧 request ID 的关联。线程受理不代表
  缓存已发布、任务源已同步或刷新已成功；当前执行状态、日志和失败项由明确入口另查。
  复用现有 `reserve_online_refresh`、`get_online_refresh_retry` 和执行器，不新增抓取器。
- 刷新确认独立生成动作 ID，URL 仍定位原刷新；冻结当时的 `published` 或
  `not_published` 确认结论。保留现有源/缓存指纹核对和活动作业拒绝，不能把当前
  缓存的相同内容当作原刷新结果，不能用另一轮确认改写先前未知回执。
- 刷新回执恢复另用新动作 ID。`recover_online_refresh_receipt` 只修复旧刷新记录；
  本次修复完成不等于原刷新发布成功，也不能在独立原结果 GET 中调用此 helper。
- 保持原 `source_cache_transaction`、`ONLINE_REFRESH_LOCK`、刷新身份与目录门禁的
  所有权顺序，独立 GET 不进入这些 writer 路径。新旧端配对须覆盖保存后又改源、
  后续刷新/重试、历史清理及重复确认后原回执仍不变；未知操作绝不自动重 PUT/POST。

每批验证至少覆盖：

- 派发前存储缺失/满/坏/写失败、身份缺失/更换、重复 ID 均零副作用；保存中后台、
  页面替换/遮盖/销毁、manager 或 session 变化阻止迟到派发并保留原 ID。
- 正常、丢回复、效果后原结果终态写失败、缺文件、坏签名及真实旧端；APP API/
  manager/store 重建后从管理页实际点击，仅 installation + 原 ID GET。
- 原记录字节、真实命令/下载/缓存写/任务发布/调度/停止次数在原结果 GET 前后
  相同；使用临时目录、bare Git、隔离 HTTP 和可控脚本，不触碰稳定服务。
- 后续同脚本新作业、删除/改名、清理历史、修改源缓存、重复确认/归档后仍能查
  对应原动作；旧 200/401 不污染新会话，后台隐藏敏感正文，未知不自动重放。
- 浅深色、320x640/900x360、双倍文字下的原结果、当前作业入口、显式新操作确认
  和错误；实际下载并检查截图，有限审阅不替代完整 M6 或用户手动验收。

产品变更递增对应仓库版本、提交推送 develop，准确记录双方 pin、失败链、测试和
产物。既有 HTTP pin 逐域升级，不把混合历史 pin 宣称为最终全域配对。无 ADB、
不操作签名密钥、不合并 main 或发布；全量前端、覆盖升级和手测仍须继续完成。

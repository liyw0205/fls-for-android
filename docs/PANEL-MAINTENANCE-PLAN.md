# 服务端维护原生迁移规格

当前完整配对：FLS `af24e5e` / `.9`、APP `a05e38b` / `.100+114` 的 Native `46199107197` 全17 jobs/三打包、Android `46200880825` 的497项/APK均成功，源码/控制/时间真实HTTP继续回归。最新产物及失败修正见[概览规格](PANEL-DASHBOARD-PLAN.md)；M6服务端维护归入管理页及控制夹具就绪竞争修正见[工作区规格](PANEL-WORKSPACE-PLAN.md)。源码/控制/时间跨APP进程统一恢复仍需接续；下方各批为历史，当前以文首为准。

## 最新时间配对与接续工作

时间批完整配对FLS `b3bcd7f` / `20261129.6`（198）及APP `d8724de` / `0.1.93+107` 的 Android `46182884527` 通过440项/APK，Native `46181480956` 全15 jobs及三打包成功；新增虚拟时间四模式、原请求/历史和独立调度应用已验证。文首`.8`/`.95`继续通过真实HTTP时间/控制/源码/首次设置回归；首轮失败、修复及时间批产物见[时间规格](PANEL-TIME-PLAN.md)。下方`.4`/`.92`保留为控制批历史证据。

接续M5任务/合集只读原请求、稳定安装身份、全域补缺和跨APP进程恢复，再做M6全量导航/DeepSeek主题及M7固定签名/用户手动验收。两仓develop，不合并main、不正式发布，不做ADB。

## 当前控制配对：完整工作流通过

2026-11-29，FLS `04139ae4e101e4d057ac195141e4f44634e65471` / `20261129.4`（196）与 APP `2a77a4833ff47819ed5142d16cfbdb424b18b175` / `0.1.92+106` 已完成精确配对。Android [46176741656](https://github.com/liyw0205/fls-for-android/actions/runs/46176741656) 完整通过426项测试及APK；Native [46176634862](https://github.com/liyw0205/fls/actions/runs/46176634862) 全部15 jobs成功，Module `46176634902`、Desktop `46176634873`、EXE `46176634899`成功。develop构建不进入正式Release，两个main未合并。

`.4`将依赖维护回执读取和写穿透发布接到同一跨进程读写租约，保留原同步、归档及明确重试语义。Windows专项 `141076797715` 通过79项、跳过4项、138个subtests。诊断 `4869e4d` 的 Native `46175271485` 最终cancelled，Windows旧intent句柄回归稳定复现WinError5；原偶发归档用例该轮通过，不能声称两者已证明完全同因。新生产形态barrier在修改前Red、修复后Green、临时绕过guard再次Red，详细原日志保留于两仓记忆。

最新 [artifact 15276011951](https://github.com/liyw0205/fls-for-android/actions/runs/46176741656/artifacts/15276011951) 到期于2026-12-12 18:42:22 UTC；已下载核验、未安装：11,614,293字节，SHA-256 `c9d46a69a20717ae82e48355f82f2a268c9ff50dfcf5fe5c9b6b738c37d5a557`。包名 `top.fls.fls_for_android`、版本`.92`/106、min24/target35、v2签名通过；开发证书SHA-256 `b33a2dd0f99a82bed8ee940f6cefbd3739ba09ade29a8a69d052d378526a3e2e`。文件 `.ai-memory/20261129/apk-2a77a48/app-release.apk`。开发证书仍随runner变化，固定发布签名/覆盖升级及用户手动验收归M7。

接续 [四模式虚拟时间](PANEL-TIME-PLAN.md)，再推进M5全域补缺/跨APP进程恢复、M6全量导航/DeepSeek主题、M7发布验收；控制配对通过不计全量交付，不做ADB。

## 历史控制验证记录

以下保留首轮与诊断时的现场状态；最终结论以上方`.4`/`2a77a48`配对为准。

2026-11-29：FLS 产品 `540100a57bf7e9607d748b9b6792caa55a78cd99` / `20261129.3`（195）已实现原生控制；`ca098f3` 只修正 Windows 测试的持锁文件读取和短路径断言，产品版本不变。APP 产品 `67c9945` / `0.1.92+106` 已接入独立控制页、维护入口、目标确认和原 ID 查询；修正窄屏测试后的 `c69d9a9c57430a9b8cc795f4c0ab074a46bb6702` 精确固定后端 `ca098f3`，[Android `46174227014`](https://github.com/liyw0205/fls-for-android/actions/runs/46174227014) 已完整成功，426 项测试及 APK 通过。后端 Windows 依赖清理仍有失败待定位，故本批尚无双方完整通过结论；旧 `.2`/`.91` 仍是上一完整配对。

APP 首两次 `46173733565` / `46174059502` 均为 425 项通过、1 项失败：320dp/双倍文字时 ListView 尚未构建屏外能力说明。`c69d9a9` 仅修正测试，限定外层滚动容器并先滚动至目标；不放宽超时、不跳过测试、不改产品版本。最终 426 项包括新控制的 DTO/manager/Widget、后台/换面板/401 和真实 HTTP 重启/停止两流程。

后端首轮 `540100a` 的 Native `46173284801` 最终 cancelled，Windows 实例 job 两项测试失败记录保留；三打包成功。`ca098f3` 的 Native `46173826894` 最终 cancelled：13 jobs 成功、Windows 依赖清理 job `141068026288` 失败、Linux 长回归被必要诊断提交触发的 concurrency 取消。失败为 1 failed/75 passed/4 skipped/137 subtests，第二次显式清理确认后资源已清理但归档一直 finalizing；不能据本机同项通过断言 Windows 已修复。Module `46173826920`、Desktop `46173827011`、EXE `46173826973` 成功。仅测试诊断后端 `4869e4d` 新增旧 intent 文件保持打开的发布回归及失败阶段观察，Native `46175271485` 待收终态；未据推测修改生产发布 API。

本次 [artifact `15275650170`](https://github.com/liyw0205/fls-for-android/actions/runs/46174227014/artifacts/15275650170) 到期于 2026-12-12 18:17:13 UTC，已下载核验、未安装：APK 11,614,293 字节，SHA-256 `4cc8c952ea7d9cecb270cfe09efce87f9b7d08c1fd30f30163c3688bf4ce2e00`；包名 `top.fls.fls_for_android`，`0.1.92`/106，minSDK 24、targetSDK 35，apksigner v2 验证通过。开发证书 SHA-256 `8cca4914e897d6a3ac2d837db1fe2b8d4ef2b3c45a5a1ac117e498a3a795de08`，文件 `.ai-memory/20261129/apk-c69d9a9/app-release.apk`；它仍是开发签名，不证明覆盖安装兼容。

| 接口 | 约束 |
| --- | --- |
| `POST /api/about/native/control-requests` | 精确的 request_id、restart/stop、expected_instance_id、expected_boot_id、confirm=true；认证/CSRF、4 KiB、有界签名原请求；新受理202，同ID同内容200、改内容409 |
| `GET /api/about/native/control-requests/<request_id>` | 仅观察原请求及实际新启动；不写记录、不执行控制/联网/修复；不存在或断网不能推断未执行 |

独立 dispatcher 和真实持锁 owner 交接 `accepted → ready → dispatched → armed`；owner 自行退出，不向延迟数字 PID 发信号。dispatcher 确认原锁释放后仅执行 start（restart），或记录 owner_released（stop）。同 boot 的非 rejected 请求及仍活跃的旧 dispatcher 阻止重复控制。根目录 `.panel-control` 的签名记录不随 data 恢复，1000 个永久 ID、单条16 KiB，满后拒绝新 ID。

`.fls-instance.json` v2 新增持久化最近真实 boot/time，兼容读取 v1 并在下一次真实登记升级、保留安装 ID。此变更用于阻止旧 dispatcher 在替换 boot 后继续启动，不由 worker 或 GET 生成新身份。`panel_control` 只在 managed 且有普通控制脚本时开放；POST 还核对实际 systemd MainPID/Restart 策略，并以独立 transient unit 派发。实际 systemd 服务尚未手测。

APP 在 POST 前保留原 ID；失联后只 GET，最多30次只读轮询。`restart_observed` 仅表示 start 返回后观察到同安装的新真实 boot，不宣称专属因果证明；stop 只显示受理/派发/未知。后台、换 manager、401 撤销确认/能力并拒收旧回包。恢复记录限当前 APP 进程，跨进程持久恢复仍归 M5。

本机控制/身份/信息/源码共61项及53子用例通过，1项 hardlink 因 Termux 无 os.link 跳过。新的精确后端 HTTP fixture 已真实验证两种动作：原 owner 退出0、单次控制POST，restart无害start脚本仅1次且观察新boot，stop启动0次且仍为dispatched；进程已回收。扩大检查中的4项备份失败在未修改7d9a2dd worktree全部复现，未改测试或冒充扩大检查通过。首次Windows控制job为29pass/2fail/1skip/16subtests，失败来自测试读取字节锁及路径别名比较，已单独修正并等待新run；原证据保留。

本批完整配对 CI/APK 通过后继续四种虚拟时间模式及独立调度器恢复，再接 M5-M7。两仓保持 develop，不合并、不正式发布、不做ADB。

## 范围与当前交付

M4 接续首次设置，覆盖服务端信息、源码更新与日志、面板控制及虚拟时间维护。与 APP APK 更新、本机容器镜像和最近 10 个 FLS Release 管理分别处理。本机与远程面板共用原生页面，请求始终发送到当前连接的 FLS。

读取侧首次实现为 FLS `995e44ee98c2032cc4f3f012c9ea0621958ea56d` / `20261128.33`（188），Native `46148207100` 全部 15 jobs 及三个打包工作流成功。APP `843a31b636c7e16671fd1682b3a8ae54b9b325f8` / `0.1.88+102` 收紧长提交说明的列表布局并保留展开全文和完整哈希；Android `46152069927` 已完整成功，397 项测试、arm64 APK 和 artifact 上传通过。

上一完整配对后端为 `54f355602fd63410e4cfbd884301a44048f7462c` / `20261128.35`（190），在 `.34` 共用安全源码维护上修正跨 worker 清理请求认领竞争。APP `2d9d964c9ca74024b69074c647c0499645be242e`（仍 `.88+102`，仅更新测试固定提交）将首次设置、维护信息和五组备份 HTTP 回归统一固定此 SHA。Android `46154540774` 已完整成功，397 项测试/APK；[Native `46154346098`](https://github.com/liyw0205/fls/actions/runs/46154346098) 全部 15 jobs 成功。Module `46154346088`、EXE `46154346086`、Desktop `46154346129` 已成功，正式 Release 跳过。新候选见下节，用户手动验收和 M4-M7 剩余工作继续推进。

## 原生源码作业开发候选

FLS `9386183fc18b920da9e5c78ea64bbfc650fdcfa0` / `20261128.36`（191）实现持久源码作业及四个 JSON 路由；`7a668868f289bc0ea7c2668f341fc5f41dc19551` / `.37`（192）补任务身份无法打开时的保守占用处理、Windows 换行兼容和清理故障诊断。APP `41e9302` / `0.1.89+103` 接入维护写入、历史和原请求恢复，`5e13af6` / `0.1.90+104` 修正后台/换面板撤销确认框。修正测试后的 `fe83db36f96c63a7954a4c60f3bbdfda9102d002` 已与 `.37` 完整配对通过，Android `46163900008` 为 409 项测试、arm64 APK 及 artifact 成功；后端 Native `46161726027` 全部 15 jobs 和三个打包成功。

最新完整配对为 FLS `c1addc9876322320f37f13a656e2bed235300ae3` / `20261129.1`（193）与 APP `09e2ed3adabf568017207360d1acbe40ac654acf`（仍 `0.1.90+104`，仅调整测试固定 SHA）。Android `46165164175` 完整通过 409 项测试、分析、格式、arm64 APK 及 artifact；Native `46165038154` 全部 15 jobs 成功，Linux 长回归 1221 项/1188 子用例、1 跳过、2 警告。Module `46165038161`、EXE `46165038121`、Desktop `46165038115` 成功。新后端修正原生恢复提交前的短暂读取竞争，见下节；当前接续启动身份候选见后文，不能套用旧配对成功。

`.1` 配对的 [artifact `15271895931`](https://github.com/liyw0205/fls-for-android/actions/runs/46165164175/artifacts/15271895931) 到期 2026-12-12 16:32:44 UTC，已下载核验、未安装：APK 11,600,949 字节，SHA-256 `8ab68506bb681f1925db7089e7138abff53617d004b5c513898ab808ef6f841c`；包名 `top.fls.fls_for_android`，`0.1.90`/104，minSDK 24、targetSDK 35。apksigner 成功，开发证书 SHA-256 `51a86d37b21c423278a7554548cd471cd8f00832828a4f1ebf47feaf8f3279c0`。文件 `.ai-memory/20261129/apk-09e2ed3/app-release.apk`。开发构建证书随 runner 变化，本记录不能证明不同 artifact 可以覆盖安装。

后端请求固定完整预期 HEAD/目标，先保存 HMAC 签名记录，再把受理时取得的同一个 SourceOperation 和 owner 租约交给 worker。相同 ID/相同内容只返回原记录，变更内容 409；最多 1000 条，满后拒绝新 ID，不删除旧 ID。记录最多 16 KiB/32 个阶段事件，位于实例根目录 `.source-jobs`，不随 data 恢复回滚。阶段保存失败不执行下一阶段，启动授权使用 handshake，实际启动后抛错也不能获得执行授权。成功回执无法确认时显示 unknown，不凭 HEAD 相同推断成功。

所有作业 GET 只观察，不创建目录/密钥/索引、不执行 Git、不退休 gate 或补跑。短共享读事务与独占写事务协调 Windows 写穿透发布。每记录绑定自己的 gate，不能借用下一作业的全局占用；owner 消失但独立监管仍活跃时返回 unknown 和 resources_active。日志只含固定阶段/时间/错误码及可展示信息，不回传仓库、命令、路径或原始 Git 输出。

APP 提供明确联网刷新、最近 10 条本地提交中的完整目标确认、作业分页/阶段日志和原 ID 查询。请求在 POST 前保留在按面板隔离的会话恢复对象中；丢响应只 GET 查询，拒绝第二次 submit。只读轮询最多 30 次，后台/过期/换面板停止显示旧内容和派发，确认框一并撤销。源码切换成功仍提示重启后生效。跨 APP 进程持久恢复继续归 M5，本批不计完成。

本机新增源作业与共用服务/信息 37 项、40 个子用例通过；扩大首次设置、存储 busy、依赖清理与命令监管共 70 项/122 子用例通过。后续身份探测/任务恢复/依赖维护/源作业 42 项/48 子用例通过。真实 HTTP 临时面板探针验证一次 checkout、历史和日志，服务进程正常退出；Flutter 格式及全量静态分析通过，测试和 APK 以各自 CI 为准。

失败保留：APP `46160578071` 为 404 项通过、4 项失败，历史异步读取未完成时操作禁用控件；`46161157117` 同为 404/4，进一步暴露多滚动容器 Finder、滚动后懒加载标题、后台确认路由及替换面板读取等待。`46161668185` 为静态检查缺大括号，`bd3d8f6` 修正后 `46161728114` 为 405/3：默认滚动定位仍匹配多个 Scrollable，paused 停帧时错误断言新 Widget 树。`166bd5c` 限定外层列表并核对路由失活和恢复首帧；`46162983633` 为 407/2，剩余非法 paused→resumed 测试转换及备份 HTTP 返回 failed。`fe83db3` 恢复 hidden/inactive/resumed 顺序并为备份失败补 phase/error 诊断，`46163900008` 完整通过。备份失败原日志未带具体原因，不能用后续确定性读取竞争复现冒充该次失败根因。

后端 `.36` 三打包 `46160430898`/`46160430825`/`46160430770` 成功。Native `46160430788` 最终 cancelled：12 jobs 成功、2 个 Windows jobs 失败，Linux 长回归因必要后续推送被 concurrency 取消。Windows busy 有 2 项失败：跨进程换行断言及任务身份探测 PermissionError；Windows 清理专项为 1 失败/74 通过/3 跳过/138 子用例，最后 state=cleanup_failed，原资源保留。`.37` 修复前两项并为清理增加阶段诊断；最终 Native `46161726027` 全部 15 jobs 成功，Linux 长回归 1218 项/1188 子用例、1 跳过、2 警告。Module `46161726019`、EXE `46161725965`、Desktop `46161725968` 成功。该轮 Windows 清理通过不等于已证明旧间歇故障根因；不根据推测修改 Windows 发布 API、不放宽超时。

`.37` 配对的 [artifact `15271116969`](https://github.com/liyw0205/fls-for-android/actions/runs/46163900008/artifacts/15271116969) 已下载核验，2026-12-12 16:20:53 UTC 到期，未安装：APK 11,600,949 字节，SHA-256 `6555d0c90f320bb51cde9baf2a3297457eb0b181880adf27adf7dd7068719de8`；包名 `top.fls.fls_for_android`，`0.1.90`/104，minSDK 24、targetSDK 35。apksigner 验证成功，开发证书 SHA-256 `14979d228311baf12267c5d3e80e070f8a2acde1bfe1170709a1db7315e8bedf`。本地文件 `.ai-memory/20261129/apk-fe83db3/app-release.apk`；它不作为新 `.1` 配对的产物。

此前 `.34` 的 Native `46151994591` 最终为 14 jobs 成功、Windows 依赖清理专项失败，2 项失败/73 项通过/136 子用例，3 项跳过；不是完整 CI 成功。其三打包与 APP `843a31b` 的 397 项/APK 已成功。`.35` 的确定性复现、修正与验证见下节，不删除旧失败记录。

原生入口为管理页中的“服务端维护”（M6之前在面板选项），包含启动时版本、服务进程启动时间、Python、当前源码提交及最近 10 条本地更新记录。列表提交说明最多两行，展开可读全文和完整哈希；刷新只重新读取本地信息，不暗中联网检查。未提供版本元数据、缺 Git、非源码部署、读取失败及旧版接口均有明确状态。页面跟随当前会话，后台清空显示，回到前台重读；旧请求不能覆盖新面板或过期当前会话。

## 已实现契约

`GET /api/about/native/info` 沿用正常原生 session 认证，无新增认证或 CSRF 豁免，响应 `Cache-Control: no-store`。只返回下表白名单，不返回服务器目录、远程仓库地址、命令或原始异常。

| 字段 | 含义与边界 |
| --- | --- |
| `ok` / `api_version` | 当前版本 `true` / `1`；客户端拒绝未知协议 |
| `runtime.worker_id` | 创建当前 Flask worker 时生成的随机 32 位 ID；不是面板实例或重启成功证据 |
| `runtime.started_at` | 当前 worker 创建时间，带时区 |
| `runtime.startup_version` / `startup_version_code` | 启动时读取 `version.json` 的快照，缺失或无效为 `""` / `0`；不能代表后续 checkout 的代码已运行 |
| `runtime.python_version` | 当前 Python 版本 |
| `source.status` / `message` | `ready`、`git_missing`、`not_repository`、`unavailable` 或 `changed`；错误使用固定可展示文本 |
| `source.current` | 当前 HEAD 的 `sha`、`date`、`subject`；不可用时为 `null` |
| `source.commits` / `history_limit` | 已有本地 refs 的最近最多 10 条记录，限制固定为 `10`；不是联网后的最新发布列表 |
| `capabilities` | `.36` 起 source 能力开放；`.3` 的 `panel_control` 需 managed 和普通控制脚本，实际部署在 POST 再核对；`virtual_time` 仍 false |

Git 使用固定只读参数，不执行 fetch、checkout、reset、clean、外部分页器、签名验证、notes 或 fsmonitor。命令沿用独立进程监管和恢复租约；总读取预算 8 秒，停止监管另有既有清理上限；单输出 64 KiB、提交说明最多 256 字符。读取前移除 Git 仓库环境覆盖，确认根仓库，结束前再次核对 HEAD；版本变化返回 `changed`，不返回混合快照。命令输出/临时文件留在私有临时目录，结束后清理。

启动元数据只读普通文件并限制 16 KiB。记录移除控制字符并沿用敏感文本脱敏；接口不主动探测网络、生成维护作业、写业务数据或重载调度器。独立监管所需租约不表示存在更新作业。

## 验证与边界

新增后端测试先证明路由缺失为 404，再实现接口。最终本机五文件 45 项、34 个子用例通过，包括真实临时 Git 仓库、10 条限制、认证、用户改动/index/config/根目录回执保留、启动元数据与后续文件变化、Git 环境覆盖、HEAD 变化、缺 Git、父仓库拒读、输出/超时和监管清理。Python 编译与差异检查通过。

APP DTO/manager、Widget 与共享菜单测试覆盖方法/地址前缀/session、严格字段与容量、404、401、失效响应、后台隐藏、展开完整哈希及 320 宽度/双倍文字。真实 HTTP 测试启动精确固定后端和临时仓库，核对原生登录、两次 GET、10 条更新记录、启动版本快照及源码/index 不变，命令仅 `log` / `rev-parse`。本机 HTTP 探针已通过并正常退出；Flutter 测试/APK 以当前工作流终态为准，不做 ADB。

APP 首轮 `46148540951` 为 394 项通过、3 项测试失败：误将共用 GET 客户端的重定向默认值视为 false、懒加载控件尚未构建时使用 first Finder、401 页面退出动画完成前断言标题消失。第二轮 `46149359808` 为 395 项通过、2 项失败：负例嵌套 Map 拒绝 null，解析器尚未执行；窄屏仍提前取 first。改为 JSON 可空 fixture、稳定条目 key 及后代 Finder 后，`46150680010` 为 396 项通过、1 项失败，长说明使箭头位于屏外。`.88` 因实际布局修正递增版本，列表两行/展开全文，测试明确检查箭头 hitTestable、320 宽度/双倍文字、全文及完整哈希。`8eed494` 的 `46151625884` 与 `.34` 配对 `843a31b` 的 `46152069927` 均完整成功，397 项测试及 APK；当前 `.35` 配对仍以自身工作流为准。

已下载核验 `843a31b` 的 artifact `15265783500`，未安装：APK 11,581,377 字节，SHA-256 `3eaa0764adea2b0c867dd5ef559420426d21a1ca60057c7e8ef7bdec613e43fe`；包名 `top.fls.fls_for_android`，`0.1.88`/102，minSDK 24、targetSDK 35。apksigner 验证成功，开发证书 SHA-256 `c48b68c615cd30c67c9e74d29e01ecc65fec4922da71f5883e713f364a040b6b`。本地文件 `.ai-memory/20261128/apk-843a31b/app-release.apk`；它固定 `.34`，不当作 `.35` 新配对产物。

最新 `2d9d964` 的 [artifact `15267456648`](https://github.com/liyw0205/fls-for-android/actions/runs/46154540774/artifacts/15267456648) 已下载核验，2026-12-12 14:32:39 UTC 到期，未安装：APK 11,581,377 字节，SHA-256 `8d1d1faaeccf958a349e2aa525c1363bebdd8683e3008bbf2d4e524327669d3e`；包名/版本/SDK 同上，apksigner 验证成功，本次开发证书 SHA-256 `9db2472d0aa3110ac5f163f7de6ef6a01aebd108c23a927ede332d37d06a6e1b`。本地文件 `.ai-memory/20261128/apk-2d9d964/app-release.apk`；构建证据绑定此代码 SHA，不绑定后续文档提交。

## 跨 worker 清理请求认领竞争修正

从 `.34` Windows 两项清理等待超时回溯，原测试在本机单独执行均通过。新用例用真实维护事务锁与活跃 watcher 稳定复现：发布方已经持久保存请求但仍持有事务锁，watcher 提前记住 attempt ID；认领和失败回执都因 busy 未完成，记录保留 `requested`，同一 watcher 随后却一直跳过它。修正前及临时撤回修正后均重现 15 秒超时，最后状态为 `requested`、owner 活跃且不允许新确认。

`.35` 让同一运行中 watcher 重新读取尚未认领的原请求，观察间隔仍为 0.1 秒；只有 `requested` 能继续认领。已持久 `attempted`/`failed` 不自动重复执行，worker 重启仍拒绝旧请求。相反边界回归让资源清理失败且失败回执事务 busy，验证 watcher 多次观察 `attempted` 后仍只清理一次。原始坏回执保留、资源与安装结论分开、GET 仅观察、工作区身份与双 ID 校验均保留。

本机七文件 81 项/140 子用例通过，2 项 Windows 专用跳过；编译和差异检查通过。完整 Native 15 jobs 成功：Windows 清理专项 75 项/138 子用例、3 项跳过；Linux 长回归 1217 项/1188 子用例、1 项跳过，另有 2 条警告；Linux/Windows busy 专项各 248 项/381 子用例。Windows 长回归的在线安装 181 项/134 子用例、5 项 sh 跳过，任务源刷新 204 项/152 子用例，其余步骤成功。既有平台跳过和警告不扩大为已验证边界；不凭推测修改 Windows 发布 API，不放宽写穿透保证或测试期限。

## 共用源码维护服务已接入 Web

FLS `.34` 的 `source_update.py` 已用于旧 Web 的刷新与更新 worker；移除了原先 `reset --hard`、`clean -fd` 和无监管 Git 写入函数。`.36` 接入原生持久请求/历史/日志，验证进展见开发候选节；Web 改造本身不作为原生覆盖证据。

每次维护持有恢复共享租约、全局源码占用及独立操作 gate；受理事务核对并退休上一操作身份，再允许新的操作。独立 `DirectoryProcess` 子监管持有全局和逐操作租约，直到整棵命令进程树与日志句柄清理后才释放。面板进程退出不会提前放行新更新，旧延迟启动不能借用新操作的授权。

更新先核对预期完整 HEAD、跟踪/暂存/冲突状态和 assume-unchanged/skip-worktree 标记，刷新后再次核对。目标仅接受十六进制提交并解析为完整哈希；使用非强制 detached checkout 和 `--no-overwrite-ignore`，保留未跟踪、忽略文件、配置及根目录恢复记录。Git 环境覆盖被移除，禁用 hooks/fsmonitor/自动维护/子模块递归，输出合计最多 1 MiB；普通读取 15 秒，fetch/checkout 各 120 秒，不自动重试，不回传原始错误。

切换后不能再次从新源码启动核对监管，因为目标旧版可能删除该模块。checkout 和最终 HEAD 核对因此在切换前已加载的同一监管内完成；成功只证明源码选择，运行版本仍需显式重启。旧 Web 作业仍只保存在 RAM，不具备原生持久恢复语义。

本机定向回归 44 项、21 个子用例成功，另新增真实 owner OS 退出测试 1 项成功；包含临时真实 Git 仓库/本地 remote、脏文件与隐藏索引标记、未跟踪/忽略冲突、hooks、环境覆盖、fetch 期间变化、容量/超时、旧启动与独立监管、删除监管源码的旧目标及 Web 兼容。扩展旧备份测试出现的 4 项失败未计通过：临时精确 `.33` 基线复现其中 3 项，另一项在旧/新版本单独执行均通过；当前变更相关定向集合通过。`.34` Native 失败已保留，最终 `.35` 完整 Linux/Windows 结果见上文。未对当前工作仓库、远程面板或稳定服务执行更新。

## 后续开发顺序

1. 源码作业已有 `.1` 完整配对证据；实际启动身份 `.2`/`.91` 的后端15 jobs/三打包及APP411项/APK也已完整成功；已实现接口不重做，不把尚未通过的工作流记为成功。
2. 继续复用共用安全源码服务与独立监管，不引入强制重置和目录清理。真实源码操作只在临时 Git 仓库验证，不执行当前工作仓库或稳定实例更新。
3. 明确面板重启/停止的持久受理/派发回执和确认。服务断连只表示结果未知；重启须由后续真实实例身份核对，worker ID 变化不足以证明重启；停止不能凭无法连接宣称成功。测试使用无害替代命令。
4. 虚拟时间校准按配置版本写入，保存与调度器应用分开记录，提供显式恢复。网络取时仅显式动作，错误不覆盖已保存结论，不修改操作系统时钟。
5. 接续 M5 全域补缺与跨 APP 进程恢复、M6 完整导航/DeepSeek 主题及 M7 固定发布签名、最终前后端配对与用户手动验收。当前维护交付不代表 M4 或全量目标完成，两仓 main 与正式发布保持最终验收门槛。

## 恢复提交前的短暂读取竞争

单独受控探针在原生恢复受理后让另一进程持有真实共享数据租约；`.37` worker 在提交前申请独占权限时立即记录 failed/PanelStorageBusy，数据未更改。会话认证和数据读取使用同一共享租约，因此短暂读取可阻止已经受理的恢复。此为独立确定性复现，不把它当作缺少错误详情的旧 APP HTTP 失败的已证明根因。

FLS `c1addc9` / `20261129.1` 只在异步原生恢复取得模型、存储和会话锁之前，最多等待一秒申请独占数据权限；普通接口仍立即返回 busy。超过期限原目录不变并明确失败，提交函数本身不在重试范围内；提交开始后异常仍为 unknown，同 ID 查询不能再提交。三个新增回归验证短读取释放后只提交一次、等待时不持有数据锁、持续占用失败/数据不变及提交内部 busy 不重试。

目标用例修复前失败，修复后通过，临时撤回 helper 使用后再次失败；最终三个回归通过。四文件数据访问/原生备份/目录提交/持久性回归为 63 项、127 子用例通过，2 项 Windows 专用跳过；线程异常视为失败。新完整工作流及精确 APP 配对以本节当前候选的实际终态为准。

## 持久源码作业的实现约束

以下契约已在 develop 实现，并有 `.1` 完整配对证据；最新身份候选的验证边界另见后文。源码阶段按真实 `source_update.py` 的 `checking/fetching/refreshed/switching/verified` 保存有限事件，不将 Git 无可靠总量的阶段虚构成下载百分比。APP 已有本机镜像/安装进度保持独立。

| 接口方向 | 请求或输出 |
| --- | --- |
| `POST /api/about/native/source-jobs` | 新 `request_id`，`action=refresh/update`，完整 `expected_head`；update 另需完整 `target` 和 `confirm=true`。同 ID/同意图只返回原记录，变更意图 409，绝不重派发 |
| `GET /api/about/native/source-jobs` | 有界分页历史，只观察现有记录；损坏、容量或不完整读取明确报错，不静默丢记录 |
| `GET /api/about/native/source-jobs/<request_id>` | 原请求、完整前后提交、已持久阶段、结果/错误码、资源仍活跃和 `runtime_applied=false`；无证据的中断显示 unknown |
| `GET /api/about/native/source-jobs/<request_id>/log` | 白名单阶段事件和有限时间/字节，不返回 Git 原始输出、仓库地址、命令、服务端路径或凭据 |

受理与派发必须使用同一个 `SourceOperation` 身份：HTTP 线程在受理事务中获得恢复租约/源码占用/逐操作 gate，先持久保存签名原请求，再把这组已取得的占用交给 worker，不能保存 accepted 后另开新 operation。旧同 ID 先查原请求；新请求在真实活跃 owner 或独立监管退出前不能受理。启动失败、写入失败和 HTTP 响应丢失均保留原 ID；不启动任何隐式补跑线程。

记录与签名密钥置于实例根目录的专用私有存储，不能随 `data` 恢复回滚；独立密钥只由显式受理创建，GET 不创建密钥、目录、索引或修复记录。实现前须以现有 `receipt_io`/`backup_lease` 和根目录维护记录模式核对 Windows 发布、打开读者及写穿透；不能直接复制会写退休标记的 `DirectoryJobLock.probe`。签名及完整字段/大小限制在读写两端校验，容量满拒绝新 ID，不能通过删旧 ID 允许重放。

每个作业记录固定 gate 身份；GET 仅用 `create=False` 的租约观察，不写 gate 标记、不退休/删除它。全局占用属于别的作业时不能把旧作业误判为仍运行。owner 已退出但命令监管尚活跃时显示未知结果及活跃资源，不显示可重试或已完成。源码 checkout 前先保存 switching 阶段；持久失败则不启动该阶段。切换成功后在同一已加载监管内核对完整目标，最后成功回执无法确认时仍为 unknown，不把 HEAD 恰好相同推断成原操作成功。

APP 复用维护页和 manager，提供明确联网刷新、源码目标确认、作业/有限日志与原请求查询。切后台/切面板/401 后停止显示旧内容与派发；已发送请求只查原 ID，丢响应不重试 POST。当前会话先保存请求 ID，跨 APP 进程持久恢复统一归 M5；本批不能宣称该项已完成。新 UI 与 DTO/HTTP 测试覆盖 320dp/双倍文字、真实临时 Git 面板、旧版 capability、完整哈希绑定、忙碌/失败/未知及不自动重复动作。

实现验证先后为：真实临时 Git + 本地 remote 的受理/签名/容量/失败回归，worker/独立监管退出和延迟启动，HTTP 认证/CSRF及 GET 零写入，然后 APP DTO/manager/Widget 和精确 SHA HTTP 配对。回归继续包含本批两种清理认领边界。通过双方 CI/APK 后再接面板控制、虚拟时间，不对当前工作仓库或稳定服务执行源码更新。

## 下一批面板控制：代码核对与实施边界

下方为控制实现前的历史边界；当前 `.3` 实现及验证状态以上方“当前控制批次”为准。已核对 FLS `routes/about/panel_control.py`、`helpers.py`、`daemon_log.py`、`instance_lock.py`、`fls-manager.py`，APP 复用维护页及按面板隔离的 manager。

1. 现有 Web 重启/停止以线程延迟后调用 `build_fls_control_command` 和 `launch_logged_command`，没有持久请求回执。保留 Windows `.bat/.ps1`、Linux/Termux 和 systemd 的实际部署分支；将确认、受理和派发接到共用服务，不能只把现有 Web HTML 路由当 JSON 调用。GET 不调用控制命令，也不运行 `systemctl show` 或启动日志收集进程。
2. `worker_id` 在每次 `create_app` 时生成，不能单独证明真实重启。`.2` 已给持锁的实际启动流程增加不随 data 恢复的实例及启动身份，读取时核对锁的真实持有者和当前进程归属。外部 WSGI 或缺控制脚本的部署须明确报告能力受限，不能把随机 worker 变化当重启成功；后续控制契约须绑定该真实身份。
3. 原生 POST 明确确认 `restart/stop`、原 request ID 和预期启动身份，签名原意图持久保存后才允许派发。相同 ID 只查询原记录，修改动作或预期身份拒绝；记录满拒绝新 ID，启动或发布失败保留原 ID。只保存固定阶段、时间和白名单错误，不向 APP 回传脚本路径、原始命令或日志中的凭据。
4. 控制会结束当前面板，不能让受控制进程退出顺带取消已获授权的唯一派发者。沿已有独立日志/进程边界设计一次性授权交接；派发前保存意图，派发或最终确认丢失均视为未知，启动时和 GET 均不补跑。旧延迟启动、owner 退出及独立子进程仍存活时，不能放行第二个同目标操作。
5. 重启必须用原启动身份结束及后续真实实例身份核对；掉线、重新登录成功或 worker 改变都不足以证明。停止只能显示已受理/已派发/未知，不能凭网络不可达显示已停止。APP 在 POST 前保留原 ID，失联和重新连接后只 GET，明确显示当前面板及影响，后台/换面板/401 撤确认并隔离旧回包；跨 APP 进程持久恢复仍归 M5。
6. 测试先用无害替代命令和临时实例完成一条真实 HTTP 纵切，再覆盖双 worker、同 ID、受理/派发发布故障、启动先成功后抛错、owner 退出、旧实例/替换实例、后台/换面板及断网。真实停止或重启仅在隔离测试实例验收；不调用工作面板或稳定服务的控制脚本，不做 ADB。通过后再接虚拟时间，最后继续 M5-M7。

## 实际启动身份开发候选

产品实现 FLS `21fb92e99d4bdcbbd70b4e861a73c24f4903b7a5` / `20261129.2`（194）及 APP `d3bcb6dede21042e8fa80f68a851f2711fb26b01` / `0.1.91+105` 已推 develop。APP Android `46167232695` 已完整通过 411 项测试、分析、格式、arm64 APK 和 artifact。后端三打包 `46167135030`/`46167135033`/`46167134979` 成功；Native `46167134983` 最终 cancelled，12 jobs 成功、Linux 日志 1 失败、两个长回归因必要修正推送取消，不能写成全部成功。

失败位于测试辅助 `process_exited`：真实 owner 强制退出后，读取 `/proc/2260/stat` 时进程恰好消失，抛 `ProcessLookupError`/ESRCH；辅助只捕获 `FileNotFoundError`，生产 `process_tree` 已处理两者。日志 job `141047063562` 为 43 项成功、1 失败、28 子用例。确定性新回归先只在 ESRCH 分支失败，修正后日志/依赖进程六文件 50 项、33 子用例通过；权限异常仍不能当作退出，活进程仍返回 false，不放宽超时、不改生产监管。

最新精确候选为测试修正 FLS `7d9a2ddb75e146cc6e1dd85b9ee23fd8d9842775`（仍 `.2`/194）及 APP `79279900ec13126017bda8cce06d323c473e3add`（仍 `.91+105`，只统一四处固定 SHA）。Android [46168172325](https://github.com/liyw0205/fls-for-android/actions/runs/46168172325) 已完整成功，411 项测试、155 文件格式检查、静态分析、arm64 APK 和 artifact 上传通过。Native [46168117697](https://github.com/liyw0205/fls/actions/runs/46168117697) 已完整成功，全部15 jobs通过；Linux 长回归实测 1222 项/1193 子用例通过、1 跳过、2 警告。Module `46168117656`、EXE `46168117729`、Desktop `46168117606` 已核对完整 SHA 并成功。产品版本未因仅测试/固定 SHA 变化再次递增；后续文档提交不改变此 APK 的代码 SHA。本次仅证明该开发配对通过，不代表 M4-M7 或用户手动验收完成。

本次 [artifact `15273100765`](https://github.com/liyw0205/fls-for-android/actions/runs/46168172325/artifacts/15273100765) 到期于 2026-12-12 17:07:01 UTC，已下载核验、未安装：APK 11,599,917 字节，SHA-256 `a106ec3766e1f30e597d7dd219c6b75d07e83347d5b5081acc2754b1de2de9cd`；包名 `top.fls.fls_for_android`，`0.1.91`/105，minSDK 24、targetSDK 35，apksigner v2 验证通过。开发证书 SHA-256 为 `e96c89604b6e72e24a46e03d4b010ab173b558101e6f1c0f33ee53c41deb28a1`，文件 `.ai-memory/20261129/apk-7927990/app-release.apk`。

发布前另须固定 APK 签名并验证覆盖升级：`android/app/build.gradle.kts` 的 release 仍使用 debug signing，当前工作流没有稳定 release keystore 配置。本次与 `.1` 配对产物的实际开发证书不同，不能假定不同 develop APK 可以覆盖安装。此项归 M7，尚未配置密钥或执行安装，不影响继续开发 M4-M6，也不能在正式发布时遗漏。

`instance_identity.py` 只由实际 `fls-manager.py` 启动入口在取得实例锁后登记身份。安装 ID 位于根目录 `.fls-instance.json`，普通文件、4 KiB 上限、拒绝重复字段/链接，绑定根目录和实例锁对象；同一真实实例重启保留安装 ID，每次登记产生新的本次启动 ID。该启动 ID 不由 `create_app` 或 GET 生成。锁注册表核对当前 PID/实际描述符，再核对锁仍被占用、路径仍是原对象及记录未变化；fork 子进程不能继承启动声明。

维护 GET 新增 `instance.status/instance_id/boot_id/started_at`：`managed` 才提供身份，外部 WSGI 为 `unmanaged`，损坏或失配为 `unavailable`。GET 不创建/修复记录、不运行 systemd 或控制脚本。data 真实提交及回滚保持安装和启动 ID，复制根目录/替换实例锁重新区分安装；注册失败不阻断旧 Web 启动，但控制不可用。APP 在现有维护页展示面板实例、本次启动和面板启动时间，将原 worker 时间改为“服务进程创建时间”；旧后端缺此字段时只降级该信息。

新增测试先因模块缺失失败，再验证真实独立启动、重建 worker、实际入口退出清理、fork、假描述符、未持锁、链接/重复字段/超限、data 提交/回滚和零写回 GET。身份/源码/信息/发布说明最终本机 36 项、35 子用例通过，1 项 hardlink 因 Termux 无 `os.link` 跳过；首次设置/busy/共用源码/数据访问另 50 项、96 子用例通过；实例锁入口 3 项通过。APP 全量分析与 155 文件格式检查通过；精确后端 HTTP 临时 fixture 已核对登录、稳定启动身份和 marker/source/index 不变，正常退出。双平台 CI 加入实际身份回归；真实 Flutter manager/HTTP、Widget 及 APK 以工作流终态为准。

扩大本机 `test_fls_startup.py` 时，既有 shell“丢失/陈旧 PID 文件后复用运行实例”3 个子用例失败。独立未修改 `c1addc9` worktree 运行同项仍 3 失败，确认与本批改动无关；未跳过或修改该测试/脚本。临时 worktree 已移除。本批不能宣称全部 shell 启动路径在 Termux 通过。身份前提不是一次性控制授权，重启/停止、虚拟时间、M5-M7 及用户手动验收仍未完成。

## 手动验收

1. 用 develop APK 连接隔离开发面板，从选项打开“服务端维护”；核对启动版本、Python、当前源码和最多 10 条本地记录，展开检查全文与完整哈希。
2. 使用窄屏、大字号和横屏检查长说明、展开/收起、滚动及刷新；切后台后内容清空，返回后重新读取。切换面板、过期会话及旧版缺接口时不显示旧成功内容。
3. 新候选通过 CI/APK 后，在独立 Git 测试面板通过 APP 明确刷新、选择完整提交并确认，检查原作业/历史/日志、忙碌/未知/拒绝与丢响应只查询。确认本地修改被拒绝且原文件/回执保留，切换完成仍提示重启生效。用户反馈前不合并 main、不正式发布，不做 ADB。

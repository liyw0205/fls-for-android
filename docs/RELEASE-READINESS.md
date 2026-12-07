# 合并发布状态

## 2026-12-08 最新状态

APP `3597815` / `.186+200` 的
[Android47905288918](https://github.com/liyw0205/fls-for-android/actions/runs/47905288918)
已通过任务与脚本布局专项，整套统一候选HTTP仍在运行，尚无完整Green或新APK结论。
在线脚本224帧/56张联系图已有限实际审阅，发现窄屏目录搜索被工具按钮挤压；
增强八项文字可见性/搜索/返回回归并提前接入CI，先取得有效Red，产品暂不改。
准确范围见[在线页面规格](PANEL-ONLINE-SCRIPT-LAYOUT-PLAN.md)。

搜索专项 `ad851b8` / `47909255880` 已终态60通过/4失败，确认320/360浅深色
提示宽度不足。`.187+201`候选让窄屏搜索独占一行、工具按钮换行，宽屏保持同行；
完整文字、键盘工具命中、查询保留/清除和全GET断言均保留，等待新完整工作流。

APP `2be8678` / `0.1.184+198` 的
[Android工作流47523560836](https://github.com/liyw0205/fls-for-android/actions/runs/47523560836)
已终态success：4634项完整测试、统一候选HTTP、arm64 APK、UI和版本日志上传成功，正式Release跳过。
FLS `develop` 仍为 `39dbe4b`，Native及三打包工作流成功；本批没有后端改动。

本候选UI `15934713569`、APK `15935312068`、版本日志 `15935646184` 均已完整下载并核对GitHub digest与ZIP CRC。
实际APK包名/版本和v2签名有效，但公开证书仍是Android Debug，不兼容旧正式版。
实际审阅任务页160帧中的46帧：四尺寸浅深色列表8帧、320浅深色其余状态38帧。
新建入口移到AppBar后不再遮挡卡片；发现320双倍字级“随机延迟”的“自定义”标签折行，尚须修复及回归。
未将生成的联系图或基础检查计作全量视觉验收，准确范围见[任务页面记录](PANEL-TASK-PAGES-PLAN.md)。

当前补充专项验证：新建任务取消/重开丢弃草稿且保留列表查询；随机延迟三模式完整标签、真实点击、
唯一保存请求及`none/default`零秒、`custom`上限参数，包含0/121校验不得写入。
目标测试格式、`flutter analyze`与diff检查通过。首轮 `47892601433` 为33通过/16等待失败，未执行布局断言；
跟进改为等待实际表单而非fixture计数，全部断言保留，产品暂不改动，继续验证窄屏标签Red。
跟进 `ffbea9d` / `47895986105` 为41通过/8失败：八新建返回场景通过，320浅深色标签确为两行；
其余六项是在返回上方控件时手势方向错误。`.185+199`候选收紧随机延迟控件左右留白，保留完整文案，
测试修正返回方向并保留全部几何/点击/保存断言，等待CI。`.184`任务40张联系图/160帧已全部有限实际查看，
未见已知延迟折行之外的新重叠；宽屏联系图经过缩放。
Termux不运行Flutter widget tester；不以静态分析替代Actions实际测试。

`.185` / `86ed61b` 的[Android47900251983](https://github.com/liyw0205/fls-for-android/actions/runs/47900251983)
首次startup_failure，没有jobs或测试输出；同run重跑后仍queued且无check runs，原因尚未确定。
最新完整Green仍是`.184`。脚本页136帧/40张联系图已有限实际查看，确认改名引用弹窗中配置路径
浮动标签压到命令框底边；新几何/聚焦/草稿回归接工作流前段。
准确范围见[脚本页面记录](PANEL-SCRIPT-PAGES-PLAN.md)。

`bd82673` / [Android47902317490](https://github.com/liyw0205/fls-for-android/actions/runs/47902317490)
已实际运行并终态failure：前置布局81通过/16失败。八项脚本标签几何Red确认11.25px重叠；
八项任务标签均已单行，失败来自延迟测试用了旧协议却要求新版request_id。候选`.186+200`
补16px字段间距，并对齐延迟fixture的能力/安装身份/回执协议，原断言保留；尚待完整CI。
记录页104帧/32张联系图全部有限实际审阅，另看三张原图，未见新明显重叠，见[记录页](PANEL-RECORDS-PAGES-PLAN.md)。

全量APP页面/主题/业务矩阵、兼容正式签名、最终配对/回退、覆盖升级及用户手测仍未关闭。
只推进两个 `develop`，不合并 `main`、不打正式tag或发布。以下保留历史批次当时状态，以文首为准。

2026-12-04接续：APP `2933f3a` / `.181+195` 的
[Android工作流47258296364](https://github.com/liyw0205/fls-for-android/actions/runs/47258296364)
现已终态success；`native-workspace` artifact `15807484582` 已下载。复核概览40帧并继续
查看任务页图时，确认320dp双倍字级下任务筛选标签折行，挤占列表空间；900x360标签仍单行，
任务首屏较短主要受视口高度限制。APP `d34bdac` / `.182+196` 已推develop：缩短筛选标签、固定
单行并增加四视口测试断言；本机 `flutter analyze` 通过，Termux上的 `flutter test` 受
Flutter tester仅支持Linux/Windows/macOS限制而不能运行。Android
[47280337804](https://github.com/liyw0205/fls-for-android/actions/runs/47280337804)
原始attempt的专项、完整测试及UI artifact上传均成功；APK步骤因Maven Central对Kotlin依赖
返回HTTP 429失败，并非测试失败。同SHA attempt 2当前仍在运行。另复核发现320dp双倍字级
任务总数“51个任务”断行；APP `1d01286` / `.183+197` 已推develop，压缩为“51 项”，增加
四尺寸单行几何断言。[Android 47475198198](https://github.com/liyw0205/fls-for-android/actions/runs/47475198198)
正在验证该follow-up；Termux `flutter analyze` 和格式通过，本机Flutter tester受Android宿主限制。
需取得该候选完整CI、APK及UI artifact证据。FLS `develop` fetch后为 `39dbe4b`。边界见[任务页面记录](PANEL-TASK-PAGES-PLAN.md)。

2026-12-04最新：APP `ed14764` / `.181+195` 的
[Android 47245661706](https://github.com/liyw0205/fls-for-android/actions/runs/47245661706)
已终态success：关联专项47项、完整4626项测试、31套统一候选HTTP共231项零跳过，
arm64 APK/版本日志/UI artifact上传成功，正式Release按develop门禁跳过；配对FLS
`39dbe4b`。APK已下载并校验，SHA-256
`73ee3bb511f4d3011ebf9800ce42e16767329338671c33bdb3c4ae09551ce749`，包名
`top.fls.fls_for_android`、版本`0.1.181+195`，v2签名有效；公开证书为Android Debug，
SHA-256 `4a24d4d1677a67d2bbfd13d20f5b0fe5e3268d2029bc6531cca71351eb35ff79`，不兼容旧正式版。
版本日志已下载；UI artifact
[15798830589](https://github.com/liyw0205/fls-for-android/actions/runs/47245661706/artifacts/15798830589)
已完整下载并与GitHub digest匹配，SHA-256
`acc362e8802c3da09f4cb2397188f7433c1ef9db866fe2faa1d08913ed6f5b69`，ZIP CRC通过。
关联导航32帧在浅/深色和320/360/900/1280宽度均已实际查看，未见新重叠或产品缺陷；
滚动取景中的前序内容部分离开视口。该有限审阅不关闭全量M6。
同一artifact内本机环境/APP更新/首次设置176帧再抽查50帧，覆盖320dp浅深色及900x360关键状态；
进度、主要动作和边界反馈可见，未见新重叠。不是176帧全量审阅或系统键盘/真机验收。
M6全量页面/主题/业务矩阵、兼容签名、M7最终配对与覆盖升级、用户手测仍开放，
因此不合并、不正式发布。

2026-12-04：APP `.180+194` / `dc94dfa` 的
[Android 47156673002](https://github.com/liyw0205/fls-for-android/actions/runs/47156673002)
已终态success：关联专项47/47、31套统一候选HTTP共231项零跳过、完整4626项测试、
arm64 APK与版本变更日志均成功上传；正式Release按develop门禁跳过。FLS配对
`39dbe4b`。APK已下载校验ZIP并核对包名/版本/公开证书，证书仍为Android Debug，
证书SHA-256 `349fe36cb371f8341ff67dd7a378ce1eba607c43755b0ec46ea3df96a7e30bb6`，
不兼容旧正式版；APK SHA-256 `8432f4ee3bd3c6a5ec2aca833dca3dd7cba7b8598f8ae6af451f564b8fcf90b2`。
[开发APK](https://github.com/liyw0205/fls-for-android/actions/runs/47156673002/artifacts/15757306477) ·
[版本日志](https://github.com/liyw0205/fls-for-android/actions/runs/47156673002/artifacts/15757536286) ·
[界面artifact](https://github.com/liyw0205/fls-for-android/actions/runs/47156673002/artifacts/15756207647)。
实际查看同一SHA环境关联页32帧（浅/深色、320/360/900/1280宽度、
历史/详情/日志/诊断）；确认320dp双倍字级下两个分段筛选超出视口，且1280宽页面
主导航居中偏离内容列。此有限审阅触发APP `a76f087` / `.181+195` 修复和几何断言。
首轮 [Android 47244359647](https://github.com/liyw0205/fls-for-android/actions/runs/47244359647)
终态failure：断言在测试滚动到记录后才检查顶部导航，900x360时导航已正常滚出视口，
故误报两项；320/360/1280布局通过。失败UI artifact
[15792349402](https://github.com/liyw0205/fls-for-android/actions/runs/47244359647/artifacts/15792349402)
SHA-256 `7c78cefbb961c10eb2a986b7eb477efbad3cde817fe8ba419350b405f66d8735`，ZIP校验通过；
实际审阅其320/1280历史页截图，确认控件紧凑和左对齐生效。`ed14764` 仅将断言移至历史列表出现后、滚动前，
保持产品和版本不变；[Android 47245661706](https://github.com/liyw0205/fls-for-android/actions/runs/47245661706)
已终态success并产出`.181+195` APK/版本日志/UI artifact；APK公开证书仍为不兼容旧正式版的Android Debug。
新UI artifact已完整下载，关联导航32帧均已有限实际审阅。两仓仍仅推进develop；全量M6、
兼容正式签名、M7配对/覆盖升级与用户手测未关闭，不合并或发布。

2026-12-03：最新已完整通过 APP 为 `.179+193` / `547819e`；`.180+194`
安装历史关联导航候选继续开发验证，
尚不合并两个 `develop` 到 `main`。
面板主要业务已有 Flutter 原生入口及前后端自动化配对。剩余工作是最终界面验收、
正式签名和真机更新链路，不能将单个开发工作流成功等同于正式交付。

`.180` 产品 `ffc04b6` 的 Android `47078070048` 已终态failure：下载专项23通过/
1失败，独立命令未传新候选SHA，fixture仍要求旧默认 `ad2d138`，后续步骤跳过。
`5155e32` 补三个独立命令；进一步核对全套调用点后，`08c40df` 也对齐全部现代
HTTP目录和编译参数，六类旧端目录保持独立。版本仍 `0.1.180+194`，产品不变。
`08c40df` / Android `47080248495` 已终态failure：下载/历史日志和两域布局通过，
新关联专项21通过/15失败。真实日志GET不返回ID，另有转场/懒构建等待问题。
`fb0081c` 用已校验查询ID解析200/503日志、拒绝显式冲突身份，并修正测试的转场
和滚动；七个新增manager回归留仓，版本仍 `.180+194`。后端不变。
[Android 47083312181](https://github.com/liyw0205/fls-for-android/actions/runs/47083312181)
已终态failure：关联专项42通过/5失败。七身份回归和三损坏关系真实HTTP通过，
剩余三正常HTTP转场定位、两900横屏日志滚动定位失败；统一HTTP、全套/APK跳过。
`72feadc` 仅修两测试的转场等待、精确作业ID及外层列表绑定，产品和版本不变。
[Android 47086383511](https://github.com/liyw0205/fls-for-android/actions/runs/47086383511)
已终态failure：45通过/2失败，六真实HTTP全部通过。仅两900日志滚动定位仍失败，
外层列表绑定不是完整根因；统一HTTP、全套/APK跳过。`5593a9b` 仅增加失败时的
滚动位置/实际日志及PNG取证，未更改手势、上限、原断言或产品，后续CI待确认。
尚未取得完整Green，不沿用 `.179` 的通过记录。

配置生命周期 `.178` / `5300829` 的 Android `47051653190` 已完整成功：4576项测试、
30组225项统一HTTP零跳过及APK/版本日志通过。但接续回归确认，显式显示敏感源后
切后台，恢复读取失败时保存其他字段可能误清空源，因此不推荐该包手测。
`.179` 产品修复 `5b40c65` 已将7项新增回归转Green，配置组合108项和配置布局40项
通过；首轮环境滚动助手等待持续动画超时，`547819e` 仅修助手。

## 当前候选

[Android 47057345259](https://github.com/liyw0205/fls-for-android/actions/runs/47057345259)
准确源码 `547819e03b74e97b98048086fd4e09970382b3f0`，版本 `0.1.179+193`。
已终态success：配置组合108项、配置布局40项、环境布局40项、完整4583项、
30组225项统一HTTP零跳过及APK/日志全部通过，正式发布跳过。完整日志没有
RenderFlex/hit-test警告。APK/版本日志已完整下载并核对digest/CRC，实际包名、版本和
公开证书已检查；新画面ZIP仍在续传，未审阅该批新图。
本次完整配对FLS `ad2d138`；新后端 `39dbe4b` / `20261203.3`（254）的Native22/22
及三实际打包已成功，`.180` 接安装历史关联导航，见[接续方案](PANEL-ENVIRONMENT-HISTORY-PLAN.md)。

[.179 开发 APK](https://github.com/liyw0205/fls-for-android/actions/runs/47057345259/artifacts/15698765195) ·
[.179 版本日志](https://github.com/liyw0205/fls-for-android/actions/runs/47057345259/artifacts/15697737844)

配置 `.177` / `2834b00` 的112帧/32张联系图已全部有限实际审阅，包含16张确认
正文末尾帧；`.179` / `5b40c65` 已核对112帧基础完整性，实际仅复核8张隐藏源原图。
新的环境128帧仍需本候选产物和实际审阅，不将专项通过等同全部画面验收。
接续 `08c40df` 失败run的完整UI ZIP已核对digest/CRC，配置112帧、环境128帧
基础检查通过。实际查看环境32张确认末尾帧、配置32张保存/冲突首尾帧，未见新
重叠或操作按钮裁切；仅为有限审阅，不计关联24帧或全量M6完成，见验收清单。

## 历史开发包

历史日志接续候选：FLS `ad2d138` / `20261203.2`（253）已完整通过 Native22/22
及三实际打包，新增日志引用用例在Linux/Windows均实际通过。APP `.177+191` /
`1eba4ee` 的 [Android CI](https://github.com/liyw0205/fls-for-android/actions/runs/47029498088)
已终态成功：历史专项21项、完整4532项、30组225项统一后端HTTP零跳过，
APK及版本日志上传成功，正式发布跳过。首轮13项测试夹具失败已关闭；产品
与 `15fc8ce` 相同。新增32帧/八联系图已实际审阅，APK/日志已下载核对digest、
包名/版本及公开证书；仍为与旧正式版不兼容的debug签名，不代表全量可发布。

[.177 开发 APK](https://github.com/liyw0205/fls-for-android/actions/runs/47029498088/artifacts/15686177431) ·
[.177 版本日志](https://github.com/liyw0205/fls-for-android/actions/runs/47029498088/artifacts/15685843627)

准确产物见[历史日志规格](PANEL-HISTORY-LOG-PLAN.md#精确产物与画面范围)。配置页及
运行环境页各96帧/24联系图已完成有限实际复核；配置末尾接续已由文首准确批次验证。
继续其余M6业务/生命周期和M7门槛；以下`.176`为上一已核验包。

接续批 `.176+190` 补面板普通文件原生下载，后端 `e7b6a63` /
`20261203.1`（252）已推 develop，本机 44 项相关回归通过，Native22/22及三类
实际打包成功。APP `9a73153` 的字节/百分比、取消、系统保存和菜单入口已实现，
前两轮发现的临时目录与测试等待问题已关闭。Android `46946486481` 第1次运行
通过24项下载专项、4511项完整测试及29组223项统一真实HTTP（零跳过）；仅APK
构建因Maven Central 429限流失败。同一提交第2次运行已全部成功，再次通过上述
测试并上传APK/日志；首轮32帧及8张联系图已校验并有限实际审阅。实际APK的
包名、`.176`/190及公开证书已核对，仍是与旧正式版不兼容的debug签名。
准确证据见[下载规格](PANEL-SCRIPT-DOWNLOAD-PLAN.md)。

[.176 完整工作流](https://github.com/liyw0205/fls-for-android/actions/runs/46946486481/attempts/2) ·
[.176 开发 APK](https://github.com/liyw0205/fls-for-android/actions/runs/46946486481/artifacts/15679051495) ·
[.176 版本日志](https://github.com/liyw0205/fls-for-android/actions/runs/46946486481/artifacts/15678886641)

历史记录“本次日志”缺口已由`.177`自动化配对完成；全量界面验收和下方正式发布
门槛仍未关闭。

| 项目 | 提交与版本 | 验证 |
| --- | --- | --- |
| FLS 当前后端 | `39dbe4b` / `20261203.3`（254） | Native22/22、三实际打包成功；APP `.180` 的31套/231项统一HTTP零跳过 |
| APP 当前成功候选 | `2be8678` / `0.1.184+198` | 工作流47523560836成功，4634项及APK/UI/日志通过；三ZIP摘要/CRC核对，任务46帧有限实际审阅；Debug签名不兼容 |
| APP 接续回归 | 产品仍 `.184+198` | 新建任务取消/重开和延迟三模式专项；静态检查通过，先验证标签折行Red，再修产品 |
| APP 上一失败候选 | `a76f087` / `0.1.181+195` | 45项通过/2项误报：900x360测试先滚动离开导航再断言；320/360/1280布局通过 |
| APP 上一完整成功候选 | `dc94dfa` / `0.1.180+194` | 关联47/47、完整4626项、31套231项统一HTTP零跳过、arm64 APK/版本日志成功；32帧有限审阅发现窄屏筛选溢出 |
| APP 上一测试候选 | `3c5c1a5` / `0.1.180+194` | 仅修返回上方关联按钮使用向上手势；后继`dc94dfa`完整验证成功 |
| APP 上一取证候选 | `dafa141` / `0.1.180+194` | 关联45通过/2失败；证实日志已显示，返回关联按钮滚动方向错误，统一HTTP/全套/APK跳过 |
| APP 上一失败候选 | `72feadc` / `0.1.180+194` | 六真实HTTP通过；关联45通过/2失败，统一HTTP、全套/APK跳过 |
| APP 上一失败候选 | `fb0081c` / `0.1.180+194` | 七身份回归通过；关联42通过/5失败，统一HTTP、全套/APK跳过 |
| APP 当前成功候选 | `547819e` / `0.1.179+193` | 配置组合108、全套4583、30组225项HTTP零跳过、APK/日志成功且已下载核验；UI续传中 |
| APP 上一完整成功包 | `5300829` / `0.1.178+192` | 4576项、30组225项HTTP零跳过及APK/日志成功；存在文首误清空源缺陷，不推荐手测 |
| APP 历史成功候选 | `1eba4ee` / `0.1.177+191` | 历史21项、完整4532项、30组225项HTTP零跳过、APK/版本日志成功；历史32帧有限实际审阅 |
| APP 上一成功候选 | `9a73153` / `0.1.176+190` | 24项下载专项、4511项完整测试、29组223项HTTP零跳过、APK/版本日志成功；下载32帧有限实际审阅 |
| APP 上一成功包 | `e251a86` / `0.1.173+187` | 七项数据保留/生命周期专项、4422 项完整测试、28 组 221 项真实 HTTP（零跳过）、arm64 APK 成功 |
| APP 产品实现 | `fb0a6d6` / `0.1.174+188` | 40 项同步布局专项、4462 项完整测试、28 组 221 项真实 HTTP（零跳过）、APK 与版本日志上传全部成功 |
| APP 最新测试跟进包 | `6ae0966` / `0.1.174+188` | 16 项工作区流程、4470 项完整测试、28 组 221 项真实 HTTP（零跳过）、APK 与版本日志上传全部成功；产品源码不变 |
| APP 最新产品候选 | `0c71197` / `0.1.175+189` | HTML 文档原生排版；4487 项完整测试、28 组 221 项 HTTP 零跳过、APK/版本日志成功，新增 24 帧已有限实际审阅 |

`.175+189` 补在线脚本 HTML 文档原生排版，复用现有 Markdown 的主题、
代码复制和链接/章节导航。此前 HTML 格式直接显示源码；新实现不执行 HTML，
也不自动加载图片、嵌入或表单。新增转换、组件与八布局目录到详情流程已完整 CI 通过。

[.175 完整工作流](https://github.com/liyw0205/fls-for-android/actions/runs/46929877226) ·
[.175 开发 APK](https://github.com/liyw0205/fls-for-android/actions/runs/46929877226/artifacts/15635695844) ·
[.175 版本提交日志](https://github.com/liyw0205/fls-for-android/actions/runs/46929877226/artifacts/15636256538)

该批 UI/APK/日志已下载并与 GitHub digest 核对，APK 包名/版本及公开证书已检查，未安装。
证书仍为 Android Debug，与旧正式版不兼容，准确产物及审阅范围见验收清单。

[.174 测试跟进工作流](https://github.com/liyw0205/fls-for-android/actions/runs/46879965387) ·
[.174 测试跟进 APK](https://github.com/liyw0205/fls-for-android/actions/runs/46879965387/artifacts/15605408072) ·
[.174 测试跟进日志](https://github.com/liyw0205/fls-for-android/actions/runs/46879965387/artifacts/15605037256)

该批 UI 已下载并核对摘要，新增 128 帧/32 张联系图已有限实际审阅。
该批 APK 与日志只核对上传元数据，未下载、安装或核对证书；下方公开证书仅对应 `fb0a6d6` 包。

[.174 完整工作流](https://github.com/liyw0205/fls-for-android/actions/runs/46849755178) ·
[.174 开发 APK](https://github.com/liyw0205/fls-for-android/actions/runs/46849755178/artifacts/15589693943) ·
[.174 版本提交日志](https://github.com/liyw0205/fls-for-android/actions/runs/46849755178/artifacts/15591225560)

上一 [.173 开发 APK](https://github.com/liyw0205/fls-for-android/actions/runs/46838447858/artifacts/15585607540) ·
[.173 工作流](https://github.com/liyw0205/fls-for-android/actions/runs/46838447858)

两版现代 HTTP 用例均配对上述 FLS 提交，旧端用例保留历史版本。
`.174` APK、UI 与版本日志 ZIP 已下载并与 GitHub digest 核对。APK 包名
`top.fls.fls_for_android`、版本 `0.1.174`/188 和公开证书已检查，未安装。
产物到期于 2026-12-16；准确摘要、有效期与界面边界见[验收清单](APP-RENDERING-ACCEPTANCE.md)。

## 发布前剩余工作

1. **固定兼容签名。** 目前 release 构建仍用临时 debug 签名。
   最新已核验 `.184` APK公开证书为
   `12be4ccd2d94abdafa725050969c91b48c4ac472ce443f0d140bbd1652548daa`，
   是Android Debug，不兼容旧正式版。历史 `.179` APK公开证书为
   `2e367ee45c81b89e9c81ca91beb67f948241b10a04cde028aa0132bb6bcab595`，
   为Android Debug，与旧正式版及上一开发包不兼容。
   历史 `.177` APK 证书为 `521155d92289a7654bd1871cdbf841d0603e995c82d0f15915b904fb31c3d18d`。
   上一 `.176` APK 证书为 `92156ce252bff3c5dd4250b392e774f52ff31fa6b721fc7b16843f23e9de6997`。
   已下载核对的 `.174` 开发 APK 证书为
   `a41b89ed46cc38498d2534f5defe9ec21dbf110e667d0be8cce58a484d5e43f9`，
   与旧正式版 `v0.1.30+35` 的公开证书不符。
   需确认旧签名密钥是否仍可用，并通过项目 CI 配置稳定签名。这里只核对公开证书，
   没有读取、生成或上传私钥。正式发布步骤已经会拒绝证书不符的 APK；
   本次也用 `.174` 实际验证了拒绝路径，不将校验脚本等同稳定签名已经配置。
2. **完成界面验收。** 远程列表编辑的浅深色、360 竖屏和 900 横屏、双倍字号八帧已实际查看。
   键盘下的重复地址提示与操作按钮可见，横屏其他内容需滚动。其余业务按功能矩阵继续核对
   主要页面、长内容、模态、返回、切后台和面板切换，不以截图数量代替逐项验收。
   新同步页的 88 帧/24 张联系图已实际查看，覆盖浅深色和四视口。短横屏滚动
   取景中部分上方标题/图标在视口外；该批不替代系统键盘、完整登录或其他域验收。
   八管理入口联动已通过，128 帧/32 张联系图完成有限实际审阅；滚动后取景、配置确认
   正文和窄屏省略边界见[工作区记录](PANEL-WORKSPACE-PLAN.md#下一批管理域联动复核)。
   继续核对其余真实业务表单、写入、列表/日志和生命周期矩阵。
3. **用户真机手测。** 按下面清单反馈，再以最终候选修复回归；不做 ADB。
4. **锁定发布配对。** 以最终 APP/FLS 产品提交重跑双方完整工作流，确认旧 APP/Web 兼容，
   核对实际 APK 签名、更新日志、版本号和覆盖升级结果后，整理合并候选。

## 真机手测顺序

- 在独立测试设备上安装开发 APK。保留原正式版安装，开发包签名不兼容时不要卸载原安装来测试覆盖升级。
- 本机环境：基础/Full 差异、实时下载字节与百分比、五内置源/自定义源和批量测延、
  最近十版与日志/切换、本机脚本安装和更新时面板无需启动。
- 面板原生页面：登录/退出、任务/合集/记录、文件/在线脚本、变量/设置/代理/通知、
  备份/恢复、版本维护；检查日常读写、失败提示与原请求恢复。
- 原生同步仅使用可覆盖的独立数据：先验证取消/切后台，再验证 data 替换；
  核对本机 scripts、日志、data/backups 保留，以及此前运行/停止的服务状态恢复。
- 兼容签名就绪后，在保留原正式版数据的设备上做覆盖升级，核对面板列表、配置、
  脚本、任务和本机数据，再验证 APP 检测更新和安装链路。

## 合并顺序

全部门槛通过后，先合并发布兼容旧客户端的后端，再合并发布 APP。
当前只提交推送两个开发分支；尚未执行 main 合并、正式 tag 或 Release。

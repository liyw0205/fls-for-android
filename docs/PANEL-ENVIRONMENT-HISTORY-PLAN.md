# 安装历史关联原生导航

## 2026-12-04 关联导航完成与窄屏布局跟进

APP `dc94dfa` / `.180+194` 的
[Android 47156673002](https://github.com/liyw0205/fls-for-android/actions/runs/47156673002)
已终态success：关联专项47/47、完整4626项、31套统一FLS `39dbe4b` HTTP共231项
零跳过，arm64 APK与版本日志成功。日志导航返回测试的根因纠正及精确完整结果见
下方验收记录和[合并发布状态](RELEASE-READINESS.md)。

同一SHA的32张关联导航截图已实际审阅。320dp双倍字级时，主分段和历史筛选超出屏幕；
1280宽主分段控件居中偏离内容列。APP `a76f087` / `.181+195` 去掉分段图标、
隐藏冗余选中图标、缩小内边距并左对齐主导航。首轮
[Android 47244359647](https://github.com/liyw0205/fls-for-android/actions/runs/47244359647)
的几何断言在测试滚动后才运行，900x360时导航已正常离开视口，故2项误报；320/360/1280
布局测试通过。失败artifact已校验并有限审阅320/1280历史图。`ed14764` 将几何断言
移到滚动前，不改产品或版本；[Android 47245661706](https://github.com/liyw0205/fls-for-android/actions/runs/47245661706)
已终态success：关联专项47项、完整4626项测试、31套统一候选HTTP共231项零跳过，
arm64 APK/版本日志/UI artifact成功；FLS仍为`39dbe4b`。`.181+195` APK已核验，
签名为Android Debug，不能覆盖旧正式包。UI artifact `15798830589` 已与GitHub
SHA-256 `acc362e8802c3da09f4cb2397188f7433c1ef9db866fe2faa1d08913ed6f5b69`匹配，
ZIP CRC通过；关联导航32帧（浅/深色、320/360/900/1280、历史/详情/日志/诊断）均已实际查看，
未见新重叠或产品缺陷，滚动取景中的前序内容部分离开视口。仅关闭该域有限画面复核，
全量M6/M7仍开放。FLS仍为 `39dbe4b`，不做ADB或真实包管理。

`5593a9b` / `47091027877`、`442da92` / `47102332960`、`e6d9d92` /
`47104484927`、`dafa141` / `47107373617` 均已终态 failure，关联专项均为
45通过/2失败，六真实HTTP通过，统一HTTP/全套/APK跳过。后两次完整运行证明
详情初始 offset 为0；`dafa141` 的失败日志同时证明日志普通 finder 命中1、
`Offstage(false)`。准确堆栈指向该测试第199行：日志已经显示并通过原断言后，
第二次助手调用返回上方“原安装”按钮，却继续向下滚；不是日志 finder 或共享
scroll offset 的故障。此前“日志仍未找到”的归因被本次证据否定。

`3c5c1a5` 为此返回步骤显式使用 `delta: -100`，向下读取日志的步骤及手势上限
不变。撤掉先前未经证实的 `primary: false` 产品改动；保留初始位置、精确作业ID、
GET-only、原日志与诊断断言，增加日志完整可见断言和八张日志取景，预期关系图
由24增为32帧。失败证据记录实际 target/delta，两个步骤均可保存失败PNG；先前
第二次调用未传截图参数，故旧artifact没有两张失败PNG，不能宣称已实际查看。
本机 format/analyze/diff-check通过；Termux不能运行Flutter tester，完整验证交CI。
取得关系专项、统一候选HTTP、全套与APK后再审阅32帧及继续M6/M7，不合并发布。

## 目标和已查证的缺口

接续全量 Flutter 前端 M6；两仓仅 develop，不做 ADB，不运行真实安装、卸载或稳定面板。
FLS `ad2d138` 的 `routes/deps.py:_install_history_payload` 已校验重试双方 ID、
kind 和 package，Web 历史表使用 `retry_relations` 提供原安装和后续重试链接。
APP `547819e` 的 `PanelInstallJob` 只保存 `retryOf` / `retriedBy`，历史与作业详情
均未提供关联入口。日志 API 已调用相同校验函数，但只返回原始关联 ID，未透传
已校验关系及诊断；不能把原始 ID 直接当成可信的关联导航。

H1：真实日志 API 缺少已验证关联字段。扩展现有后端历史成功/损坏关系回归，
先断言日志 API 与历史的关系和诊断一致，取得 Red，再补只读响应字段。
H2：APP 未渲染历史关联。新增真实页面、manager、受控 HTTP 点击回归确认缺口，
随后接历史及详情的原安装/后续重试导航，打开准确作业 ID 并可返回原页。

## 实施与验收

1. 后端日志响应复用现有 `history_payload` 的 `retry_relations` 和
   `retry_relation_diagnostic`，不改变重试、取消、幂等、Web 或旧客户端字段。
   已损坏关系返回诊断且无链接，原回执和日志仍可读取。相关回归必须先 Red 后 Green。
2. APP 为已验证关系增加有界 DTO，历史与详情共用原生关联入口；只用 API ID 查询，
   不打开 `log_url` / WebView，不使用关联元数据推断当前作业结果。
   旧后端缺字段时仍可读原历史/日志，不用原始 `retry_of` / `retried_by` 猜测链接。
3. 生产点击验证依赖安装、依赖卸载、运行器三种关系；原作业→后续重试→原作业
   及返回历史保留筛选，只发送 GET。损坏/缺失关系不生成入口，401、迟到回包和
   安装身份变化遵循既有门禁。正文及链接覆盖浅深色、窄屏、大字和横屏。
4. 后端递增版本并执行相关 Python 回归、Native 和三打包；APP 递增版本，执行
   format/analyze、关系专项、统一候选真实 HTTP、完整测试及 APK。新产品提交和
   实际 CI/产物单独记录，不借用 `.179` 验收。

影响面：FLS 日志 GET 与既有历史回归；APP 环境 DTO、历史/作业页、相应 manager
调用与测试。无新依赖、数据库迁移、签名凭据或真实包管理。新增字段为兼容扩展，
失败回到精确日志区分契约、测试和页面；原始 Red 保留，不回滚用户改动。
A1–A10 和 B3/B5/B6/B9/B11 由上述范围、实码 trace、验证和恢复覆盖；其余 B 项
不适用。超过五文件落检查点。全量 M6/M7、兼容签名和用户手测仍开放，不合并发布。

## 后端与APP回归检查点

后端原成功/损坏历史两回归扩展日志API断言，先取得2测试3失败，均为日志响应
关系字段缺失；透传原校验结果后转Green。四文件相关回归83项完成、82通过/1跳过，
保留既有fixture资源警告和预期故障日志，不宣称零警告。后端 `39dbe4b` /
`20261203.3`（254）已推 develop；Native及三实际打包的准确终态见下方记录。

APP先新增五项真实页面/manager/API的受控GET测试：三类作业历史→后续重试→原安装
及返回保留筛选；缺失关系诊断和旧后端无元数据两类降级。链接中的任意 `log_url`
不应被打开。新增独立CI步骤先获取原产品Red，不提前修改APP产品或递增版本。

APP `9c92598` / Android `47074632435` 已终态failure：两降级场景通过，三作业
关系场景均在历史页准确找不到“后续重试”，日志已保留，证明渲染入口缺口。
`.180+194` 候选新增有界、绑定原始方向/ID的关系DTO；历史和详情复用原生入口，
不保存或打开返回URL。诊断独立完整显示并禁止新重试，旧端无关系仍可读原日志。
返回关联页刷新该页，返回历史保留原筛选；接入新后端候选 `39dbe4b`。

后端Native `47062183945` 已22/22终态success；Module `47062183947`、Desktop
`47062183932`、EXE `47062184079` 的实际构建成功，正式发布均跳过。
APP候选新增关系解析/拒绝、八布局24帧和六个真实HTTP点击场景。独立临时FLS
fixture的正常及损坏两自测通过，保留安装记录/日志原字节且只读；这不替代Flutter点击。
本机format/analyze/diff-check已通过，Green、统一候选HTTP、全套/APK和新图尚待精确CI。

## 候选参数回归接续

`ffc04b6` / Android `47078070048`已终态failure：独立下载23通过/1失败，
fixture在启动前明确报 `Download fixture backend revision mismatch`。
checkout是 `39dbe4b`，未传 `--dart-define` 使下载/历史日志仍使用旧默认 `ad2d138`；
新关系测试、统一HTTP、全套和APK均跳过，不是关系导航的Green证据。

`5155e32` 为三个独立候选命令传编译参数；核对全套发现它也未传参数且现代
目录仍混用历史批次，`08c40df` 将九个现代目录统一为候选并保留六个独立旧端
目录，与 `tool/verify_candidate_pair.py` 的映射一致。没有更改产品、默认兼容pin
或fixture的SHA强校验。原下载pair失败用例留仓；本机旧revision稳定Red、新revision
隔离下载Green、旧revision再次Red，原脚本字节不变，但不替代Flutter生产点击。

`08c40df` / `47080248495`和中间 `5155e32` / `47080032599` 均已自然终态failure，
没有取消或重启；关联专项21通过/15失败，下载、历史日志及两域布局已通过。
统一HTTP、全套和APK跳过。中间候选也未补齐全套调用点，不作为最终候选。

## 真实日志查询与导航等待修正

六个真实HTTP页面报“安装作业字段无效”。FLS `deps_install_result` 返回状态而非
作业ID，日志路由补业务字段/关联但仍不返回ID；manager此前直接调用严格DTO。
`fb0081c` 只在已校验的GET日志查询中绑定已知installId，任何显式ID冲突仍拒绝。
200与结构化503共用解析，历史列表/写入DTO、安装身份和生命周期门禁保持不变，
不通过伪造fixture ID或改变后端响应掩盖协议问题。七新增manager用例留仓。

另三项正常导航因转场未结束时pageBack看到两个Back tooltip而失败，六项布局
等待900短横屏初始行或窄屏日志的未构建内容。测试先等实际SliverList/作业关系，
滚动真实日志，等转场完成后返回；原GET计数、日志内容、筛选和返回断言保留。
没有RenderFlex失败证据，不修改产品布局。本机format/analyze/diff-check通过。

[Android 47083312181](https://github.com/liyw0205/fls-for-android/actions/runs/47083312181)
已终态failure：关联47项中42通过/5失败。七身份manager回归、三损坏关系真实HTTP
及三个受控正常导航通过。三正常HTTP到达child日志后转场尚未结束，历史与详情
均有原安装按钮，ensureVisible匹配到两个；两900布局未明确绑定详情外层ListView，
日志懒构建的滚动定位失败。下载/历史日志/配置环境专项通过，全套/统一HTTP/APK跳过。

`72feadc` 仅修两测试：等转场完成并断言精确child/parent作业ID，900布局绑定
当前详情外层列表后实际滚动到日志，再回到关联按钮。全局助手、产品、后端及
版本不变，保留原GET-only、准确请求次数、日志字节和诊断断言。
本机两文件format、全仓analyze及diff-check通过；
[Android 47086383511](https://github.com/liyw0205/fls-for-android/actions/runs/47086383511)
已终态failure：45通过/2失败，三正常精确child/parent及三损坏关系真实HTTP全通过。
两900日志仍在scrollUntilVisible后未找到，外层列表绑定不是完整根因；
统一HTTP、全套/APK仍跳过。`5593a9b` 仅在失败分支记录外层/嵌套scroll offset、
max/viewport、offstage日志与实际SelectableText，再保存失败PNG；保留原手势、
上限和断言，区分嵌套手势、边界/懒构建或文本finder问题，不改变产品掩盖Red。
取证候选本机format/analyze/diff-check通过，CI待确认。仍为尚无APK的同批
`.180+194`；后续取得47专项Green、统一候选HTTP、全套、APK和24关联帧，再
继续其余M6/M7，未提前合并发布。

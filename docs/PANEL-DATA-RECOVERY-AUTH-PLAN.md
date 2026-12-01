# 未完成 data 事务的原生认证恢复

接续源码恢复 APP `7665da8` / `.158+172` 的 Android `46586016365` 已终态成功，
全部 2715 项、22 份实际 HTTP/APK 通过，包含本域完整导航回归；data pin 仍为
`6987647`，原有 20 份和新增源码 pin 不变。新增源码 24 帧有限实际审阅及准确
产物见[维护恢复规格](PANEL-MAINTENANCE-RECOVERY-PLAN.md)，不将该审阅移记给
data 页面或全量 M6/M7。控制/时间和在线脚本/调试等恢复、固定签名/覆盖升级与
用户手测继续开放，下文保留本域 `.157` 的确切证据。

最新验证：APP `c47dd7868884994c8373ae4f6d04c83ec99e59f2` / `0.1.157+171`
的 Android [46581629539](https://github.com/liyw0205/fls-for-android/actions/runs/46581629539)
已终态成功，全部 2663 项、data 授权/页面/七种完整入口点击专项、21 份实际 HTTP
文件和 arm64 APK 通过。此前 `.156` 的 scripts 恢复查询时序失败已由提交前等待
修正关闭；没有放宽正常认证或重试业务请求。原有 20 份 HTTP 仍固定 `17311bb`，
新增 data 固定 `6987647`，不能将多批 pin 合算成单一最终全量配对。

[APK 15455983060](https://github.com/liyw0205/fls-for-android/actions/runs/46581629539/artifacts/15455983060)
元数据对应上述准确 SHA，11,685,482 字节，到期 `2026-12-15T05:36:35Z`。
未下载或安装本包；UI `15456336033` 元数据已核对，未下载/逐图审阅。上一 `.156`
的 16 帧完整性检查和 8 张联系图有限实际审阅只属于该历史截图包，不能移记给此包。
data 自动化候选通过后继续维护/控制/时间、在线脚本/调试等剩余 M5、全量 M6/M7、
固定签名/覆盖升级和用户手测，不合并或正式发布。下文保留历史状态。

2026-12-01：APP `8fb8f49` / `.156+170` 的 Android `46577827583`
授权/独立页面/七种真实 data HTTP 点击专项全部通过（89 项）；完整测试为 2662
通过、1 失败，APK 未构建。失败是既有 scripts 恢复配对在提交后立即查询原结果，
与后台目录提交的独占租约相遇；普通认证返回 `503/panel_storage_busy` 符合边界。
`.157+171` 为该夹具加入提交前显式等待，先验证原结果再释放提交并核对真实效果，
不重试业务请求或放宽后端门禁。当前/旧端/不支持端的实际 HTTP 自测均通过。
data 点击测试改为从完整面板入口开始，验证 `/api/status`、`/api/tasks` 均 503 后
仍可经“管理 → 原操作记录”进入恢复；过期授权和旧端保留现场与索引。静态分析通过，
Flutter 行为、画面和新 APK 尚须本提交完整 CI；不提前关闭 data 或全量发布门槛。

本方案接续 [恢复与现场维护](PANEL-RESTORE-RECOVERY-PLAN.md) 的 R3 退出条件。
APP `.154+168` 服务层候选已加入逐请求恢复目标、原结果优先的受限查询和独立安装
身份读取，保持五字段索引与普通缓存隔离。新增授权/生命周期专项已通过本机静态
分析，行为结果以随后确切提交的 Android CI 为准。独立页面和真实 data HTTP
配对仍在实施，本批不能关闭 R3 data、M5/M6/M7 或合并发布门槛。

接续 `.155+169` 新增绑定恢复/安装身份的独立现场页。原结果可直接进入，不依赖
当前回执可读；只显式查询当前恢复与目录现场，不加载文件/作业首页。可读原回执
复用目录恢复原结果协议，坏/缺回执复用目录维护协议，丢响应后保留手机索引与原
查询入口，不自动查现场或重新提交。页面/导航/生命周期与大字布局测试已加入，
本机静态检查通过；实际行为、画面与 APK 仍以该提交后续完整 CI 为准。

`.155` / `7668e80` 的 Android `46576899434` 授权/页面首轮为 76 通过、6 失败，
六项均为大字/短屏的惰性列表控件等待：尚未滚动创建屏外按钮即等待它出现。
`.156+170` 改为先等待实际查询完成，再滚动定位并保留点击/确认断言；同时加入
固定 `6987647` 的独立 data HTTP fixture，原 20 份 HTTP pin 保持不变。
Python 实际 HTTP 自测七场景已通过：正常、丢响应、效果后原结果写失败、坏/缺
恢复回执、过期授权及真实旧 `17311bb`。前五条实际首次 data rename 后回滚成功，
原结果不变；过期/旧端零 POST、现场保留。这仍不代替 Flutter 点击/完整 CI。

后端 `ed1bd00` / `20261201.11` 已完成提交前授权签发，Native `46565122582`
终态 22/22 成功，三个实际打包成功。接续受限请求认证已提交并推送
`6987647f07f02d6894399d9ef29e19294d7f2e38` / `20261201.12`（243）；APP
产品仍为 `1abae2d` / `.153+167`，当前 20 份实际 HTTP 固定 `17311bb`，尚未接入
独立恢复导航或与新端配对。不能把 scripts-only 成功计为 data 场景完成。两仓仅
开发 `develop`；完成本批后仍继续其他 M5、全量 M6/M7、固定签名、覆盖升级和手测。

## 后端实现检查点

`.12` 新增请求级受限认证，明确 10 GET/3 POST 白名单、目标选择请求头、签名
原结果目标验证、绑定现场的过滤分页和整请求租约。普通认证优先；普通业务嵌套
访问仍拒绝。登记锁内再次核对授权和现场版本，恢复执行器复用已有租约。

本地扩展回归 153 passed、2 平台 skipped、228 subtests；最终恢复/维护/API
四文件回归 86 passed、196 subtests，JUnit 已保存。测试集重叠，不能相加。
[Native 46572395810](https://github.com/liyw0205/fls/actions/runs/46572395810)
已终态 22/22 成功，准确 SHA 为上述 `6987647`；新增授权专项 Linux 26 passed/76 subtests，Windows
23 passed/3 skipped/74 subtests，均已成功。三次实际打包均成功，正式发布跳过：
[Module](https://github.com/liyw0205/fls/actions/runs/46572395797)、
[Desktop](https://github.com/liyw0205/fls/actions/runs/46572395846)、
[EXE](https://github.com/liyw0205/fls/actions/runs/46572395789)。这些证据只属于后端，
不证明现有 APP 能在 data 事务中断后完成恢复导航或操作。

## 已确认的执行路径

- `paths.py` 在加载数据路径前调用 `backup_commit.recover_at_startup`，可在合法
  独占恢复租约内回滚。服务启动恢复不证明正在运行的 APP 能处理现场。
- `csrf.py` 先于 `auth.py` 执行；两者会读取管理员配置和原生 session 数据库。
  `load_auth_config`、`native_sessions._database(read_only=True)` 仅豁免待处理的
  scripts 事务。prepared data 中这两个文件可能正在 previous/replacement 之间，
  不能读取其他位置的配置或数据库替代正常验证。
- `_create_native_restore` 在 HTTP 请求中创建 worker，`_run_native_restore` 只持有
  app context。发起会话的已验证身份必须在请求结束前显式传递，不能在 worker 中
  从 `request`、环境 Token 或旁路凭据恢复。
- `backup_commit._commit` 在首次目录移动前写入完整 prepared journal。journal 中
  base、request_id、entries 的原目录/替换目录/工作目录及运行身份是绑定依据。
- 手机恢复页查询先经过 `/api/about/native/installation`；只开放维护 POST 无法形成
  可用流程。`PanelTasksView` 在普通任务 GET 失败后仍保留连接和管理导航，应直接
  验证 APP 重开后的管理/恢复入口，不依赖任务读取成功。

## 事务授权

采用提交前签发的短时专用恢复授权，绑定原生 Cookie 的哈希、CSRF 的校验摘要、
安装身份、恢复 ID、事务不可变身份和过期时间。它只授权核对和回滚这一笔事务，
不提供管理员身份或普通数据访问权限。

1. 仅从已经正常验证且完成二次验证的原生会话捕获身份；不保存 Cookie 原文、
   管理员 Token、TOTP、会话数据库或配置快照。旧 Web/X-Token 请求保留原协议，
   不凭这些请求签发 Cookie 恢复授权。
2. 在独占 data 租约内、首次目录移动前，重新验证会话仍存在、未过期、未撤销且
   凭据指纹仍有效，并核对当前安装身份。耗时解压期间的登出或凭据变化必须生效。
   不能只信任最初 HTTP 认证成功。
3. 授权写入 data 恢复范围外的私有有界存储，使用独立签名域、严格字段、原子发布
   和文件/父目录身份校验，复用项目既有 receipt I/O。有效期上限一小时且不超过
   原会话期限；GET 不续期，同恢复 ID 不覆盖原授权或改绑另一个会话。
4. prepared journal 已落盘、授权发布失败时，不移动任何目录；按现有事务错误
   路径恢复并保留可复核证据。签发与目录移动的顺序须由故障测试证明。
5. 不可变绑定不包含会随回滚变化的 state/outcome，但完整覆盖安装/base/恢复 ID/
   entries。同 ID 替换 journal、工作目录或安装身份不能继承授权。

## 请求边界

正常认证优先。只有受支持的明确恢复端点因待处理 data 事务无法读取认证数据时，
才检查该专用授权；普通 401、凭据指纹失效、二次验证未完成不能因此放行。
同一请求的 CSRF、认证和安装检查共用一次已验证的受限上下文，不设置普通登录
session，也不把例外传播给嵌套业务读取。

| 请求 | 受限授权下的范围 |
| --- | --- |
| GET installation | 只返回绑定的当前安装身份，要求真实安装文件仍匹配 |
| GET 备份能力/恢复能力/维护能力 | 仅返回完成该恢复流程所需的静态能力，不访问普通配置 |
| GET restores/目录维护列表与单项 | 只返回授权所绑定的恢复 ID；分页/总数均从过滤结果计算 |
| GET 恢复/维护原结果 | 严格校验回执协议、动作和目标，仅允许绑定恢复的目录恢复/结束原结果 |
| POST recover-directories | 原回执可读时复用 R1 执行器，保留确认与独立请求原结果 |
| POST 目录维护 recover/finalize | 仅绑定恢复，继续要求现场版本和确认；复用 R3 原执行器 |
| 其余路由/方法 | 不授予权限，继续正常认证或保护性忙碌响应 |

上述路径须在实现时列出准确 Flask endpoint/method 白名单，禁止用整个 `/api/backup`
前缀豁免。POST 必须核对原 CSRF，并在取得恢复租约/独占 data 租约后、预留独立
请求和产生效果前重新验证授权、安装、事务和确认版本，覆盖等待期间的身份变化。
原 owner 仍持有恢复租约时保留忙碌，不让授权访问正在移动的认证数据。

### 实码对照后的端点与页面依赖

2026-12-01 对照 FLS `17311bb` 与 APP `1abae2d`，受限请求候选仅有下列 endpoint；
实现时仍须逐项验证视图函数及内部读取，不因为列在表内就跳过目标校验。

| Flask endpoint | 方法 | 额外限制 |
| --- | --- | --- |
| `about.native_installation_info` | GET | 绑定的当前安装文件；不创建或修复安装标识 |
| `backup.api_backup_native_capabilities` | GET | 静态备份能力；不能间接读取普通配置 |
| `backup.api_backup_native_restore_action_capabilities` | GET | 仅恢复动作能力 |
| `backup.api_backup_native_maintenance_action_capabilities` | GET | 返回协议不代表授权全部维护动作 |
| `backup.api_backup_native_restore` | GET | URL 中的 `request_id` 等于绑定恢复 ID |
| `backup.api_backup_native_restore_history` | GET | 只读绑定恢复的回执，不能先扫描全部历史再过滤 |
| `backup.api_backup_native_directory_maintenance` | GET | 只构造绑定现场；从过滤后的集合计算分页与总数 |
| `backup.api_backup_native_directory_maintenance_item` | GET | URL 目标严格相同 |
| `backup.api_backup_native_restore_original_result` | GET | 签名回执版本 3，`restore_id` 匹配；只允许提交或目录恢复的原结果 |
| `backup.api_backup_native_maintenance_original_result` | GET | 签名回执版本 5，目标匹配且动作仅目录恢复/结束 |
| `backup.api_backup_native_recover_directories` | POST | 可读原回执；仍要求原协议的确认与目标绑定 |
| `backup.api_backup_native_recover_orphan_directory` | POST | 原回执缺失/损坏；确认、现场版本和独立请求绑定 |
| `backup.api_backup_native_finalize_orphan_directory` | POST | 已核对终态且确有结束条件；不能凭授权直接删副本 |

只支持 GET/POST 表中的精确组合；HEAD、OPTIONS、其他方法和其他 endpoint 不自动
继承例外。安装身份、query/body 的原严格校验仍执行。独立原结果的 URL 是本次动作
ID，不能拿它直接比较恢复 ID；必须先验证回执协议、签名、动作和 `restore_id`。
首次提交的原结果允许读取，是为了让 APP 从五字段索引确定原恢复 ID；不授予再次
提交恢复或人工声明结果的权限。

无 URL 目标的安装身份、静态能力和列表请求，使用 `X-FLS-Recovery-Restore`
携带已知原恢复 ID，服务端只做该 ID 的有界授权读取，不扫描授权目录。单项和
POST 从 URL 取目标；独立原结果从已验证的签名 v3/v5 回执取 `restore_id`，不能
把动作请求 ID 当成目标。若同时提供该请求头，必须与解析目标完全相同。该 ID
是现有公开标识，不是凭据，也不增加手机五字段持久索引。仅有动作记录时，APP
先直接查询该原结果，再以目标 ID 查询安装身份，核对原记录的安装身份后接纳
结果；这条特定恢复流程不得复用先查安装身份的普通路径或污染普通安装缓存。

APP 的 `PanelBackupView._load` 会并发读取能力、普通备份文件和作业，再读取归档
维护与恢复历史。不能通过开放 `/files`、`/jobs` 或归档维护来迁就这个页面。统一
原操作记录页、独立目录现场页应共用已有模型，提供直接进入受限恢复的路径；普通
列表不可用时仍能查询绑定的原结果、当前现场并显式确认恢复。原恢复的“打开”
目前会回到上述备份首页，这条转场也须调整并通过真实 HTTP 点击验证。不能仅证明
manager 能调用 POST，便算 APP 重开后的完整恢复可用。

### 租约、登记与首次移动

`_recorded_restore_action` 和 `_recorded_maintenance_action` 目前先登记独立请求，
再由执行器取得恢复进程租约。加入受限授权时须调整这一顺序：先取得该恢复租约与
独占 data 租约，再重新验证授权、事务和确认版本，最后登记和执行。现有执行器
也会取同一进程租约，实施时复用同一已持有租约，禁止外层持锁后让内层重复取锁。
普通请求的既有锁序与兼容协议另做回归；授权失败、owner 活跃或身份变化均不得
新增独立请求、移动目录或执行结束操作。

受限请求持有恢复进程和独占目录租约直到请求结束，三个执行器复用该租约；GET
不写 owner 元数据，不将自身租约误报成仍活跃的原作业。请求内部的普通业务读写
仍被显式拒绝，不能因持独占租约自动获得配置或会话访问权。独立回执登记可能
等待其他进程，因此还须在登记锁内及发布 prepared 回执前重新核对授权和版本，
覆盖等待期间过期或对象变化。受限 POST 要求独立回执协议，不能退到无记录旧写入。

提交前签发的具体挂接点是 `backup_commit._commit`：完整 prepared journal 发布
之后、第一条 `_rename` 之前。身份快照在已验证 HTTP 请求结束前捕获，worker 不
持有 Cookie 原文；在这个挂接点重新读取仍处于原位的会话/配置校验其有效性，并
原子发布绑定完整事务身份的授权。授权校验或发布失败应走原有事务失败/恢复路径，
证明原目录未移动。不能在 worker 只持 app context 时重新从 `request` 读取身份。

回滚后先恢复普通认证。journal 结束或普通认证已可用时，不借旧授权延长已撤销
会话；若恢复后的凭据不同，APP 要重新登录，手机原请求索引保留。授权过期、缺失、
损坏或旧事务没有授权时保持拒绝，不能从现场补签。既有服务启动回滚仍可用，但
必须在 APP 中明确表示当前会话无法完成现场处理，不能显示完成或循环重试。

## 实施与退出证据

1. 后端先实现独立授权存储和提交前签发：覆盖严格 schema、摘要/签名域、容量、
   过期、同 ID 竞争、文件替换、发布失败及首次 rename 前后的崩溃点。
2. 接入受限请求上下文与准确端点白名单。使用真实 Cookie/CSRF、无环境 Token、
   实际 data rename，证明不用配置/session 旁路也能核对原结果和显式回滚。
   同时保留普通任务/配置/登录写入被阻断及零额外预留/零额外效果的断言。
3. 对会话撤销/过期/二次验证、缺失或错误 CSRF、其他 Cookie、其他恢复/安装、
   journal 损坏/替换、活动 owner、迟到请求、完成后旧授权和混合新旧协议回归。
   已受理原结果不得因回滚、重复 GET、worker 退出或随后现场变化而改写。
4. APP 从安全保存的会话与五字段索引重建，真实点击管理/恢复，明确查询原结果和
   当前现场，再确认恢复；覆盖本机/远程共用路径及页面/会话/前后台变化。新能力
   缺失时明确展示限制，不读旁路、不自动重发、不冒充 data 场景已可用。
5. 新增 data HTTP 夹具的正常、丢响应、效果后原结果保存失败、孤立坏回执与旧版
   路径；Linux/Windows 完整后端、APP 全测试/确切 SHA 配对/APK、浅深窄宽大字
   画面实际审阅通过后再关闭 R3 的 data 认证限制。此文档本身不构成完成证据。

## APP 接续实码位置

- `PanelActionRecoveryManager.query` 目前先调用 `fetchInstallationIdentity()`，
  故仅有 Cookie 和手机索引时仍会在读取原结果前被阻断。为恢复/现场维护记录新增
  明确受限查询路径：先验证原结果协议与原请求 ID、取得目标，再带目标查询安装
  身份并核对索引。不得给其他类型恢复记录套用这种顺序。
- `PanelApiClient.getJson`、`_sendJson` 和安装身份读取需要逐请求的可选恢复 ID；
  仅传给明确恢复请求，验证 32 位 ID，并继续使用原 Cookie/CSRF、会话 generation、
  安装绑定和迟到响应检查。禁止通过 API 客户端的全局可变目标影响其他页面。
- 复用 `PanelBackupOriginalView.restore` 的原结果/明确当前查询与已有目录现场
  模型；新增独立恢复页面，不调用 `PanelBackupView._load` 的普通文件/作业列表。
  `PanelActionRecoveryView` 的 restore/followup 两处 `onOpenRestore` 转场均需替换。
  followup 本身不属于受限查询白名单，正常认证不可用时明确保留未知状态。
- `PanelBackupRestoreActions.prepare` 和 `PanelBackupMaintenanceActions.prepare`
  严格检查完整静态协议动作集合；后端继续返回完整协议能力，权限由精确端点和
  绑定上下文限制。独立页面只呈现当前获准的查询、确认回滚或结束动作。
- `PanelTasksView` 的管理/原操作记录入口在普通任务 503 后仍须可达，真实 HTTP
  点击覆盖 APP 重建、原结果到当前现场转场、原回执缺失/损坏、过期/旧端限制、
  前后台/页面遮盖/会话更换、结果丢失以及禁止自动重发。保持 20 份旧配对基线，
  新增固定新端的 data 夹具，完整配对通过后才更新当前 pin 与 APP 版本证据。

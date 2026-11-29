# 代理跨 APP 进程恢复接续方案

第一批代理配置恢复已完整配对CI/APK通过；第二批检测恢复已实现候选，完整CI待核对。
仍属于M5，两个develop、M6全量视觉/矩阵及M7签名/升级/用户手动验收门槛
保持，单批不代表全量功能完成，不合并main、不正式发布。

## 第一批已验证开发配对

后端 `aaef4b09a4c79e84de717e0980909f20c6578716` / `20261129.12`（204）新增
`GET /api/proxy/action-requests/<request_id>`，kind为proxy_config，复用1MiB
有界读取、重复字段/链接/目录身份和安装身份保护，并提取原schema/HMAC验证供
旧新reader共享。仅有效原生签名回执可查新接口，无签名Web继续使用旧接口。
completed返回recorded/saved=true/单target succeeded，prepared/failed返回
unknown/saved=null/单target unknown。GET不读当前代理、不查任务引用、不探测、
不写回、不重POST，不返回名称、地址、凭据、版本指纹或签名。

APP `0.1.126+140`候选增加proxy_config五字段索引、派发前记录、原ID拒绝重POST、
严格DTO及原操作标签。ProxyManager.status有索引时查询新接口，损坏/身份歧义拒绝
回落；历史DTO显式historicalOnly，不推断current_matches或此后配置变化，不开放
原ID重试。统一记录页可查询原动作/结果并明确原回执不代表当前配置。

本机后端9项先Red（33失败子场景、1夹具错误、1平台跳过），修正Flask secret_key
描述符的测试patch后通过；产品按新端点实现，相关回归75通过/4平台跳过/262子用例，
发布说明2项通过。测试已接Linux/Windows storage_busy。原生回执schema、HMAC、
unsigned兼容、四动作、后续删目标、未知状态、无当前读取/探测/写回和故障均覆盖。

APP新增44项manager/DTO/索引及37项Widget（含32项四动作×浅深×四尺寸、双倍字）、
96帧截图输出及实际编辑入口失联恢复，均随完整1207项测试通过。本机格式及分析
通过；Termux不运行Flutter tester。真实HTTP action pair扩至14个业务POST，新增
四代理写入丢回复/删除目标/重建后查询，保留原十POST回归。独立本机四POST会话
重建已验证原结论、零重放、代理及回执字节不变；不能替代APP manager完整配对CI。

后端[Native 46266472630](https://github.com/liyw0205/fls/actions/runs/46266472630)
全部17 jobs成功；Linux专项316通过/526子用例，Windows专项312通过/4跳过/
526子用例，Linux主回归1253通过/1跳过/1222子用例（2项tar弃用警告）。三个打包
`46266472622`、`46266472640`、`46266472556`已成功，正式发布job跳过。

APP准确SHA为`953b89ab34e81847b3ee5c5c3c959e5e7026abe5`，版本`0.1.126+140`。
[Android 46266993549](https://github.com/liyw0205/fls-for-android/actions/runs/46266993549)
完整1207项测试、格式、分析、APK构建和上传成功，包括原1126项、全部81项新增、
实际编辑入口和14POST真实恢复配对；七组HTTP及旧版兼容回归继续通过。
工作流固定后端aaef4b0，旧版ec318d8不变。完整日志保存在本机
`.ai-memory/20261129/proxy-recovery-46266993549.log`及
`proxy-recovery-native-46266472630.log`，文档SHA不替代构建SHA。

## 开发APK与有限视觉审阅

- [APK artifact 15311729899](https://github.com/liyw0205/fls-for-android/actions/runs/46266993549/artifacts/15311729899)，
  到期`2026-12-13T13:32:44Z`。已下载、未安装，本机路径
  `.ai-memory/20261129/apk-953b89a/app-release.apk`，11,839,345 bytes。
  SHA-256 `95dcdbe438810163d947a6eb7ecaf81edeec55974183acca3f3d158c7b541330`。
- 包`top.fls.fls_for_android`，versionName0.1.126/versionCode140，min24/target35。
  apksigner验证v2签名通过，仍为Android Debug。公开证书SHA-256
  `c35a45da0d7f27ff81276c7e2d57aea1d984510606c1f0596bd7e9f1b07458a9`，
  与`.125`不同，不能承诺覆盖升级；未读取、生成或上传签名私钥。
- UI artifact `15312712551`到期`2026-12-13T13:27:37Z`，下载至
  `.ai-memory/20261129/ui-953b89a`。96帧尺寸及非空检查通过；实际审阅4张联系图
  （new-light320、edit-dark360、delete-dark900、toggle-light1280，共12帧）及2张
  原图（new-light320-complete、delete-dark900-remove）。所审原ID换行、未知与
  最终结论、历史提示和移除确认可读，未见文字重叠或操作遮挡。仅有限审阅，不是
  全APP视觉或用户设备验收，不做ADB。

第一批已完成配对自动化，接续第二批检测恢复和其余M5/M6/M7。不得重复实现配置恢复，
不得把本批成功当作全量目标完成或合并发布依据。

## 实施前实码核对

- `fls_manager/proxy_actions.py:mutate_proxy`支持new/edit/toggle/delete，回执位于
  `data/proxy_requests/<request_id>.json`。scope包含动作与目标ID，new目标由原ID
  确定性生成；原生回执有intent_kind/input_version/signature，必须保留HMAC验证。
- `read_proxy_receipt`目前直接read_text/json.loads，再验证字段和签名；不能因需要
  有界读取而略过签名或复用未校验内容。原生与旧Web无签名回执需明确区分。
- `routes/proxy/native.py:native_proxy_request`还读取当前代理并比较before/after，
  current_matches及retry_allowed描述当前状态，不能充当原持久操作结论。
- `PanelProxyManager.submit/status`和`PanelProxyView`只保存会话内原ID；编辑页
  使用retryAllowed/confirmRequired恢复重试，统一索引尚未覆盖代理POST。
- 检测是另一类副作用：`proxy_checks.start_check`持久回执后启动线程，新检测与
  retry都使用新request_id。`get_check`读取当前代理，`_public`还依据进程内ACTIVE
  将queued/running转换为unknown，因此不能把该显示状态解释为确定未探测。

## 第一批：代理配置原回执

1. 先补失败测试，再增加仅凭原request_id读取的只读契约。复用有界/无链接/重复
   字段/目录身份保护，保留原生签名校验与scope/确定性new目标规则；旧接口不改。
2. completed才确认原保存完成；prepared/failed保持未知，不读取当前代理推断
   成功或失败，不调用mutate、不检查任务引用、不触发网络探测、不写回。
3. 白名单仅返回原ID、类别、动作、必要目标ID及确定保存结果；不返回名称、Host、
   URL、用户名/密码、before/after/input_version/intent/signature、路径或异常。
   缺失/损坏/身份变化均不授权重复提交。端点及DTO在实作时确定。
4. APP增加派发前五字段索引与原操作标签；status有索引时查原持久回执，禁用原ID
   的重POST。当前配置核对和显式新操作独立，不能用恢复DTO伪造current_matches。
5. 真实HTTP覆盖创建/编辑/启停/删除、丢回复后后续改变或删除目标、重建客户端查询
   原ID；校验POST次数、回执及代理字节不变、手机不存代理信息。配置测试零网络。
6. Linux/Windows覆盖签名损坏、缺字段/重复/超限/链接、401/安装更换/恢复占用及
   旧Web兼容；APP覆盖存储失败、重复ID、后台派发、旧200/401、窄屏大字和移除确认。

## 第二批：检测与显式重新检测

本批候选后端 `254a57c9bfdc0783579f7f999a666a508db166e1` / `20261129.13`（205），
APP `0.1.127+141`：新增 `GET /api/proxy/check-requests/<request_id>`，kind为proxy_check。
直接读取64KiB有界字节、无重复字段/链接且原生签名有效的原回执；不依赖当前代理、
历史索引或ACTIVE，不写回、不探测、不新建attempt。旧详情/历史/重试契约继续兼容。
输出check_kind/source/status/error_code/retry_of/completed/total及带序号的必要观测，
不含saved、地址、名称、草稿、凭据或版本指纹。queued/running/unknown保持unknown；
终态保留原检测结论，start_failed与已运行网络失败分开。签名或内部结论矛盾返回503。

APP在start/retry及批量每个新ID派发前写入五字段索引；同ID禁止重POST。原操作页
展示历史分项及未知结果，不伪造当前配置或重试权限；显式重检仍读取当前代理并确认，
新attempt单独记录。批量后台停止后续派发、未发项显示未提交；旧200/401按生命周期
代次丢弃。手机索引不保存检测目标或草稿，旧版不支持的恢复查询不回落推断。

后端扩展回归131项、233子用例通过，3项平台跳过；增加自引用retry校验后定向36项、
75子用例通过，2项平台跳过。首次Red暴露新端点尚不存在；首轮测试导入helper类造成
旧类被额外收集，已改模块导入，未删业务断言。APP格式与静态分析通过，Termux不运行
Flutter tester。新增实际HTTP恢复覆盖已保存代理、未保存草稿及显式新attempt，旧14POST
扩至17POST，使用隔离probe夹具，不访问真实代理。完整Actions/APK及视觉审阅待验证。

以下为实施前边界记录，已经实现部分以本批候选及后续CI结果为准。

单独核对proxy_checks的签名、容量、历史保留、跨worker活动状态和当前代理依赖，
先确定request-only结果白名单，再记录start/retry的新请求ID。草稿凭据/目标地址
不写手机索引；失联后只查询，不重启探测，旧记录和新attempt分开显示。实际探测
测试仅用隔离本机夹具，不对真实代理发探测。不得把第一批配置恢复计为检测恢复。

第一批CI等待期间已核对的接续边界（仍为规划，未实现）：

- start/retry的check ID等于新request ID，签名回执在`data/proxy_checks`，历史索引
  仅留200项、原回执上限10000项。不能依赖历史分页找回丢回复请求，须直接查原ID；
  不因历史未列出就允许重启检测。批量检测逐个记录新ID，已发项和未发项须区分。
- `_read`当前做64KiB字符读取及基础schema/HMAC，尚未检查重复字段和链接；新
  request-only读取需保留签名并增加有界字节/链接/目录身份保护。新端点不调用
  `_proxies`、`get_check`、`_public`、历史索引或ACTIVE，不依据worker内存判断未执行。
- 回执含proxy_name、proxy_id、version、targets及item.target；恢复手机索引仍只
  存五字段，恢复DTO也不返回目标地址、草稿、凭据、指纹或原始异常。检测类别、原
  整体结论和分项必要状态需先定义严格字段及矛盾拒绝规则，不用配置saved表示探测成功。
- queued/running在只读历史查询中保持结果未知，已持久的分项结论可如实展示；
  succeeded/partial/failed仅说明原检测观测，不代表当前代理质量或是否可再次启动。
  特别区分start_failed与已开始后的网络失败，GET不重新探测或修复作业。
- 重新检测回到现有明确确认流程，读取当前代理/版本、使用新request ID并独立记录；
  draft须重新提供草稿，原恢复页不能恢复或重放草稿。旧UI详情/历史契约继续兼容，
  不能用只读DTO伪造proxy_exists/current_matches/retry_allowed。
- 配对验证需覆盖已保存代理、无保存草稿、显式新attempt与丢回复，查询前后移除目标、
  清空进程内ACTIVE和重建APP；断言launch/POST不增加、原回执不变、手机仅五字段。
  后端probe固定隔离fixture，不进行真实外部代理测试或通知发送。

每批递增版本、仅推develop，固定确切双方SHA完成完整CI/APK及有限视觉审阅。
用户手动验收单列，不做ADB；两子批完成仍不代表全域M5或最终可合并发布。

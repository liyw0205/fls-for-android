# 应用配置跨 APP 进程恢复

本批M5候选已完整配对通过：FLS `c7f705e593c18c021fc03c506ae84788f05c3960` /
`20261129.11`（203），APP `822528a0759771f095b88f0c81170e67fea76088` /
`0.1.125+139`。Native `46262206632`全部17 jobs及三个打包成功；Android
`46263461892`完整1126项测试、格式、分析、APK构建和上传成功。首轮
`a00cd92`/`46262444125`的1122通过/4失败及测试修正保留如下。两仓保持develop，
本批不关闭全域M5、M6、M7签名、覆盖升级及用户手动验收门槛。

## 已实现原回执契约

新增`GET /api/config/action-requests/<save|apply>/<request_id>`，复用
`action_receipts`有界读取、重复字段拒绝、软硬链接/目录身份及安装身份门禁。
成功响应`ok=true`及`receipt`，只含request_id、kind（config_save/config_apply）、
state、saved、apply_status、reauth_required和空results。GET不读取当前配置、
不调用旧恢复推断、不保存、不执行日志清理/调度重载、不修复或清理回执。

| 原持久记录 | saved | apply_status | state |
| --- | --- | --- | --- |
| save completed，应用succeeded/failed | true | 原应用结论 | recorded |
| save completed，应用pending/unknown/null | true | unknown | unknown |
| save prepared/failed/unknown，即使内部saved是推断的true/false | null | unknown | unknown |
| apply completed，应用succeeded/failed | true（此前已保存） | 原应用结论 | recorded |
| apply prepared/failed/unknown，或completed但应用未确认 | true（此前已保存） | unknown | unknown |

`reauth_required`仅描述原提交涉及认证变更，不证明当前会话失效。实际401要求新登录；
新登录后仍可查原ID，不能因旧回执标记再次退出新会话。类别不匹配、损坏/重复字段/
超限/链接返回503，缺失404，非法类别/ID或查询参数400；均不授权重POST。

APP已增加config_save/config_apply五字段v1索引和两POST派发前记录，复用存储失败
零POST、已记录ID不派发、后台/恢复/关闭代次与安装身份校验。记录页分别显示保存
和应用，独立apply不显示“本次保存完成”。配置页status在有索引时走新接口，返回
空revision；它不能当作当前配置版本再次提交，须刷新当前配置并显式确认新应用。
手机不存配置键值、Token/TOTP、脚本源、草稿或revision。旧后端保持兼容降级。

## 当前验证证据

- 新后端10项测试先执行9项，取得28个失败子场景/1项平台跳过（端点尚不存在）；
  实现后相关64项执行通过、4项Termux硬链接跳过，最后补充的部分应用失败与非法
  ID两项单独通过，发布说明2项通过。测试接入Linux/Windows的storage_busy job。
- APP新增24项manager/DTO/索引/状态/派发竞态和24项Widget/布局/旧回包测试；
  四尺寸、双倍文字、浅深色共48帧截图。修正后完整1126项测试全部通过，包含
  原有1078项和全部48项新增场景。本机格式/分析通过；Termux不运行Flutter tester，
  完整Widget及Dart真实HTTP配对由上述Actions验证。
- 真实HTTP配对固定新后端，扩展既有action fixture：首次保存丢回复、随后改同一
  配置、替换Token丢回复、旧会话401、新认证登录、独立apply丢回复，重建API/索引
  后只查原ID。保留既有任务/合集/任务配置/变量流程，业务POST恰好10次的断言通过，
  查询后配置、变量及原回执字节不变，手机索引仅含原五字段。
- 本机独立HTTP验证上述配置四POST、旧401/新登录、重建会话查询四回执、配置及
  回执字节不变已通过；不替代APP实际manager/完整CI。夹具只使用临时目录和测试
  凭据，不操作稳定服务、不发送通知、不做ADB、不读取或生成签名私钥。

Android [46263461892](https://github.com/liyw0205/fls-for-android/actions/runs/46263461892)
终态成功；完整日志保留在`.ai-memory/20261129/config-recovery-46263461892.log`。

后端Native [46262206632](https://github.com/liyw0205/fls/actions/runs/46262206632)
已全部17 jobs成功，含Linux专项307项/486子用例、Windows专项304项通过/3项跳过/
486子用例，Linux主回归1253项通过/1项跳过/1222子用例；Module `46262206607`、
Desktop `46262206610`、EXE `46262206582`成功。首轮UI artifact `15310828113`
到期`2026-12-13T12:34:33Z`，已下载；48帧尺寸/非空检查通过。实际审阅3张联系图
（保存320浅色、应用900深色/1280浅色，共9帧）及2张原图（保存320浅色查询后、
应用900深色移除）。所审页原ID换行、保存/应用语义及移除正文/操作可读；这是有限
审阅，不是全APP视觉或设备验收。最终新产物核验见下节。

首轮APP失败仅为四个新增后台迟到响应测试，实际HTTP配对及其他44个新增场景通过。
失败栈指向Flutter `app_lifecycle_listener.dart:225`：测试从paused直接转resumed，
非法生命周期序列被框架断言捕获；不是配置回执或产品业务失败。修正测试事件为
inactive→hidden→paused→hidden→inactive→resumed，保留旧200/401不更新页面/
不退出新会话、原索引不丢失、零重POST和恢复不额外查询断言；不改产品/API/超时。
失败完整日志保留在`.ai-memory/20261129/config-recovery-46262444125.log`。

## 最终开发产物

- APP准确构建SHA为`822528a0759771f095b88f0c81170e67fea76088`，工作流固定后端
  `c7f705e593c18c021fc03c506ae84788f05c3960`；七组HTTP配对与旧兼容基线继续通过。
  文档提交不替代APK的构建SHA。
- [APK artifact 15311347888](https://github.com/liyw0205/fls-for-android/actions/runs/46263461892/artifacts/15311347888)
  到期`2026-12-13T12:51:39Z`，已下载、未安装：
  `.ai-memory/20261129/apk-822528a/app-release.apk`，11,837,609 bytes。
  SHA-256为`bd87cb2fe14fc19d1e1581640e39784988892c8d3b69b806d9cb733bc4762cec`。
- 包`top.fls.fls_for_android`、versionName `0.1.125`、versionCode139、min24/target35。
  `apksigner verify`通过，v2签名；公开证书SHA-256
  `88a1fedf1af5cb9bf9442a014bcaa87e431294ed86a887ea438990a89a13e14b`，仍为
  Android Debug，与`.124`不同，不能承诺覆盖升级。未读取、生成或上传私钥，
  未做ADB或设备安装；固定签名和升级验收仍归M7。
- 最终UI artifact `15310873158`到期`2026-12-13T12:46:30Z`，已下载至
  `.ai-memory/20261129/ui-822528a`。48帧尺寸/非空检查通过，实际审阅与首轮同名
  的3张联系图（9帧）和2张原图。所审页面原ID、保存/应用区别、未知结论和移除确认
  可读，未见文字重叠或操作被遮挡；这仅为有限审阅，不是全APP或真机验收。

接续[代理恢复规格](PANEL-PROXY-RECOVERY-PLAN.md)：配置子批已由`.12`/`.126`
完整配对1207项/APK及Native17 jobs通过，检测恢复仍未实现。继续其他域恢复、
全量视觉/矩阵复核与M7；本批成功不代表可以合并发布。

## 实施前核对

以下为实施前基线；本批新增统一索引与只读端点见文首，旧端点行为保持兼容。

- FLS `fls_manager/routes/config/native.py`将save/apply回执保存在
  `paths.CONFIG_REQUESTS_DIR`，实际为`data/config_requests`。
- `_read_receipt`目前直接read_text/json.loads；`native_config_request`调用
  `_resolve_prepared_save`，后者会读取当前配置并按target/input revision推断结果。
  旧GET不可直接当作只读原持久结论，现有Web及旧客户端行为继续兼容。
- 保存先写prepared，确定写入后记录completed/saved=true，随后执行应用并记录
  apply_status。认证变更会清除原生会话；丢回复后必须使用新认证重新登录再查询。
- 独立apply的prepared已带saved=true，表示此前配置存在，并不证明本次应用完成；
  应用过程也可能部分执行日志清理或调度器重载，未知状态不得自动重POST。
- APP `PanelConfigManager.save/apply/status`均已有当前会话接口；统一手机索引
  尚未记录`POST /api/config/settings`及`POST /api/config/apply`。

## 后端验收要求

1. 先写失败测试，增加按原request ID和操作类型读取的request-only契约，复用
   已有有界/no-link/重复字段检查及安装身份门禁。现已实现的端点见文首，
   不调用_resolve_prepared_save/_config_snapshot。
2. 响应只返回request ID、save/apply类别、原保存结论、原应用结论及必要的重新
   认证标记。保存与应用分别表达；completed也不能将apply pending/unknown
   变成成功。prepared/failed/unknown不根据当前配置推断确定保存结果。
3. 不返回配置项、Token、TOTP、脚本源、revision/fingerprint、路径或原异常。
   缺失/损坏不授权重试；GET不初始化回执/身份、不清理日志或重载调度器。
4. Linux/Windows覆盖已完成/中间/缺失/损坏/链接/超限、401/身份更换/恢复占用、
   后续再次改配置、应用部分完成和原字节不变；旧GET行为回归继续执行。

## APP 验收与退出

- 在现有五字段v1索引增加明确save/apply类别。派发前记录并继承存储失败零POST、
  重复原ID不派发、后台/关闭/切面板代次及安装身份校验；不保存草稿、配置键值、
  凭据或版本指纹。旧后端明确降级，不把缺失回执当成未执行。
- 管理页原操作记录分别展示保存和应用。重新认证后仍能查询原ID；独立应用必须
  回到当前配置核对并明确提交新请求，恢复查询本身不触发应用。原始回执不是当前
  配置或当前应用状态，页面内原请求查询也须使用已持久的类别/身份。
- 增加manager/DTO/存储/生命周期/401/旧回包、窄屏大字和移除确认回归。真实HTTP
  配对执行保存丢回复、后续配置变化、重建客户端后原结论不变；另测认证失效后
  新登录及独立应用丢回复。验证POST次数、配置/回执字节和手机仅五字段。
- 双方完整CI及确切开发APK通过后记录SHA和边界；用户手动验收单列，不做ADB。
  此域完成仍不是全域M5或全量APP完成。

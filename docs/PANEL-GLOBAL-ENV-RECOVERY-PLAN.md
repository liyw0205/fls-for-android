# 全局变量跨 APP 进程恢复

本批已实现并推送develop候选：FLS `081ac8d` / `20261129.10`（202），APP
`f1b0fda` / `0.1.124+138`（测试夹具修正，产品实现为`117ebaa`）。本机后端
47项定向回归通过、3项平台跳过；完整[Native 46258442591](https://github.com/liyw0205/fls/actions/runs/46258442591)
全17 jobs及三打包成功，[Android 46259352659](https://github.com/liyw0205/fls-for-android/actions/runs/46259352659)
通过1078项测试、格式、分析、APK构建和上传。本批自动化配对通过，不能替代全量
功能矩阵及手动验收。两仓不合并main，
不改变稳定面板或正式更新渠道；手动验收仍待用户完成。

## 当前证据

- APP `PanelActionRecord.kinds`已增加global_env，`PanelApiClient._actionKind`
  在`POST /api/env/mutate`派发前保存索引；已有索引的`PanelGlobalEnvManager.status`
  使用只读原回执，原ID禁止重新POST。无索引的旧会话保留旧接口兼容。
- FLS `fls_manager/routes/env/native.py:native_env_request`读取回执后还调用
  `load_global_env`、`env_version`，根据当前值与before/after推断saved。该查询
  仍依赖当前数据，后续操作可能再次改变相同变量，不能直接用它证明原请求的确定结论。
- 旧GET及Web行为保持兼容。新增恢复查询须只读原持久回执，不能读取当前变量
  推断历史保存、调用原mutate、重放导入或进行任何自动修复。

## 已实现契约

`GET /api/env/action-requests/<request_id>`复用`action_receipts`的有界、安全文件
读取及`X-FLS-Installation`保护。成功响应`ok=true`和`receipt`，仅含request_id、
kind=global_env、action、state、saved、results、changed_count、skipped_count。
这是整个变量操作的回执，results为空，不创造变量目标ID。

- completed回执：state=recorded、saved=true，返回原完成计数。
- prepared/failed回执：state=unknown、saved=null，两个计数为null，不以计划计数
  代替已完成数量。不读取或比较当前变量，即使当前值恰好等于after也保持未知。
- 缺失404/action_receipt_missing，损坏、超限或链接503/action_receipt_unavailable；
  读取不写回，不创建回执。身份更换409，恢复占用503及Retry-After沿用公共门禁。
- APP五字段v1索引保留500条/256KiB上限；同ID只发送一次，存储失败零POST，
  后台/恢复/关闭期间等待中的派发失效。列表区分变量操作和动作，确定完成才显示计数。

## 本批验证进度

后端先新增测试，首轮共22个失败子场景，包括新端点404和一处夹具注册顺序错误；
实现后修正该夹具顺序，最终`python -m unittest tests.test_native_env_receipts
tests.test_native_action_receipts tests.test_native_env_api tests.test_global_env_recovery
tests.test_native_installation_identity -q`执行47项通过、3项因Termux缺少hardlink能力
跳过；最终Linux专项297项/449子用例，Windows专项295项/449子用例及2项平台跳过
均通过；Linux长回归1253项/1222子用例及1项平台跳过通过，Native全17 jobs成功。
新文件覆盖五类操作及后续改值、原字节不变、拒绝当前值读取/
mutate、prepared/failed、缺失/重复字段/损坏/超限/链接、身份更换及恢复占用。

APP新增15项manager/索引/DTO/状态/派发竞态回归与12项Widget/布局回归，使用
真实主题、CJK字体、双倍字号、四种尺寸和浅深色；最终全套1078项全部通过。
真实HTTP夹具增加同一变量连续两次实际变更，首回复丢失后重建APP索引并查询
原回执，核对业务POST恰为6次、原回执/当前变量字节不变与手机无敏感内容。所有
HTTP配对固定同一后端081ac8d，旧兼容基线ec318d8保留。格式/分析本机通过。

首轮Android `46258733631`终态failure：1077项通过、1项真实HTTP配对失败，
无APK。27项新单测/Widget均通过。已在本机复现首变量POST返回500：夹具在
after_request读取`request.json`，但native_env_mutate已消费request.stream，
导致BadRequest并在finalize时变成500。`f1b0fda`仅将夹具改读响应request_id，
不修改后端或APP产品逻辑。修正后本机独立HTTP复验首变更503/次变更200、两次
业务POST、两份completed原回执和查询前后变量/回执字节不变，夹具正常退出；
新完整CI已通过，原失败测试和六POST断言均保留。

## 开发产物与审阅

- APP准确构建SHA为`f1b0fda1eac7c333f6df5e222aa404b60c30cb2c`，后端固定
  `081ac8d3332a0b850127550c0c12d1110599575e`；文档提交不改变这对验证提交。
- [APK artifact 15309806426](https://github.com/liyw0205/fls-for-android/actions/runs/46259352659/artifacts/15309806426)
  到期`2026-12-13T12:01:38Z`，已下载、未安装，位于
  `.ai-memory/20261129/apk-f1b0fda/app-release.apk`，11,835,257 bytes。
  SHA-256 `d61037b9010272d8719ad7cb8af1dfb5a1ec2305320a4934f22c38d60eb56378`。
- 包`top.fls.fls_for_android`、versionName `0.1.124`、versionCode138、min24/target35。
  apksigner36验证v2成功，公开证书SHA-256
  `a65be5a43492133b52ccf7b68ebcc7e4eb1d1359a57413b824d387d34f7a5ab5`，仍为
  Android Debug，与`.123`不同，不能承诺覆盖升级；固定签名和升级仍归M7。
  未读取、生成或上传私钥，未做ADB或设备安装。
- UI artifact `15309498383`到期`2026-12-13T11:57:30Z`，已下载至
  `.ai-memory/20261129/ui-f1b0fda`。本域16帧全部完成尺寸/非空检查，并审阅16帧
  缩略联系图及3张原图（320浅色完成、360浅色移除、900深色移除）。请求ID完整换行，
  原结论/数量和确认正文可读；这不是所有业务页或真机的完整视觉验收。

本批产品、配对和工作流验证已完成；[应用配置恢复](PANEL-CONFIG-RECOVERY-PLAN.md)
的`.11`/`.125`也已完整配对通过，Android `46263461892`完整1126项/APK成功，
Native `46262206632`全17 jobs及三打包成功。准确产物见配置恢复规格。
接续[代理恢复方案](PANEL-PROXY-RECOVERY-PLAN.md)尚未实现；M5其他域、M6全量视觉/
矩阵复核、M7最终签名及用户手动验收仍开放。

## 后端批次

1. 已核对`fls_manager/global_env.py:mutate_global_env`、实际回执格式、存储保护和
   安装身份门禁；新增request-only端点和白名单DTO，契约以上述实现为准。
2. 确定completed回执才报告原保存结论。prepared、failed、不完整或无法确认的
   记录保持unknown；缺失回执单独表达missing，不授权再次提交。
3. 响应只含原request ID、操作类别、可靠状态及非敏感计数，不返回变量名/值、
   全文、任务源、before/after指纹、异常或服务器路径。读取限制、重复字段、链接、
   损坏记录与存储占用按既有原操作恢复模式处理，GET不创建身份或回执。
4. Linux/Windows测试覆盖回执存在/缺失/中间态/损坏、身份变化、401/409/503、
   后续变量再次变化及读取前后逐字节不变。用spy证明不读取当前变量、不调用mutate。

## APP 批次

1. 复用五字段v1索引，增加明确类别及`/api/env/mutate`派发前记录；不保存
   草稿、变量名/值、全文、源任务ID或版本指纹。新建/编辑/删除/替换/导入共用入口。
2. 复用安装身份与派发代次保护。存储失败零POST、已记录ID不再次POST；后台、
   关闭和换面板期间等待中的派发失效，记录继续保留用于查询。
3. 管理页“原操作记录”添加独立标签与只读结果展示；重建API/manager/store后
   可按原ID查询。未知、missing、损坏、过期和地址被新安装替换均不自动重放。
4. manager/widget测试保留零POST和不含敏感内容断言，验证完整ID、窄屏大字、
   401/旧回包隔离及移除手机记录的确认。HTTP fixture内部使用expectSync。

## 配对退出

以确切FLS提交启动隔离HTTP夹具，实际执行一条变量变更并丢失响应；随后再修改
同一变量，重建APP客户端和索引，查询原ID仍返回原持久结论。验证业务POST计数、
回执/变量文件字节不变、手机仅五字段、会话/安装身份边界。双方完整CI通过后记录
APP/FLS SHA及开发APK；用户手动验收单列，不做ADB。此域完成仍不代表全域M5完成。

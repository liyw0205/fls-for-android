# 代理跨 APP 进程恢复接续方案

第一批代理配置恢复已实现开发候选，完整配对CI/APK尚待验证；第二批检测恢复仍未
实现。仍属于M5，两个develop、M6全量视觉/矩阵及M7签名/升级/用户手动验收门槛
保持，单批不代表全量功能完成，不合并main、不正式发布。

## 第一批开发候选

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
96帧截图输出及实际编辑入口失联恢复；完整CI尚未执行，不计通过。本机格式及分析
通过；Termux不运行Flutter tester。真实HTTP action pair扩至14个业务POST，新增
四代理写入丢回复/删除目标/重建后查询，保留原十POST回归。独立本机四POST会话
重建已验证原结论、零重放、代理及回执字节不变；不能替代APP manager完整配对CI。

后端Native `46266472630`待完成，三个打包`46266472622`、`46266472640`、
`46266472556`已成功；APP精确提交和工作流待记录。最近完整成功配对仍为
`c7f705e` / `822528a`，不能将本候选当作已验证APK或正式发布。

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

单独核对proxy_checks的签名、容量、历史保留、跨worker活动状态和当前代理依赖，
先确定request-only结果白名单，再记录start/retry的新请求ID。草稿凭据/目标地址
不写手机索引；失联后只查询，不重启探测，旧记录和新attempt分开显示。实际探测
测试仅用隔离本机夹具，不对真实代理发探测。不得把第一批配置恢复计为检测恢复。

每批递增版本、仅推develop，固定确切双方SHA完成完整CI/APK及有限视觉审阅。
用户手动验收单列，不做ADB；两子批完成仍不代表全域M5或最终可合并发布。

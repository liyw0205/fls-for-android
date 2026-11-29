# 通知跨 APP 进程恢复

本文件是代理检测恢复之后的 M5 接续方案。配置原回执的前后端已实现并通过完整
配对 CI/APK；投递原请求持久恢复也已完成下述确切配对验证。既有通知渠道、发送确认、
历史与正文页面已经交付，见 [通知规格](PANEL-NOTIFY-PLAN.md)；不重复实现这些页面。
两个仓库仅开发 develop，不发送真实通知，不因本批完成合并 main 或正式发布。

## 投递恢复开发检查点

- FLS `047ece6fe184d4cb92c616fe8df306101dd50159` / `20261130.3`（208）已推 develop，
  新增 `GET /api/notify/delivery-action-requests/<id>`，kind `notify_delivery`。
  只返回原 action/state/delivery_id/attempt/status/code，不返回渠道、正文或当前历史。
  prepared/running 保持 unknown/interrupted，completed 可仍为 unknown；受理不代表已读。
- 提取原 `validate_delivery_receipt` 保留 HMAC/schema，独立 reader 使用 16KiB 上限、
  重复字段、软硬链接、目录/安装身份及 storage busy 保护；额外校验尝试身份、时间及
  状态/code 一致性，不改变旧 Web/原生查询语义。
- 新回归原结果在实现前返回 404；实现后五文件本机 52 项、207 子用例通过，3 项平台
  能力跳过。一次测试夹具在首次请求后才注册 before_request，被 Flask 拒绝；已将注册
  移到首次请求之前，保留身份和占用业务断言。
- APP `.130+144` 候选接入派发前五字段索引、严格独立 DTO、管理页/详情的原次尝试展示。
  有持久记录只读新回执，身份歧义、损坏或缺失拒绝回落当前历史；历史结论不解锁重发。
  列表、详情、测试发送处理后台/销毁/manager 替换的旧响应，短暂后台也使旧确认失效。
- 新独立 HTTP fixture 固定该后端 SHA，注入 sender，原测试 timeout 后显式 retry accepted。
  两次 POST 均丢回复，随后清历史、删渠道并禁止旧 live reader；本机实际 HTTP 已通过，
  两份原结论和原字节不变，恰好两次注入发送，fixture 正常退出。原配置配对仍要求零发送。
  APP 实际 manager/HTTP 配对也已由下述完整工作流通过，原配置 22POST 配对仍零发送。
- APP `191ad89b83fcc1d26c3aa976214c1629b62d9625` / `0.1.130+144` 的
  [Android 46295442053](https://github.com/liyw0205/fls-for-android/actions/runs/46295442053)
  完整成功：格式/分析、51 项代理门禁、87 项通知配置门禁、73 项投递恢复门禁、
  全部 1419 项测试、APK 构建/上传通过，正式发布跳过。投递新增 29 项 manager/DTO、
  44 项 Widget 和独立实际 HTTP；八组配对固定 `047ece6`，旧版固定 `ec318d8`。
- [Native 46293588853](https://github.com/liyw0205/fls/actions/runs/46293588853) 最终
  attempt2 全 17 jobs 成功；Linux storage-busy 346 项/647 子用例，Windows 339 项/
  7 跳过/647 子用例；主 Linux 1253 项/1 跳过/1222 子用例及两项既有 tar 警告。
  各组重叠不相加。Module `46293588848`、Desktop `46293588984`、EXE `46293588856`
  成功且正式 Release 跳过。
- 首轮 Native 的主 Linux 为 1252 通过/1 失败，既有 head-probe owner 用例 15 秒内
  未收到 OWNER_READY，未进入租约/清理断言；同 SHA 重跑完整通过。该用例本机定向通过，
  随后的整文件另一 owner 用例也曾出现同类就绪超时；临时 faulthandler 观察时整文件
  16 项/6 子用例通过，移除观察代码后两项 owner 回归通过。未调整超时、跳过或修改
  进程产品代码；就绪时序偶发性根因仍未证明，保留此可靠性风险，不宣称已修复。

## 投递批开发 APK 与界面

- [artifact 15324183170](https://github.com/liyw0205/fls-for-android/actions/runs/46295442053/artifacts/15324183170)，
  到期 `2026-12-13T18:41:17Z`，已下载、未安装：`.ai-memory/20261130/apk-191ad89/app-release.apk`。
  11,848,297 bytes，SHA-256 `22fa2b6fb22c3ca97a1953964c5539e1cad4cedbeab15eb07918ad039056c3e8`。
  包 `top.fls.fls_for_android`、`.130`/144、min24/target35；v2 签名验证成功，Android Debug
  公开证书 SHA-256 `3f2bf5439a98530fdf9ad3c3f98110aacf6ac89ff1d94fac066d0ee6e838024a`。
  与 `.129` 不同，不承诺覆盖安装；未访问签名私钥，M7 固定签名/升级验收仍开放。
- [UI artifact 15324595463](https://github.com/liyw0205/fls-for-android/actions/runs/46295442053/artifacts/15324595463)，
  到期 `2026-12-13T18:36:01Z`。仅提取投递恢复 16 帧：records/detail、浅深色、
  320x640/360x640/900x360/1280x720、双倍字号。集合/尺寸/非空像素通过，生成八联系图；
  实际审阅 light320、dark360、light900、dark900、light1280 共十个独立画面，未见遮挡。
  横屏记录页为滚动到结论的位置；有限审阅不代表全量视觉及用户验收完成。

## 2026-11-30 后端检查点

- FLS `926ac5912328dac5cf702a3d35542f1b4183c3e1` / `20261130.1`（206）已推送
  `develop`。新增 `GET /api/notify/action-requests/<request_id>`，kind 为
  `notify_config`；只返回原 action、state、saved 和 results。default 的 results
  为空，其他动作返回一个原目标 ID。completed 才确认保存，prepared/failed 保持未知。
- 提取 `validate_notify_receipt`，原 reader 与新安全 reader 共用原 schema/HMAC
  校验；新端点复用 1 MiB 上限、重复字段、文件/目录及安装身份和恢复占用保护。
  不读取当前通知配置、任务引用或旧查询，不变更配置或发送通知；旧 Web/查询保持兼容。
- 新测试的 Red 阶段五动作均因接口不存在返回 404。实现后通知相关五文件本机
  63 项测试、124 个子用例通过；本机不提供硬链接，1 项跳过，双平台门禁继续覆盖。
  跨类别安全回执/fixture 七文件扩展回归另有 49 项测试、187 个子用例通过，
  6 项硬链接用例因本机能力跳过；两组测试有重叠，不将通过数量相加。
- Native [46284669207](https://github.com/liyw0205/fls/actions/runs/46284669207)
  全 17 jobs 成功。Linux storage-busy 335 项/607 子用例，Windows 329 项/6 跳过/
  607 子用例；主 Linux 回归 1253 项/1 跳过/1222 子用例。各组有重叠不相加。
  Module `46284669183`、Desktop `46284669153`、EXE `46284669147` 成功，
  正式 Release 步骤均跳过。
- APP 实现 `7e8e080` / `0.1.128+142` 的首轮 Android `46287003912` 在分析阶段
  因新增 editor 测试三处缺少代码块而失败，尚未运行测试、没有 APK。`c972104` 补齐
  代码块，格式后全仓 `dart analyze --fatal-infos` 明确无问题；修正提交
  `c972104668d698abeba45c1de38efbfab980ac8c` 的
  [Android 46287255378](https://github.com/liyw0205/fls-for-android/actions/runs/46287255378)
  已通过格式/分析及代理门禁，但通知门禁为 85 通过/2 失败、没有 APK。两项为
  list-manager 更换后新列表 HTTP 尚未完成时直接 pumpAndSettle 超时；测试补充等待
  替代连接的 Alpha 行实际渲染，再检查旧 200/401 和原索引，保留所有业务断言。
  修正提交 `e1dda9cdca111d8dd16043f13068309c211302d4` 的
  [Android 46287564613](https://github.com/liyw0205/fls-for-android/actions/runs/46287564613)
  已通过格式/分析、51 项代理门禁及本批全部 87 项通知门禁；完整测试最终为
  1344 通过/1 失败，没有 APK。唯一失败是实际 action HTTP 配对的通知列表 503。
  隔离 HTTP 可在首次读取时复现；`notification_config` 已校验缺省列表为空，却未
  将缺省字段放入返回对象，导致列表/默认选择 KeyError。不能通过预填 fixture 或先
  打开 Web 通知页掩盖首次使用缺陷。
- FLS `0b57b31228a93289934c389803f9a1ab7f157f52` / `20261130.2`（207）在
  内存返回已校验的缺省空列表，不写回配置、不发送通知，显式损坏仍拒绝读取。
  新增首次使用、部分缺省和首次创建回归，修复前失败；相关六文件本机 65 项/
  124 子用例通过、1 项硬链接能力跳过，原配置字节及零保存/发送断言保留。
  [Native 46288787295](https://github.com/liyw0205/fls/actions/runs/46288787295)
  全 17 jobs 成功；Module `46288787303`、Desktop `46288787289`、EXE `46288787248`
  成功，正式 Release 均跳过。Linux storage-busy 337 项/610 子用例，Windows
  331 项/6 跳过/610 子用例；Linux 主回归 1253 项/1 跳过/1222 子用例通过，
  2 项既有 tar 警告；各组重叠不相加。
  APP `877dc69b21c2ba98e5adb2ee79b620bda1fb337b` / `0.1.129+143` 的
  [Android 46288860868](https://github.com/liyw0205/fls-for-android/actions/runs/46288860868)
  已完整成功：格式/分析、51 项代理门禁、87 项通知门禁、全部 1345 项测试、
  arm64 APK 构建和上传均通过，正式发布跳过。七组真实 HTTP 同步新 SHA，
  旧版兼容仍固定 `ec318d8`；22 业务 POST 的实际 action HTTP 配对通过。
  本机 201 文件格式及完整分析通过；最新成功包为 `.129+143`。
- APP 增加五字段 `notify_config` 索引和严格白名单 DTO；有记录时只查询新原回执，
  不伪造当前匹配或重试权限。默认选择无目标，保存历史与当前列表分开；重复 ID、
  索引损坏、身份变化、后台或存储失败均阻止延迟派发。恢复页及通知页拒收后台、
  销毁或 manager 更换后的旧 200/401。新增 54 项 manager/DTO 和 33 项 Widget 场景，
  配对扩至 22 次业务 POST，配置五动作均丢回复、后续删渠道/默认改变后重建查询，
  断言零发送及原回执字节不变；完整执行结果以上述 Android 工作流为准。
- 本机最终 201 文件格式和全仓分析通过，Python 隔离 HTTP fixture 启动/退出成功。
  Termux 不支持 Flutter tester，APP 测试以 Actions 为准。配置配对、APK 及
  本批有限截图核验已完成，接投递恢复，不重复既有通知页面。

## 开发 APK

- [artifact 15321177963](https://github.com/liyw0205/fls-for-android/actions/runs/46288860868/artifacts/15321177963)，
  到期 `2026-12-13T17:27:47Z`。本机 `.ai-memory/20261130/apk-877dc69/app-release.apk`，
  已下载、未安装，11,845,453 bytes；SHA-256
  `eb7ac8c2dc90b9d35e62918cbf51c78f5b7de086dd9f98c56709e0ae2b34d7a1`。
- `aapt` 确认包 `top.fls.fls_for_android`、`0.1.129`/143、minSdk24/target35。
  `apksigner verify` 成功、v2；公开证书为 Android Debug，SHA-256
  `4172d13e1463b6691d5b32b5701c1dae99105aa3956e8510e6d402f9c6fe9b42`。
  与 `.127` 证书不同，不承诺覆盖安装；M7 固定签名及升级保留数据验收仍开放，
  未读取、生成或上传签名密钥，不做 ADB。

## 本批界面证据

APP `877dc69` 的 [UI artifact 15321218862](https://github.com/liyw0205/fls-for-android/actions/runs/46288860868/artifacts/15321218862)
到期 `2026-12-13T17:23:56Z`。只提取通知恢复 32 帧：default/edit、浅深色、
320×640/360×640/900×360/1280×720、结果和移除确认，均为双倍字号；集合、
尺寸及非空像素基础检查通过，生成 16 张双帧联系图。

实际审阅 6 张联系图共 12 个独立画面：default-light-320、edit-dark-320、
default-dark-900、edit-light-360、default-dark-1280、edit-light-900；另复核
320 确认和 900 结果原图。选中画面未见文字与操作相互遮挡，默认选择无假目标，
未知和历史保存文案分开，移除确认说明保留后端记录。这只是本批有限审阅，
不证明全量页面、全部字号/设备或用户手动视觉验收已完成。

## 实码核对

- FLS `notify_native.read_receipt`读取`data/notify_requests/<request_id>.json`，原生
  配置回执有HMAC、scope、input_version；new目标由原ID确定性生成。支持new、edit、
  toggle、delete和default，default没有单个目标ID。旧读取尚无有界字节/重复字段/
  链接保护，新增查询必须保留原签名和scope校验。
- 旧`GET /api/notify/requests/<id>`还读取当前配置，用before/after推断saved和重试
  权限，不能作为仅凭原回执的历史恢复结果。原completed结论与当前匹配必须分开。
- `notify_deliveries._read`读取`data/native_notify_deliveries/<id>.json`，16KiB上限，
  已有原生HMAC、intent、claim、delivery_id、item_id、attempt；支持test/retry。
  目前未拒绝重复字段和链接，需要复用既有受保护读取并提取原校验，不能绕过HMAC。
- 旧`request_status/_public_receipt`还读取通知历史和ACTIVE，给出current_attempt/
  current_matches/history_available。跨重启查询应直接读取原ID，不能依赖当前渠道、
  历史留存或worker活动集合，更不能借GET重新claim或发送。
- 显式retry沿同一delivery_id递增attempt，新request_id有自己的原回执。与代理
  重新检测的新历史行不同，后续attempt不改变原请求结论。prepared/running未知；
  completed仍可能是unknown，不能将“有最终回执”等同“接收端已收到”。
- APP `PanelNotifyManager.submit/sendTest/retryDelivery`已统一经PanelApiClient派发；
  已接 `notify_config`，本次候选增加 `notify_delivery` 索引与独立历史 DTO；
  deliveryStatus 有记录只查原回执，无记录保留旧后端兼容。配置恢复不伪造 currentMatches 或重试权限。

## 第一批：配置原回执

1. 后端已先增加失败回归并实现独立 `GET /api/notify/action-requests/<id>` 和
   `notify_config` 类别，APP 配对已固定新 SHA，完整结果见上方。保留旧 Web 及旧原生契约；
   复用有界字节、重复字段、文件/目录身份、安装身份及 storage busy 保护，
   提取并保留原 schema/HMAC 校验，准确终态见上方检查点。
2. 后端已实现 completed 才确认原配置保存，prepared/failed 保持未知；不读当前配置或任务引用，
   不调用mutate/sender，不返回地址、接收端、凭据、before/after/intent/签名。
   default单独表达默认渠道选择保存，不为了复用单target DTO制造虚构目标ID。
3. APP在五种动作POST前写入同样五字段索引；重复ID、存储失败及代次变化阻止派发。
   配置页有持久记录时只读新回执，历史结果不解锁原ID重试。当前配置编辑和新的明确
   操作继续复用现有流程；手机不保存渠道名称、default_ids、表单值或凭据。
4. 验证配置后来变更/目标删除、默认选择改变、丢回复后重建客户端及原回执字节不变；
   配置操作零通知发送。双平台覆盖损坏、签名、链接、容量、401、身份更换和恢复占用。

## 第二批：投递原请求

1. 单独定义notify_delivery恢复DTO和只读原请求端点。仅返回原请求类型、必要
   delivery ID/attempt及原投递结论、白名单code；不读正文、当前渠道、历史或ACTIVE，
   不返回claim/intent、渠道凭据、URL、接收人或原始异常。
2. prepared/running无论worker是否存活都保持未知；completed按原status/code展示。
   succeeded仅证明上游已受理；failed仅表达能证明未启动的情形；网络等unknown保持
   “可能已发送”，不能变成“未发送”。验证状态/code矛盾时拒绝推断，不修复文件。
3. sendTest和retryDelivery在派发前记录新ID；重新登录/APP重建后查询原ID。新attempt
   仍需现有渠道选择、当前版本/expected_attempt、截断正文确认和发送确认，不从恢复
   索引恢复或重放正文。旧请求记录与后续attempt分别显示。
4. 配对使用注入sender和隔离数据，核对发送调用次数。覆盖丢回复、上游受理后落盘
   失败、线程启动失败、worker结束、历史清理/后续attempt、渠道删除及APP重建；
   GET不得发送、claim或写回。不得使用用户真实接收端做自动化验证。

## 退出条件

各批完成双方版本递增、确切提交配对、Linux/Windows及完整APP工作流、真实HTTP
零重放和窄屏/大字/浅深主题审阅。测试只覆盖注入sender，真实通知由用户在专用
接收端手动验收。随后继续文件/日志/备份/维护等域恢复和全量矩阵、视觉与M7；
配置及投递恢复已由本文件所列确切配对验证；真实面板手动验收和其他业务域、M6/M7
仍开放，不能据此认为整个 Goal 已完成。

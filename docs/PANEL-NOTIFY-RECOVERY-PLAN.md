# 通知跨 APP 进程恢复

本文件是代理检测恢复之后的 M5 接续方案，尚未实现。既有通知渠道、发送确认、
历史与正文页面已经交付，见 [通知规格](PANEL-NOTIFY-PLAN.md)；不重复实现这些页面。
两个仓库仅开发 develop，不发送真实通知，不因本批完成合并 main 或正式发布。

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
  当前PanelActionRecord索引未包含通知类别。status/deliveryStatus仍使用旧DTO，
  接入时须区分当前详情和历史结论，不能伪造currentMatches或重试权限。

## 第一批：配置原回执

1. 先增加失败回归，再实现独立request-only端点和notify_config类别；具体路径在
   实施时固定并更新配对测试，保留旧Web及旧原生契约。复用有界字节、重复字段、
   文件/目录身份、安装身份及storage busy保护，提取并保留原schema/HMAC校验。
2. completed才确认原配置保存，prepared/failed保持未知；不读当前配置或任务引用，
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
本方案不能作为通知恢复已实现或整个Goal完成的证据。

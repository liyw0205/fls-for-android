# 应用配置跨 APP 进程恢复

这是全局变量恢复批之后的M5接续方案，尚未实现。保持两仓develop；不以本方案
增加功能覆盖或关闭M7签名、覆盖升级及用户手动验收门槛。

## 已确认实码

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

## 后端交付

1. 先写失败测试，增加按原request ID和操作类型读取的request-only契约，复用
   已有有界/no-link/重复字段检查及安装身份门禁。端点名称在实作时确定，本文
   不宣称任何新API已存在。不调用_resolve_prepared_save/_config_snapshot。
2. 响应只返回request ID、save/apply类别、原保存结论、原应用结论及必要的重新
   认证标记。保存与应用分别表达；completed也不能将apply pending/unknown
   变成成功。prepared/failed/unknown不根据当前配置推断确定保存结果。
3. 不返回配置项、Token、TOTP、脚本源、revision/fingerprint、路径或原异常。
   缺失/损坏不授权重试；GET不初始化回执/身份、不清理日志或重载调度器。
4. Linux/Windows覆盖已完成/中间/缺失/损坏/链接/超限、401/身份更换/恢复占用、
   后续再次改配置、应用部分完成和原字节不变；旧GET行为回归继续执行。

## APP 交付与退出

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

# 配置页面生命周期接续

## 范围和判据

本批接续 M6 全量原生前端验收。两仓保持 develop，不操作稳定面板、真实配置或签名私钥，
不做 ADB。现有 `.177+191` / `1eba4ee` 仍是完整成功手测包；新增验证不提前计为修复。

实码显示配置页仅检查 mounted，没有前后台代次、manager 身份及可撤销 DialogRoute。
父层 PanelTasksView 已调用 setMutationDispatchEnabled；不能将独立页面没有父层的测试
误当成生产所有后台 POST 无保护。专项同时模拟父层门禁和合法生命周期转换。

假设 H1：后台或 manager 替换没有撤销旧同意，恢复前台仍能接受旧确认。
假设 H2：迟到配置或 TOTP 成功/401 只检查 mounted，可能污染新页面或注销新会话。
假设 H3：写请求已发送后离开页面，旧完成分支仍清除恢复标识或访问已销毁状态。
三者须由精确 CI 失败日志确认，未复现前不修改产品代码。

新增 `test/panel_config_lifecycle_test.dart` 使用真实 view/manager/API、受控 HTTP、
SharedPanelActionStore 和假配置：四种确认 × 五种中断，共20项；读取/TOTP/保存/应用
四种请求 × 后台/替换/销毁 × 200/401，共24项。检查弹窗撤销、旧请求零重放、
迟到响应隔离、草稿保留及已发送原请求 ID/手机索引保留。新 manager 必须重新读取自身配置。
覆盖路由上的替换只能撤销配置弹窗，不得误关覆盖路由。

## 实施和验证

1. 测试与独立 CI 步骤先推 develop，取得 Red。继承已运行的配置末尾滚动验证，不取消旧 CI。
2. 对确认的根因使用已有运行环境页的代次/当前 manager 和撤销路由模式修复；
   后台保留非敏感草稿及已派发操作 ID，恢复后明确查询原结果，不自动重复提交。
   清空临时 Token、验证码和 TOTP；替换 manager 重置旧配置、冲突和内存恢复对象。
3. 如需请求发送/接收回调，使用现有 API beforeSend/beforeAcceptResponse；
   配置入口的未授权回调绑定 expectedActive API。保持后端契约、revision 和旧端兼容。
4. 产品修改后递增 APP 版本，原专项转 Green，再跑已有配置、恢复、布局、完整测试、
   同一 FLS 候选全部 HTTP 与 APK。Termux 只跑 format/analyze，组件证据取自 Linux CI。

影响面已实码确认：PanelConfigView → PanelConfigManager → PanelApiClient；
唯一生产入口为 PanelTasksView._openPanelConfig，测试入口另有两文件。
图谱不支持 Dart，返回空符号，引用结果以 rg 和逐段读码为准。无新依赖、数据迁移、
外部真实通知或业务 API 变更；修改通过版本化差异审查，不回滚用户文件。

规划门禁：A1–A10已覆盖上述目标、边界、验证、风险和中断点；B3并发、B5接口、
B6专项、B9影响面和B11回读适用。数据库/新依赖/基准/不可逆操作不适用。
超过五文件时记录检查点。失败先读同一精确 run 日志，区分测试定位、fixture 和产品，
不靠扩大等待、跳过断言或忽略异常通过。失败测试保留；修复前提交作为 Red 基线。

完成本批仍不关闭全部 M6/M7、正式兼容签名、用户手动覆盖升级及最终双方配对。

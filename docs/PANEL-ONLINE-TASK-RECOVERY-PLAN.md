# 在线任务导入与同步恢复实施规格

2026-12-02：后端 `6f9c86cf636802379ae0799b87fff683b20e4766` /
`20261202.1`（248）已实现八入口的独立原结果并推送 develop。
三项实际打包已成功。Native `46740121094` 的 Windows 原结果组触及 10 分钟
上限取消，其余 21 jobs 成功；仅时限配置跟进 `32741b4` 的 Native
`46745326397` 终态 22/22 成功，业务源码不变。APP `0.1.166+180` 已接模型、
索引、原结果页和八条生产入口，新增协议/页面/32 场景实际 HTTP 候选测试。
完整 APP CI/APK 和截图审阅尚未完成，八条仍不计端到端完成；上一成功产品
仍为 `e8f5a66` / `0.1.165+179`。
源管理五条与调试两条已自动化完成，不重复开发。

固定后端契约：
[ONLINE_TASK_ACTION_RESULTS.md](https://github.com/liyw0205/fls/blob/6f9c86cf636802379ae0799b87fff683b20e4766/docs/ONLINE_TASK_ACTION_RESULTS.md)。
此组补跨 APP 重启的原操作恢复，不替代全量 M6 主题/导航/功能矩阵或 M7 发布验收。
安装附带任务的七条写入口仍属于下一组；两个 develop 不合并 main，不正式发布，
不做 ADB，不读、生成或上传签名密钥，不替换稳定面板。

## 八入口与身份

路径省略 `/api/online-scripts`，方法均为 POST，完整 JSON 及十字段 DTO 以后端
固定契约为准。每个新操作带 `record_result: true`，在派发前保存手机五字段记录。

| action | 路径 | 原执行请求 ID |
| --- | --- | --- |
| import_tasks | /import-tasks/&lt;script&gt; | 与本次动作 request_id 相同 |
| import_confirm | /import-tasks-confirm/&lt;original&gt; | 路径 original |
| import_reload | /import-tasks-reload/&lt;original&gt; | 路径 original |
| import_archive | /import-tasks-archive/&lt;original&gt; | 路径 original |
| task_link | /task-link/&lt;script&gt; | 与本次动作 request_id 相同 |
| refresh_task_link | /refresh-task-link/&lt;refresh&gt;/task-link/&lt;script&gt; | 失败项提供的确定性 task_link_request_id |
| task_link_confirm | /task-link-confirm/&lt;original&gt; | 路径 original |
| task_link_archive | /task-link-archive/&lt;original&gt; | 路径 original |

刷新失败项保留三种身份：手机新动作 ID、原刷新 ID、失败项固定同步 ID。
只把动作 ID 存入恢复索引；固定同步 ID 随 JSON 的 task_link_request_id 发给后端。
三者不得相同。失败项显式新尝试使用新动作 ID，但不更换固定同步 ID。
普通导入/同步显式再尝试使用新动作和新执行 ID，不重发原 ID。

原回执十字段：request_id/kind/action/state/status/operation_request_id/
refresh_request_id/publication/scheduler/code。kind 为 online_script_task。
recorded 只表示原结果已冻结，不等于成功；未知、拒绝、未改变、任务保存、调度
失败/应用、缓存合并、确认和归档按合法组合分别呈现，不由当前值补写结论。
旧记录缺发布证据的重载可以 scheduler=applied 而 publication=unknown。
旧成功 replay 不证明本次新操作产生效果。

## APP 接入顺序

1. 新增 PanelOnlineTaskReceipt 严格解析十字段及全部合法组合，验证普通初次
   操作 ID 相同、后续原 ID 不同、刷新三种 ID 关系；拒绝多/缺字段、错误类型、
   非法 ID、跨 kind/action 或矛盾结果。后端契约的合法状态组合必须全覆盖。
2. PanelActionStore 增加 online_script_task。PanelApiClient 的 _actionKind 识别
   八条且仅在 record_result=true 时启用；同步所有严格 kind 集合、身份查询接收
   守卫和本组 GET/POST 旧响应隔离。手机仍只存 panel/installation/kind/id/time。
3. PanelActionRecoveryManager.query 新增 task-action-requests 路由及独立 DTO。
   先核对 installation，随后只 GET 动作 ID；管理恢复页增加本域名称和原结果。
   查询不调用旧状态/历史/当前缓存，不自动 POST 或启动后续处理。
4. PanelOnlineScriptsManager 新增本域独立 generation、attempt/dispatched 集合、
   receipt 缓存、originalTask 和 _taskWrite；八方法改走严格能力/身份/五字段
   登记/唯一派发。confirm/reload/archive 显式携带新动作 ID；刷新同步另传固定
   taskLinkRequestId。只有确切缺能力限制新写，不把 401/403/业务错误当作旧版。
5. 独立 PanelOnlineTaskOperationView 承载原结果，首次 submit 最多一次，以后
   只读原结果。同一 ID 不因查询失败、重建或返回页面再提交。已验证的错误响应
   receipt 也可展示实际检查点：后端可能旧回执失败返回 503，但独立原结果已确认
   保存/合并/重载。保留错误语义，不改成通用成功；迟到 200/401/503 必须先过
   页面/manager/session 守卫，不能缓存旧会话数据。
6. 迁移详情页导入/同步、刷新失败项、即时操作页和历史操作页八种生产入口。
   两个现有私有任务操作页的写操作统一打开独立原结果页；可变记录和当前任务
   作为用户明确打开的当前页面，不与原结果混成一个状态。保留选择和草稿。

实码：lib/models/panel_online_task_receipt.dart 严格十字段及合法结论组合；
lib/services/panel_online_scripts_manager.dart 的任务方法走 _taskWrite，具有独立
attempt/dispatched/generation 和回执缓存。PanelApiClient 只保留验证过身份/schema
的错误回执，manager 再核对 action/operation/refresh，保留错误而不改为成功。
lib/features/panel_online_task_operation_view.dart 是独立原结果页；详情页两入口、
刷新失败项和两个当前记录页的后续动作统一进入它。PanelOnlineScriptTaskRecordView
是明确打开的当前记录入口，恢复管理页也能显式进入；不会以当前值覆盖原结论。
普通重新尝试使用新执行 ID；刷新失败项用新动作 ID、同固定同步 ID。

## 页面与派发保护

新操作确认指明目标与当前选择，归档保留明确 acknowledge=archive。只有用户
确认后的新动作才派发。原结果、原执行 ID 与明确打开的当前页面分区，不用
当前轮询掩盖未知结果，控件与主题复用现有规范。

派发前和接收前核对 active、mounted、route current、tab generation、manager
及 session。遮盖、切页/面板、后台、销毁或 manager 替换使旧结果失效；迟到
安装身份响应不得替换 cookie/CSRF。恢复只读，原确认不因页面重新出现再执行。
切回保留原动作 ID 和选择，允许查询；明确新尝试重新生成动作 ID。

## 验证与退出

- DTO/store/API/manager：八动作全组合、非法字段/关联、旧能力零派发、身份/存储
  失败零派发、同 ID 唯一写、持久化后原 GET、能力/身份/写入迟到 200/401/503。
- Widget：生产入口实际点击、确认取消/重开、初次提交/失联只读恢复、后台/route/
  tab/manager 替换、选择和草稿保留、历史/当前状态不覆盖原结论。
- 实际 HTTP：本组单独固定后端 6f9c86c；旧端固定无本组能力的 0308d13。不整体
  修改已有 26 份测试的 pin。执行八入口 normal/lost/unknown/旧端，逐项核对原 ID、
  固定刷新 ID、唯一请求、真实任务/缓存效果及重建仅 GET。
- 后端双平台和三个实际打包通过后计后端退出；APP 递增产品版本，专项、全套、
  analyze、APK 全部通过，浅深色窄屏/横屏/双倍文字画面完成有限实际审阅，才能
  计八条自动化配对完成。Android 实机由用户手动反馈，不使用 ADB。

本组完成后继续安装七条，随后完成全量 M6 真实跨页导航/主题与功能矩阵，再以
同一对最终 APP/FLS 提交完成 M7、稳定签名与覆盖升级及用户验收。单域后端/
测试或有限图片审阅不是全量前端完成，总 Goal 继续 active。

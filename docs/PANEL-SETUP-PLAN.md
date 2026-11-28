# 面板首次设置原生迁移

M4 首个纵向交付。后端 FLS `faf72929931e433b30f59ef3ced6a54afaff9182` / `20261128.32`（187），APP `18f19ae03a2accf1c576cc17cf3a8c51be6f2449` / `0.1.86+100`，均仅推 `develop`。双方完整 CI 和 APP 开发包已核验，实际契约及证据如下；用户手动验收待执行。

## 契约与边界

`GET /api/auth/setup` 明确返回 `configured` 和 `setup_available`。未配置时创建仅含 CSRF 的签名 Flask 会话，返回 `csrf_token`；所有响应 `no-store`。GET 不写入 Token、不建立管理员认证。已配置的配置文件 Token 或非空 `FLS_TOKEN` 都关闭初始化，响应不返回 Token 或 CSRF。

`POST /api/auth/setup` 接受恰好两个 JSON 字段：`token` 和 `confirm_token`。类型必须为字符串，去除首尾空白后 6–4096 位且相同，请求体最多 64 KiB；沿用普通会话 cookie 与 `X-CSRF-Token`，没有扩大免 CSRF 白名单。非法输入 400、超限 413、已初始化 409、存储占用 503，写入异常 500。异常不回显 Token，不创建含 Token 的回执。

Web `/setup` 与原生路由都调用 `initialize_admin_token`。实际锁顺序为共享目录 I/O 门禁、根目录 `.native_setup.lock` 操作系统进程租约、`storage_transaction`；配置检查和保存位于同一临界区，拒绝损坏/非对象配置。`storage_transaction` 的 RLock 本身只协调线程，不能代替跨 worker 锁。租约竞争立即拒绝，不持其他模型锁等待。

初始化完成后仍须通过正常 `/api/auth/session` 登录，包括已有二次验证。写入成功后响应丢失或异常时，使用原输入 Token 登录核对，禁止自动重新初始化；登录失败也不能据此覆盖当前配置。进程退出后 Token 草稿丢弃，需要用户重新输入登录，不能将秘密放入 M5 恢复记录。

## APP 流程

未登录面板入口提供“首次设置”，本机和远程连接使用同一 `PanelSetupView`。先读取明确初始化状态，再展示两次 Token 输入；已配置返回登录，已知 404 只关闭首次设置，401/403 和网络错误不推断为未配置。普通 HTTP 请求须先确认可信网络。

`PanelApiClient` 将 bootstrap cookie/CSRF 与原生管理员 session 分开，bootstrap 永不成为安全存储凭据，也不会发往其他业务 API。初始化请求禁止自动跟随重定向；单次派发后遇未知结果即锁定重新提交，只提供原 Token 登录核对。明确 400/413 拒绝允许修正输入。成功同样回到正常登录，认证完成后才持久保存原生会话。

页面采用有宽度上限的可滚动表单，后台隐藏整个敏感表单，字段始终遮蔽且关闭建议；离开页面释放输入控制器。后台收到初始化成功响应时不自动跳转到显示内容的认证页，回到前台后显式登录核对。保留用户主动返回/退出，提交中阻止误返回。

## 验证证据

- 本机相关后端 87 项测试、120 个子用例通过，包含真实 Web/native `spawn` worker、租约竞争、CSRF 反例、已配置及环境 Token、字段/长度/体积限制、损坏配置保护、写入后异常的正常登录恢复和二次验证。
- Python 语法与差异检查通过；APP `dart format` 148 文件无变更，`dart analyze lib test` 无问题。本机无法运行 Flutter tester，Widget/API/实际 HTTP 测试以 Actions 为准。
- 临时 loopback HTTP 探针使用固定后端和真实 Flask cookie/CSRF，初始化、覆盖拒绝及原生登录成功，夹具退出 0。APP 工作流新增实际 HTTP 场景，主动丢弃受理响应、验证原 Token 登录与恰好一次初始化 POST；与 Widget 页面联动证据分开。
- 后端 Native [46143762106](https://github.com/liyw0205/fls/actions/runs/46143762106) 完整 15 jobs 成功：Linux 长回归 1191 项、1173 个子用例通过，1 项平台专用跳过；Linux/Windows 专项各 224 项、366 个子用例通过并覆盖新初始化测试。三项后端打包 `46143762168`、`46143762081`、`46143762109` 成功，正式 Release 均跳过。Linux 长回归保留 2 条既有警告，Windows 平台跳过沿用各 job 原结论，不据此声称物理断电已验证。
- APP Android [46144260417](https://github.com/liyw0205/fls-for-android/actions/runs/46144260417) 完整成功：386 项测试包括新页面/协议测试、PanelTasksView 登录联动、真实后端初始化丢响应及此前五组备份 HTTP 场景；格式、分析、arm64 APK 和 artifact 上传通过。
- [artifact `15263376441`](https://github.com/liyw0205/fls-for-android/actions/runs/46144260417/artifacts/15263376441) 到期 `2026-12-12T12:29:28Z`。本地 `build/develop-0.1.86+100-18f19ae/app-release.apk` 为 11,573,593 字节，SHA256 `4b18b187b46a41dad8adb3ab1722ea9f84916f1137862a9f0ed781f5c6178ecb`；包名 `top.fls.fls_for_android`、版本 `0.1.86`/100、minSDK24 及 v2 签名已验证，未安装。artifact ZIP 的 11,225,492 字节不作 APK 大小或摘要。

## 手动验收

在隔离的未配置 FLS develop 测试实例，进入“连接面板 → 首次设置”，确认服务器地址及 HTTP 信任提示，输入两次 Token 并完成正常登录。再打开首次设置应显示已初始化，不能覆盖；已有 Token 和开启二次验证的实例继续使用正常登录。测试断网/丢响应后仅以原 Token 登录核对，后台切换及窄屏大字号的字段和按钮可用。不要对稳定面板清空 Token 或重置配置。

## 后续

首次设置不代表 M4 完成。继续迁移只读面板信息/能力、源码更新及日志作业、明确重启/停止、虚拟时间校准和独立调度器恢复。源码更新接受 7–40 位提交哈希，与手机已有最近 10 个 Release 管理分开。M5 跨进程恢复、M6 全量导航/DeepSeek 主题和 M7 最终配对及用户手动验收仍未完成；不合并 `main`，不正式发布，不做 ADB。

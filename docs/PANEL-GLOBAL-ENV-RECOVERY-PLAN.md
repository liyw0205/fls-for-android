# 全局变量跨 APP 进程恢复

本文件为M5接续方案，尚未实现或验收。接续维护页`.123`完整1051项/APK通过的基线；
两仓仍用develop，不合并main，不改变稳定面板或正式更新渠道。

## 当前证据

- APP `PanelActionRecord.kinds`目前只有task、task_config、collection_save、
  collection_delete。`PanelApiClient._actionKind`未记录`POST /api/env/mutate`，
  `PanelGlobalEnvManager.status`仅接当前会话的`GET /api/env/requests/<id>`。
- FLS `fls_manager/routes/env/native.py:native_env_request`读取回执后还调用
  `load_global_env`、`env_version`，根据当前值与before/after推断saved。该查询
  不写数据，但后续操作可能再次改变相同变量，不能直接用它证明原请求的确定结论。
- 旧GET及Web行为保持兼容。新增恢复查询须只读原持久回执，不能读取当前变量
  推断历史保存、调用原mutate、重放导入或进行任何自动修复。

## 后端批次

1. 阅读`fls_manager/global_env.py:mutate_global_env`、实际回执格式、存储保护和
   安装身份门禁；先补失败测试。确定新request-only端点和白名单DTO后再接APP，
   不把本文的方案当作已存在契约。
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

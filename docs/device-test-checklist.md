# 真机验收清单（P1-1 及全 App）

## 0. 签名前在 developer.apple.com

- [ ] App ID `com.quan.wesum2` 勾选 **App Groups**（`group.com.quan.wesum2`、`group.com.quan.wesum2.spare` 两个都由本账号创建并关联）
- [ ] 勾选 **Siri**（`com.apple.developer.siri`）
- [ ] 签名工具合并 `Wesum2.entitlements` 的全部三项

## 1. 启动与自检

- [ ] 安装打开，无闪退
- [ ] 「设置 → 诊断 / 自检」→ 策略显示 `containerRootSwap`
- [ ] 点「一键自检」：`probe: available=True`；`grantScope(Data/Application): entries>0`；`accounts` 数 ≥ 1
- [ ] 「查看备份/journal 状态」：`phase=idle`，无 `backupExists=true`

## 2. 微信数据

- [ ] 「设置 → 扫描微信」：状态为「找到 N 个账号数据库」
- [ ] 会话页出现会话列表（含群名解析、话唠/未识别分类）
- [ ] 点任意会话进入工作区能看到消息（含图片占位与链接提取）
- [ ] 多账号（如有）：切换后重新扫描正常

## 3. 分析链路

- [ ] 选一个会话说「分析」：完整/简化模式均出日报、待办、灵感
- [ ] 日报内含：热点话题、资源链接、重要消息、金句、Q&A、已拍板决策、悬而未决分歧、词云
- [ ] 本地统计（话唠榜/熬夜冠军/活跃人数）与消息列表条数一致
- [ ] 待办到期通知可触发（系统通知权限允许）

## 4. 守卫与边界

- [ ] 尝试把 `group.com.quan.wesum2.spare` 放一个文件后再跑自检：swap 路径（需先开「允许 container-root swap」）应被拒绝（备用组非空）
- [ ] 后台再回前台：临时快照被清（快照目录无残留）
- [ ] 未配置 API Key 时点分析：提示去设置填写，不发起网络请求
- [ ] 手动导入 `.sqlite` / `.zip` 兜底可用（导入后会话列表正确）

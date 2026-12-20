# Codex TokenBar

在 macOS 菜单栏同时查看两个 Codex 账号的剩余额度和重置倒计时。右键点菜单栏就能切换账号窗口，左键打开面板查看详情。安装后应用名为 **Codex 额度**。

## 日常使用

| 想做什么 | 怎么操作 |
| --- | --- |
| 看哪个号先重置 | 左键点菜单栏。每张卡片优先显示剩余天数、小时和北京时间 |
| 切换账号 | 点卡片上的「切到 A 号」或「切到 B 号」，也可右键点菜单栏直接切换。圆点标记最近选中的账号 |
| 找回旧对话 | 打开「本地对话」，选 A 或 B，按标题或项目搜索，需要时勾选「已归档」 |
| 查看公开重置消息 | 点「公开重置日历」打开中文日历，点「X 原帖」核对出处 |

### 两个窗口如何工作

每个账号使用独立登录和本地目录。切换时，工具核对目标账号，再激活已有窗口或启动另一个实例。另一边的窗口保持打开，终端的默认账号也保留。两个实例并行会占用更多内存，请避免同时修改同一份文件。

「本地对话」按[当前账号的可见范围](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md#local-history-by-account)只读预览问题和回复，每页最多 12 轮。较早的对话可能在两边都能看到。新安装不会自动迁移历史、合并原生侧栏或把正在执行的任务交给另一个账号。要继续原对话，请回到对应账号窗口。

## 从源码安装

需要 macOS 14 或更高版本、Xcode 命令行工具、安装在「应用程序」中的 ChatGPT 桌面端和 Google Chrome。请先在桌面端登录 Codex 的第一个账号。

```sh
git clone https://github.com/Jo6666887/codex-tokenbar.git
cd codex-tokenbar
swift run MeterChecks
./Scripts/build_app.sh
open dist
```

1. 将生成的「Codex 额度.app」拖到「应用程序」文件夹。更新时请先退出旧版菜单栏工具，并等登录过程结束。
2. 打开应用。A 使用本机 Codex 的登录，B 点「登录第二个账号」，在 Chrome 的官方授权页面选择另一个账号。
3. 需要系统提醒时允许通知。登录时启动可在面板的「设置」里调整。

构建脚本对本地应用做临时签名。项目没有提供经过 Apple 公证的安装包。独立窗口依赖桌面客户端识别 `CODEX_HOME` 和 `CODEX_ELECTRON_USER_DATA_PATH`，客户端升级后可能需要重新验证。

## 额度和提醒

- **数据来源**　通过本机 Codex 的 [App Server](https://learn.chatgpt.com/docs/app-server) 读取额度。菜单栏展示剩余比例最低的窗口，点开可看各个窗口。套餐名称沿用 [Codex 的显示规则](https://github.com/openai/codex/blob/main/codex-rs/tui/src/subscription.rs)。
- **刷新与通知**　通常每 5 分钟刷新。剩余降至 20%、耗尽、预计重置前 30 分钟、实测回升、重置机会增加或即将到期时会提醒。Mac 休眠或应用退出期间暂停查询。
- **每周用量预测**　用本周已消耗的比例除以已经过的天数，估算按当前速度会提前多久用完，或重置时还能剩多少。临时重置和使用习惯变化会影响结果。预测不会自动切号或使用重置机会。
- **状态符号**　`–` 表示尚未获取，`?` 表示缺少新数据，`!` 表示登录异常，`↻` 表示等待确认重置，数字后的小点表示最近一次查询失败。

公开消息来自[重置雷达](https://resetradar.wiki/)、[Codex Reset](https://codex-reset.com/) 和 [Codex Reset Monitor](https://github.com/YichangLIU0/codex-reset-monitor)。这些消息可能延迟或漏报，个人额度以账号查询结果为准。工具不会向这些公开消息服务发送账号信息或聊天内容。

## 隐私与备份

登录由本机官方 CLI 处理。A 默认使用 `~/.codex`，B 使用 `~/Library/Application Support/CodexMeter/default`，B 的窗口数据位于同级 `DesktopB` 目录。只备份 A 的目录会漏掉 B 的新对话。请勿公开、提交或分享这些目录。

默认自检使用测试数据。可选的 `swift run MeterChecks --profiles --history` 会核对本机两份登录并只读抽查对话列表和正文，`swift run MeterChecks --live` 会访问公开消息源。

## 来源与许可

本项目基于 [pengshengege/CodexAccountSwitcher 0.3.4](https://github.com/pengshengege/CodexAccountSwitcher/tree/e9fae2b1b03123c327e5c207d03ee4d2f6c15d48) 改造，保留原作者的 [MIT 许可证](LICENSE)。这是非官方 macOS 工具，与 OpenAI 无隶属关系。

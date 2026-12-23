# AI 管理面板 · Codex TokenBar

在 macOS 菜单栏同时查看多个 Codex 账号的剩余额度和重置倒计时。右键点菜单栏就能切换账号窗口，左键打开面板查看详情。安装后应用名为 **AI 管理面板**。

## 菜单栏与 Grok Bot

菜单栏从左到右显示全部 Codex 账号、Claude 5 小时、Claude 每周和 Grok Bot 每周剩余百分比。悬停可查看各项名称。没有有效读数时显示「–」，0 表示确实用尽。

登录本机 Grok Bot 桌面端后，面板每 15 秒、打开时和刷新时读取客户端的每周用量缓存，按 100% 减去已用比例计算剩余额度。无需手填、授权辅助功能或提供登录凭据。采样时间超过 15 分钟会变橙，重置或缓存过期后停止显示旧值。客户端更新缓存的频率决定数据新鲜度，打开 Grok Bot 账户菜单中的用量页可核对数据。

此功能依赖桌面端本地缓存格式（已验证 1.15.0）。未登录、缺少记录、多个账号缓存无法区分或格式不兼容时显示等待同步。

## Claude 额度同步（0.9.0）

安装后点「接入 Claude Code」，用最新版 Claude Code 执行 `claude auth login`，选择订阅账号，重新打开交互会话并发送消息。Claude 桌面端和 CLI 分别登录。点击「用量 ↗」可核对当前浏览器账号。

面板显示本机 Claude Code 最近一次[状态栏上报](https://code.claude.com/docs/en/statusline)的 5 小时和每周剩余比例、倒计时。悬停查看北京时间。数据随 Claude Code 的模型响应更新，桌面端单独使用时可能滞后。超过 15 分钟的上报时间显示为橙色，重置后等待新数据。切换账号后请等待新响应。面板刷新只重读本地快照。

如已有 `~/.claude/settings.json`，接入按钮会复制命令并保留原文件。将以下字段合并到配置中，按实际安装位置调整路径。已有状态栏脚本时，可把同一份标准输入 JSON 也传给此命令并将输出重定向到 /dev/null。

```json
{"statusLine":{"type":"command","command":"\"$HOME/Applications/AI 管理面板.app/Contents/MacOS/CodexAccountSwitcher\" --claude-status"}}
```

本机 `~/Library/Application Support/CodexMeter/ClaudeUsage.json` 仅保存两项额度、重置时间与采样时间。移除配置中的对应命令即可停用。升级时请退出旧版「Codex 额度」，保留原来的 CodexMeter 数据目录。

## 日常使用

| 想做什么 | 怎么操作 |
| --- | --- |
| 看哪个号先重置 | 左键点菜单栏。圆环显示剩余比例最低的额度周期，下面是重置倒计时和北京时间。悬停可看预测详情 |
| 新建账号 | 点右上方的「新建账号」，在 Chrome 授权另一个已有账号。支持 A 到 Z，取消后可复用空位。面板最多并排显示四张卡片，更多账号可横向滚动查看 |
| 编辑备注 | 点击卡片右上角的铅笔，输入备注后回车保存。清空可恢复邮箱显示。备注按账号保存在本机 |
| 切换账号 | 点目标账号卡片的切换按钮，也可右键点菜单栏循环切换可用账号。环下白线标记最近使用的账号，绿色圆点表示对应客户端进程已运行（包括隐藏或最小化），灰色表示未打开 |
| 找回旧对话 | 打开「本地对话」，选择账号，按标题或项目搜索，需要时勾选「已归档」 |
| 查看公开重置消息 | 点「公开重置日历」打开中文日历，点「X 原帖」核对出处 |

### 多个窗口如何工作

每个账号使用独立登录和本地目录。切换时，工具核对目标账号，再激活已有窗口或启动另一个实例。其他窗口保持打开，终端的默认账号也保留。多个实例并行会占用更多内存，请避免同时修改同一份文件。

「本地对话」按[当前账号的可见范围](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md#local-history-by-account)预览问题和回复，每页最多 12 轮。较早的对话可能在两边都能看到。新安装不会自动迁移历史、合并原生侧栏或把正在执行的任务交给另一个账号。要继续原对话，请回到对应账号窗口。

## 每日整理与强制刷新

在「设置」打开「每天 23:00 整理会话标题」。工具运行时按北京时间检查所有已登录账号的未归档会话，首次从当天零点开始，以后从各账号上次成功扫描的起点接续，23:00 后的新消息留到下一轮。休眠或退出期间漏掉的整理会在唤醒或启动后补跑。各账号独立处理，失败的账号下次重试。

面板底部的「立即整理标题」会重新分析今天及此前漏检的会话，不影响晚间计划。两种方式都可能直接修改 Codex 原生标题。工具用最近的对话判断主题变化，重复内容、手动改过且与上次写入不符的标题及证据不足的建议都会跳过。面板显示最近结果。若想先看建议再决定，请使用「本地对话」里的「本机整理」。保存的原标题可从对应会话恢复。

## 本地标题建议

在「本地对话」选择账号，点「本机整理」处理最近 7 天、当前筛选列表或选中会话。MLX 在本机读取最近 12 轮中的用户需求和近期回复片段，不调用云端推理。短会话或没有可用结果时保留当前标题。可在建议和原名之间切换，搜索两者均可。建议可能不准确，请在「同步到 Codex」中核对，可编辑后提交。工具调用官方客户端的 thread/name/set 并回读核实，修改的是标题，正文保持原样。选中已同步的会话可恢复原名。原名及建议按账号和会话保存在本机 CodexMeter/LocalTitles/cache 中。

### 在另一台 Mac 上安装模型

从 0.8.0 起，Apple 芯片 Mac 可以单独安装本地标题模型。请先按下方说明安装应用。已有仓库的电脑可在仓库根目录运行 `git pull --ff-only`，再执行 `./Scripts/build_app.sh` 并替换旧版应用。

仅拉取和构建不会下载模型。需要标题整理时，请准备好 [uv](https://docs.astral.sh/uv/) 和 Python 3.12，然后在仓库根目录运行一次以下命令。

```sh
./Scripts/setup_titles.sh
```

脚本会在 `~/Library/Application Support/CodexMeter/LocalTitles/` 创建独立环境，安装 MLX 依赖，下载 Qwen2.5-1.5B-Instruct 的 4 位量化版本并校验模型权重。首次下载约 1 GB，推理在本机离线完成。无需复制另一台电脑上的账号目录或聊天记录。

在新电脑上登录各账号。若需要自动改名，请在「设置」打开「每天 23:00 整理会话标题」。未安装模型也可查看额度、预览和搜索原始会话。

## 从源码安装

需要 macOS 14 或更高版本、Xcode 命令行工具、安装在「应用程序」中的 ChatGPT 桌面端和 Google Chrome。请先在桌面端登录 Codex 的第一个账号。

```sh
git clone https://github.com/Jo6666887/codex-tokenbar.git
cd codex-tokenbar
swift run MeterChecks
./Scripts/build_app.sh
open dist
```

1. 将生成的「AI 管理面板.app」拖到「应用程序」文件夹。更新时请先退出旧版菜单栏工具，并等登录过程结束。
2. 打开应用。A 使用本机 Codex 的登录，点「新建账号」，在 Chrome 的官方授权页面选择另一个账号。
3. 需要系统提醒时允许通知。登录时启动可在面板的「设置」里调整。

构建脚本对本地应用做临时签名。项目没有提供经过 Apple 公证的安装包。独立窗口依赖桌面客户端识别 `CODEX_HOME` 和 `CODEX_ELECTRON_USER_DATA_PATH`，客户端升级后可能需要重新验证。

## 额度和提醒

- **数据来源**　通过本机 Codex 的 [App Server](https://learn.chatgpt.com/docs/app-server) 读取额度。每个 Codex 账号展示剩余比例最低的窗口，点开可看各个窗口。套餐名称沿用 [Codex 的显示规则](https://github.com/openai/codex/blob/main/codex-rs/tui/src/subscription.rs)。
- **刷新与通知**　通常每 5 分钟刷新。剩余降至 20%、耗尽、预计重置前 30 分钟、实测回升、重置机会增加或即将到期时会提醒。Mac 休眠或应用退出期间暂停查询。
- **每周用量预测**　用本周已消耗的比例除以已经过的天数，估算按当前速度会提前多久用完，或重置时还能剩多少。临时重置和使用习惯变化会影响结果。预测不会自动切号或使用重置机会。
- **状态符号**　`–` 表示尚未获取，`?` 表示缺少新数据，`!` 表示登录异常，`↻` 表示等待确认重置，数字后的小点表示最近一次查询失败。

公开消息来自[重置雷达](https://resetradar.wiki/)、[Codex Reset](https://codex-reset.com/) 和 [Codex Reset Monitor](https://github.com/YichangLIU0/codex-reset-monitor)。这些消息可能延迟或漏报，个人额度以账号查询结果为准。工具不会向这些公开消息服务发送账号信息或聊天内容。

## 隐私与备份

登录由本机官方 CLI 处理。A 默认使用 `~/.codex`，B 使用 `~/Library/Application Support/CodexMeter/default`，B 的窗口数据位于同级 `DesktopB` 目录。C 及后续账号分别使用同级的 C、DesktopC 等目录。请分别备份各账号的对话。请勿公开、提交或分享这些目录。

默认自检使用测试数据。可选的 `swift run MeterChecks --profiles --history` 会核对本机两份登录并只读抽查对话列表和正文，`swift run MeterChecks --live` 会访问公开消息源。

## 来源与许可

本项目基于 [pengshengege/CodexAccountSwitcher 0.3.4](https://github.com/pengshengege/CodexAccountSwitcher/tree/e9fae2b1b03123c327e5c207d03ee4d2f6c15d48) 改造，保留原作者的 [MIT 许可证](LICENSE)。这是非官方 macOS 工具，与 OpenAI 无隶属关系。

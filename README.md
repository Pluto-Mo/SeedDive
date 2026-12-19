<h1 align="center"><img src="docs/seeddive/mark.png" alt="" width="36" align="absmiddle"> SeedDive · 豆包桌面助手</h1>

<p align="center"><strong>说话，你就明白了。</strong>　用中文语音控制 Mac。</p>

<p align="center">Starixs 首个以字节豆包 Seed 驱动全套模型任务、对标 OpenAI Skydive 的中文桌面助手。</p>

<p align="center"><a href="https://starixs.github.io/SeedDive/">项目主页</a> · <a href="README.en.md">English</a> · <a href="https://starixs.github.io/SeedDive/install/">安装教程</a> · <a href="https://starixs.github.io/SeedDive/how-it-works/">工作原理</a></p>

<p align="center">
  <a href="https://starixs.github.io/SeedDive/gif/"><img src="docs/seeddive/preview.gif" width="500" alt="你开口，豆包动手。听到「找到林小满，标个星」，橙色助手搜索姓名，点亮星标。"></a>
  <br>
  <sub>7.6 秒 · 通讯录交互示意，联系人均为虚构。点击动图可暂停、回放或下载高清版。</sub>
</p>

<p align="center">
  <strong><a href="#install">在 Mac 上安装</a>　·　<a href="https://starixs.github.io/SeedDive/gif/#album">看连续四句</a>　·　<a href="https://starixs.github.io/SeedDive/demo/">有声实测</a>　·　<a href="#credits">Freefall 贡献记录</a></strong>
</p>

**SeedDive 是一款基于 Freefall 的中文 Mac 语音助手。** 选好共享应用，用普通话告诉豆包你想做什么。它可以看屏幕、指出控件、预演步骤，也可以在你授权后点击和输入。想自己动手时，选「指导」，让它指给你看。

**SeedDive is a Mandarin voice agent for macOS** built by Starixs. This desktop agent uses ByteDance Doubao Seed 2.2 Turbo for screen understanding and computer use. [English guide](https://starixs.github.io/SeedDive/en/) · [Compare the four Mandarin voice tests](https://starixs.github.io/SeedDive/en/voice-tests/)

语音理解、看图、规划和核对结果都由字节跳动的国产模型 **Doubao Seed 2.2 Turbo** 处理，本机负责安全检查与执行。在 Mac 上配置火山方舟北京地域的 API Key，就能试用下面的旅拍相册。无需 OpenAI API Key 或 ChatGPT 订阅。

> **源码公开，禁止未经授权的商业使用。** Starixs 有权许可的新增部分采用 [PolyForm Noncommercial 1.0.0](LICENSE)。上游和既有 MIT 授权继续有效。[查看许可范围](NOTICE.md)

## 跨平台源码版 0.6.0

这一版基于 Freefall [v0.3.0](https://github.com/walidboulanouar/freefall/releases/tag/v0.3.0) 及其后 [6 笔主线提交](https://github.com/walidboulanouar/freefall/compare/v0.3.0...67d375713405aab12cea4bc5eadab121d822af71)，保留 SeedDive 的中文浮窗、单应用共享和中文语音。macOS 提供原生应用。Windows 和 Linux 提供预览版 Rust 命令行客户端。请从源码构建，这次没有发布新安装包。

[平台与版本说明](docs/base/README.md) · [上游代码与选取理由](docs/base/upstream.md) · [MCP 接入](MCP-CLIENTS.md) · [离线评测](scripts/bench_regressions.md)

## 连说四句话，收藏一张西湖日落（旧版实测）

<p align="center">
  <a href="https://starixs.github.io/SeedDive/gif/#album"><img src="docs/seeddive/gallery.gif" width="560" alt="搜杭州、打开第二张、收藏，再打开收藏夹核对《西湖日落》。"></a>
  <br>
  <sub>14.6 秒 · 按同一场豆包实测的四句指令和执行结果重绘。动画压缩了等待时间。</sub>
</p>

**[观看 38.5 秒有声实测 · 可按语音指令跳转](https://starixs.github.io/SeedDive/demo/)**　·　**[下载有声 MP4](https://raw.githubusercontent.com/starixs/SeedDive/main/docs/seeddive/demo.mp4)**　·　[仓库内视频](docs/seeddive/demo.mp4)　·　[中文字幕](docs/seeddive/zh-CN.srt)　·　[每步真实画面](docs/seeddive/DEMO.md)　·　[动作回执](docs/seeddive/demo-results.json)

| 我说的话 | 这一次，Mac 上发生了什么 |
| --- | --- |
| 「帮我搜一下杭州的照片。」 | 聚焦搜索框，输入「杭州」，按下搜索。5 张照片筛出 3 张。 |
| 「请打开第二张照片。」 | 打开《西湖日落》。详情页显示第 2 张，共 3 张。 |
| 「把这张加入收藏。」 | 收藏按钮从「加入收藏」变成了「已收藏」。 |
| 「打开我的收藏，我想看一下。」 | 收藏夹里有且只有 1 张，正是《西湖日落》。 |

四轮实测都在同一次语音会话中完成。豆包接收合成普通话和隔离窗口的画面，实际操作 Mac 上的原生演示相册。上方 GIF 为交互动效，有声视频使用实测画面剪辑。想核对每步执行了什么，可以查看[原始画面和响应耗时](docs/seeddive/DEMO.md)。相册图片及配音由 AI 生成，未使用私人照片或系统「照片」图库。

想自己试同一个相册？下载[旅拍演示相册源码](https://github.com/starixs/SeedDive/releases/download/v0.5.2-nc.1/SeedDive-Gallery-source.zip)，解压后在 `SeedDive-Gallery` 目录运行 `sh build.sh --open`。在主程序里把共享范围设为「仅一个应用」，选择 `SeedDiveFixture`。相册只使用内置示例图，退出后重置。

## 你来决定它能动手到哪一步

| 模式 | 适合怎么说 | 实际行为 |
| --- | --- | --- |
| **指导** | 「搜索按钮在哪儿？指给我看，别点。」 | 讲解、指向或画圈，由你点击。 |
| **预演** | 「演示一下怎么搜索苹果。」 | 显示拟执行的步骤，目标窗口内容不变。 |
| **后台** | 「搜一下苹果，再打开第二项。」 | 通过 macOS 辅助功能操作目标应用。优先尝试此模式，控件支持因应用而异。 |
| **前台** | 「点开第三条结果，只点一次。」 | 使用真实键鼠。先在安全设置中明确启用，将目标应用放在最前面。 |

**[四种模式的中文语音实测](https://starixs.github.io/SeedDive/voice-tests/)** · [测试记录 JSON](docs/seeddive/voice-checks.json)

「请指出搜索按钮，不要点击。」指导模式标出了按钮，输入框保持原样。换成前台，请它按一次空搜索框旁的 Search，结果区才出现提示。0.5.4 用真实豆包和合成普通话做了 5 次试验，4 次完成，覆盖四种模式。前台第一次没有收到成功回执，换新窗口复测后才确认按钮生效。实测页也保留了早期的两次中断记录。

### 如何打断豆包，什么时候会关麦？

- **想改口**　直接插话。连续语音检测到你再次开口，就会尝试打断朗读并取消上一轮待执行的动作。
- **只想停下这一轮**　单独说「请停一下」。连续语音仍可能继续收音。「停止播放」则会按一条完整指令处理。
- **要同时关麦**　点浮窗「停止」。输入监听生效时，也可在 1 秒内连按两次 Esc。已执行的操作无法自动撤销。

[豆包语音打断的实现](src/freefall/live/ark.py) · [迟到的转写与重复执行测试](tests/test_ark_live.py) · [停止短句测试](tests/test_voice_e2e.py)

<a id="install"></a>

## 在 Mac 上安装

准备 macOS 14 或更高版本、带 Swift 6 或更高版本的 Xcode Command Line Tools、Python 3.11 或更高版本或 [uv](https://docs.astral.sh/uv/)，以及一把有权调用 [Doubao Seed 2.2 Turbo](https://console.volcengine.com/ark/region:cn-beijing/model/detail?name=doubao-seed-2-2-turbo) 的火山方舟北京地域 API Key。真实推理消耗方舟额度，指导和预演也可能计费。

已有 Freefall 时，先退出旧版和旧的本机服务。两个项目目前共用应用标识、设置和服务配置。安装会把本机 Freefall 服务路径指向当前检出目录，请保留工程和 `.venv`。

```bash
git clone https://github.com/starixs/SeedDive.git
cd SeedDive
make app-stable
open -g app/build/FixtureApp.app
make open
```

`make app-stable` 需要 OpenSSL，会创建专用本机签名钥匙串。签名用的解锁口令保存在当前用户的 Freefall 应用支持目录。重复构建时请沿用同一签名。只体验一次也可把它替换为 `make app-adhoc`。

1. **先选豆包。** 安装后菜单栏和系统授权列表中的应用仍叫 **Freefall**。首次向导的模型页或 Settings → Models 里，主动选 **Doubao**。核对模型 ID 为 `doubao-seed-2-2-turbo-261215`，在本机保存密钥。首次安装不会自动选豆包。
2. **先限制共享。** 在共享页或 Settings → Privacy 选「仅一个应用」，再选 **FixtureApp**。确认接收方和范围后同意。默认配置可能共享整个屏幕，请先核对。
3. **按需授权。** 看画面需要屏幕录制，实际操作需要辅助功能，说话需要麦克风。若 macOS 提示退出重开，请按提示操作。只在系统要求时启用输入监控。
4. **先试指导。** 等窗口显示就绪，问「请指出搜索按钮，不要点击」。能指对后，切到后台，说「在搜索框输入苹果，再点击 Search」。看到 `Results for 苹果` 后接着说「打开第二项」。

**跨屏使用。** 从 0.5.3 起，将共享应用的所有窗口完整移到另一台已连接的显示器时，客户端会尝试恢复画面，并停止旧任务和录音。待新画面出现后请重新发出指令。

按住 **Control + 空格** 说一句，松手提交。点浮窗麦克风开启连续语音，等到「正在听」后再说。说完停顿约 0.7 秒。切换模式或更换共享对象后，需要重新开麦。

内置 FixtureApp 用于核对搜索和点击。片中的旅拍相册是单独的演示用例。只想离线验证本机流程，可以运行 `make demo`，它使用脚本模型，不会验证豆包效果。[常见问题与详细设置](DOUBAO.zh-CN.md)

## 豆包如何看屏幕、听中文并操作 Mac？

SeedDive 是一款能读懂图形界面的桌面智能体（GUI agent）。它通过火山方舟 Responses API 把画面、可用控件和普通话指令交给同一个模型。下面列出每个环节的实现与代码入口。[逐步查看一轮请求的数据流](https://starixs.github.io/SeedDive/how-it-works/)

| 环节 | 负责方 | 关键实现 |
| --- | --- | --- |
| 听见你开口、检测停顿和打断 | Mac 与本机服务 | [音频采集](app/Sources/FreefallClient/Audio.swift) · [按句分段](src/freefall/live/ark.py) |
| 理解普通话、屏幕和可用控件 | 字节豆包 Seed | [方舟 Responses 适配](src/freefall/providers/ark.py) |
| 规划动作、回答结构化问题、核对执行结果 | 同一个 Seed 模型和本机检查 | [会话配置](src/freefall/cli.py) · [执行循环](src/freefall/brain/loop.py) |
| 执行点击和输入、标记屏幕、系统语音朗读 | Mac | [原生客户端](app/Sources/FreefallClient) · [中文浮窗](app/Sources/FreefallApp/ArkBar.swift) |

这里的「全套」指上表中的模型侧任务。当前版本使用方舟 Responses 接口，连续收音在本机分句，先单独识别音频，确认是给助手的请求后再用最新画面和必要上下文规划。回复由 macOS 朗读。它不依赖额外的云端语音识别或合成服务，也不使用原生全双工音频连接。

请避开含有个人资料、凭据、付款信息或未公开工作内容的窗口。模型会犯错，环境声也可能进入请求。保留高风险操作确认，先在测试窗口试用。[数据处理与私密报告](SECURITY.md)

## 常见问题

**如何让 AI 助手核对我的 SeedDive 设置？**

可以把[中英文项目资料](https://starixs.github.io/SeedDive/llms.txt)作为参考。支持 Agent Skills 的工具也可读取[可选的 SeedDive 使用指南](skills/seeddive-mac-guide/SKILL.md)，核对模型、授权范围和测试结果。[下载指南 ZIP](https://starixs.github.io/SeedDive/skills/seeddive-mac-guide.zip)。指南不含执行脚本，无须提供密钥。

**用豆包控制 Mac，需要开通 ChatGPT 吗？**

选择 Doubao 后，只需为方舟北京地域的豆包模型准备调用权限和额度。已有 ChatGPT 订阅不能抵扣方舟费用。

**能只共享一个应用吗？**

可以。先选「仅一个应用」和目标应用，再同意共享。同一应用的其他窗口也可能包含在内。使用中的屏幕内容、控件文字、语音与相关上下文可能发送给方舟。

**SeedDive 和 Freefall 有什么区别？**

SeedDive 是 Starixs 独立发布的版本，重点提供豆包模型适配、中文浮窗和按句连续语音。与上游共用 Freefall 应用标识和本机配置。首次使用前请退出另一份应用及本机服务。

**这是开源的 Skydive 替代方案吗？**

SeedDive 对标 OpenAI Skydive 的语音桌面操作体验。仓库公开源码，Starixs 有权许可的新增部分限非商业使用。上游 Freefall 和既有 MIT 授权不变。使用前请查看[许可范围](NOTICE.md)。

<a id="credits"></a>

## 从 Freefall 贡献者到 SeedDive

SeedDive 由 [Starixs](https://github.com/starixs) 独立发布。项目基于 [Freefall](https://github.com/walidboulanouar/freefall)，由其贡献者、[豆包适配代码的作者 @jiangjiangshishi123](https://github.com/walidboulanouar/freefall/pull/396) 发起。我们想让更多中国开发者用母语、用身边就能接入的国产模型，把语音操作电脑做得真正好用。

[![Freefall 贡献者图表，中间为 jiangjiangshishi123，5 笔提交，截图时排第 5 位](docs/seeddive/contributors-5-commits.jpg)](https://github.com/walidboulanouar/freefall/graphs/contributors)

**5 笔 Freefall 主线提交列出了发起人的共同署名。** 2026 年 12 月 17 日 06:22（北京时间）的 GitHub 贡献榜中，账号在正中间，显示为第 5 位。第 5 至第 7 位均为 5 笔提交。排名会随提交和统计时段变化。[4 笔时的截图](docs/seeddive/contributors-4-commits.jpg) · [3 笔时的截图](docs/seeddive/contributors.png)

| 主线提交 | 收录的贡献 |
| --- | --- |
| [a6bd2ef](https://github.com/walidboulanouar/freefall/commit/a6bd2ef7f8ec3f9546e16b10a73d0e1864678286) | 录屏启动失败时向用户说明原因，见 [#436](https://github.com/walidboulanouar/freefall/pull/436)。 |
| [e927745](https://github.com/walidboulanouar/freefall/commit/e92774592e0f7502c630040acdf3fe2df6da1872) | 后台全选的首版修复和规划期间接管前台任务，见 [#540](https://github.com/walidboulanouar/freefall/pull/540) 与 [#541](https://github.com/walidboulanouar/freefall/pull/541)。 |
| [8189603](https://github.com/walidboulanouar/freefall/commit/818960335a6a40b18035f57f6173a510d3bdac7c) | 修复多声道麦克风转成单声道后可能静音的问题，见 [#713](https://github.com/walidboulanouar/freefall/pull/713)。 |
| [2c67a77](https://github.com/walidboulanouar/freefall/commit/2c67a77efcbe2b9241bc88e3819b78595f016530) | Live 批量操作超出上限时拒绝整批，避免仅执行部分动作却报告成功。[#1118 的采纳确认](https://github.com/walidboulanouar/freefall/pull/1118#issuecomment-7774644832)。 |
| [4ddb9ab](https://github.com/walidboulanouar/freefall/commit/4ddb9ab5ba59b7576f63ae4d8a7423344bd25bee) | 外接屏上静止窗口的画面停更，见原作者对 [#1307 的署名确认](https://github.com/walidboulanouar/freefall/issues/1307#issuecomment-7787672865)。同一笔提交也处理了模型返回空内容后反复上传画面的问题，见 [#1165 的维护者说明](https://github.com/walidboulanouar/freefall/pull/1165#issuecomment-7787687075)。 |

此外，发起人报告并复测了 [#1039 应用重连后任务编号复用](https://github.com/walidboulanouar/freefall/issues/1039)。[原作者确认已修复](https://github.com/walidboulanouar/freefall/issues/1039#issuecomment-7770880206)。这项反馈单独记录，不额外计入共同署名提交。

上游的豆包适配分为 [#396 屏幕规划与按键语音](https://github.com/walidboulanouar/freefall/pull/396) 和 [#988 可打断的连续语音](https://github.com/walidboulanouar/freefall/pull/988)。它们单独评审。上面的 5 笔署名记录未把这两个 PR 计入。感谢 Freefall 作者和所有贡献者。SeedDive 是社区独立项目，与字节跳动、火山引擎及 OpenAI 无官方隶属或背书关系。

## 0.5.4 及更早版本的验证记录

本项目面向 **macOS**。本次主线的 Python 回归有 883 项通过、13 项跳过。其中 [90 项豆包语音打断测试](tests/test_ark_live.py)用合成音频和模拟转写，检查短暂起音、连续停止、音频包损坏和风扇底噪下的表现。测试会核对取消后有没有丢弃残句、默认停顿 700 毫秒后新指令有没有完整提交一次，以及正常说完一句能否及时结束录音分段。这些测试没有开启麦克风或调用云端模型。

0.5.3 发布时的 Swift 运行记录共 242 项。用合成普通话「请停一下」调用真实模型，按键转写和连续对话两种路径都取消了模拟中的旧任务，均未生成新计划或控件操作。

在独立检出的首发版本上，Python 测试 745 项通过、13 项按条件跳过。Swift 运行记录共 238 项，其中 3 项需要另外启用。GitHub 的 [macOS 安装与测试](https://github.com/starixs/SeedDive/actions/runs/49707314919) 通过。[跨平台测试](https://github.com/starixs/SeedDive/actions/runs/49707314909) 中 Windows Python 子任务有 56 项失败。Windows 和 Linux 的实验客户端不在这次 Mac 演示的验证范围内。

## 一起试试

欢迎 [提交体验反馈](https://github.com/starixs/SeedDive/issues)。告诉我们你用了哪个模式、说了什么、希望屏幕发生什么，以及实际结果。请使用虚构内容复现，移除密钥与私人数据。

[贡献指南](CONTRIBUTING.md) · [非商业许可](LICENSE) · [上游 MIT 声明](LICENSES/Freefall-MIT.txt) · [许可与署名说明](NOTICE.md)

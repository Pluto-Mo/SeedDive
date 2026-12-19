# SeedDive · Mandarin voice control for Mac

> [0.6.0 · macOS desktop / Windows and Linux CLI preview · source builds](docs/base/README.md) · [MCP](MCP-CLIENTS.md) · [PR inventory](docs/base/upstream.md)

[简体中文](README.md) · [Project website](https://starixs.github.io/SeedDive/en/) · [Installation guide](https://starixs.github.io/SeedDive/en/install/) · [How it works](https://starixs.github.io/SeedDive/en/how-it-works/) · [Source release](https://github.com/starixs/SeedDive/releases/latest)

**SeedDive is a Mandarin voice and screen agent for macOS.** Starixs builds it on [Freefall](https://github.com/walidboulanouar/freefall) with ByteDance's Doubao Seed 2.2 Turbo through Volcengine Ark. Ask it to point to a control, preview a plan, or click and type inside the app you share.

<p align="center"><a href="https://starixs.github.io/SeedDive/gif/"><img width="460" src="docs/seeddive/preview.gif" alt="The orange assistant finds a fictional contact named Lin Xiaoman and adds a star. The black mouse pointer stays still."></a><br><sub>Illustrative UI animation with fictional contacts. Click to pause or download.</sub></p>

If you are looking for an **OpenAI Skydive alternative** with Chinese voice input, the Doubao profile needs your own Beijing-region Ark API key and model access. You do not need an OpenAI API key or a ChatGPT subscription. The model service is metered. This is an independent community project.

## Try a single app first

Use macOS 14 or later, Xcode Command Line Tools with Swift 6 or later, Python 3.11+ or uv, and OpenSSL for stable local signing. The installed app is still named **Freefall** and shares settings with upstream Freefall. Quit the other copy and its local service before switching builds.

```sh
git clone https://github.com/starixs/SeedDive.git
cd SeedDive
make app-stable
open -g app/build/FixtureApp.app
make open
```

The build installs dependencies and creates a dedicated signing keychain. Its unlock passphrase is stored in the current user's Freefall application support directory. A one-off `make app` build is also possible. Keep the source checkout and virtual environment.

1. In the model setup or **Settings → Models**, select **Doubao**. Check the model ID `doubao-seed-2-2-turbo-261215`. Save your Ark key locally in Keychain. A fresh install does not select Doubao automatically.
2. Check the sharing scope **before** consenting. It can default to the entire screen. Choose **one app**, select **FixtureApp** and keep its window visible. Sharing an app can include more than one of its windows.
3. Screen Recording is needed to see the app. Grant Accessibility to perform actions, Microphone for voice and Input Monitoring for foreground control. Follow any macOS restart prompt.
4. Switch to **Guide** and type “请指出搜索按钮，不要点击” (point to Search without clicking). Then try **Background** with “在搜索框输入苹果，再点击 Search”. Check the app for `Results for 苹果`.

## How much control should the desktop agent have?

| Mode | What you can test |
| --- | --- |
| Guide · 指导 | Show or explain a control. You do the clicking. |
| Dry run · 预演 | See proposed actions without injecting input into the target app. |
| Background · 后台 | Perform computer use through macOS Accessibility or app-targeted events while the pointer stays put. Support depends on the controls exposed by the app. |
| Drive · 前台 | Move the real mouse and use the keyboard after explicit permission in Safety. Keep the intended app in front. |

Hold **Control + Space** to talk and release to submit. For successive spoken commands, click the microphone and wait for the listening state. Local voice activity detection groups audio into utterances. Ark first transcribes the utterance. The planner then receives an up-to-date image for an addressed request. macOS speaks the reply. This path does not open a full-duplex audio socket.

A new utterance can interrupt pending work. The standalone Mandarin phrase “请停一下” asks it to stop the current task. To stop listening as well, use the floating **Stop** button. Double Esc depends on active input monitoring. Actions already completed cannot be undone automatically.

[Compare the four Mandarin voice tests](https://starixs.github.io/SeedDive/en/voice-tests/) and the [recorded results](docs/seeddive/voice-checks.json). Four of five trials completed on a locally signed 0.5.4 build using synthetic Mandarin and the real Doubao model. Guide marked Search without changing the fixture. The first Drive run lacked a successful acknowledgment. A new trial with a fresh window verified one button press.

## What the four-turn demo shows

[Watch the captioned 38.5-second demo](https://starixs.github.io/SeedDive/demo/) · [Step images and timing](docs/seeddive/DEMO.md) · [Machine-readable results](docs/seeddive/demo-results.json)

In one session, synthetic Mandarin speech asked SeedDive to search for Hangzhou photos, open the second result, favorite it, and check Favorites. The native fixture narrowed five photos to three and ended with exactly one favorite, *West Lake at sunset*. The test checked the actual controls. The video compresses waiting time. The GIF redraws those results. The test used a separate gallery with a restricted set of controls and AI-generated photos. It did not access the system Photos library. This single session cannot establish a general success rate or guarantee latency.

## Inspect the implementation

The optional [SeedDive setup skill](skills/seeddive-mac-guide/SKILL.md) helps compatible tools explain permissions, configuration and test evidence. The [downloadable guide](https://starixs.github.io/SeedDive/skills/seeddive-mac-guide.zip) includes no executable scripts or credentials.

- [Doubao Seed computer-use provider](src/freefall/providers/ark.py) handles Volcengine Ark Responses, multimodal inputs and plan generation.
- [Doubao voice interruption (barge-in)](src/freefall/live/ark.py) starts at local speech onset. The [interruption tests](tests/test_ark_live.py) check that late transcripts and canceled plans cannot replay a command. [Stop phrase tests](tests/test_voice_e2e.py) cover both push-to-talk and continuous voice input.
- [Native Swift client](app/Sources/FreefallClient) and [Mandarin controls](app/Sources/FreefallApp/ArkBar.swift) connect to the local [Python execution loop](src/freefall/brain/loop.py).

Read [security and privacy](SECURITY.md) before using sensitive windows. Voice, screenshots, interface labels and context can leave your Mac. Keep risk confirmations on. Never post an API key or personal screen capture in an issue.

Starixs maintains this source-available distribution. The [PolyForm Noncommercial 1.0.0 license](LICENSE) covers additions the licensors can license under it. Freefall and earlier MIT grants are preserved. See [the scope of each license](NOTICE.md) and [the upstream MIT notice](LICENSES/Freefall-MIT.txt). The maintainer contributed to Freefall and submitted the Doubao work as separate proposals for [planning and push-to-talk](https://github.com/walidboulanouar/freefall/pull/396) and [interruptible Live voice](https://github.com/walidboulanouar/freefall/pull/988). The two projects have separate release histories. See the [five co-authored commits](README.md#credits), including [the upstream author’s credit for #1307](https://github.com/walidboulanouar/freefall/issues/1307#issuecomment-7787672865) and [the maintainer’s confirmation for #1118](https://github.com/walidboulanouar/freefall/pull/1118#issuecomment-7774644832).

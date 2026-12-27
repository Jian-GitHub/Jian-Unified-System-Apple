# Jian Unified System · iOS

JUS 的 iOS 应用。目前只有一个：**Argus**，看服务器、服务、流量与事件，出事时 iPhone 会响。

- 后端：[Jian-Unified-System-Rust](https://github.com/Jian-GitHub/Jian-Unified-System-Rust) 的 `argus`
- 网页面板：[Jian-Unified-System-Vue](https://github.com/Jian-GitHub/Jian-Unified-System-Vue) 的 `argus`

应用只看不改：加服务器、改规则都在网页面板里做。

## 怎么响

苹果只给付费的开发者账号开放推送，所以响铃借用 App Store 里的免费应用 [Bark](https://apps.apple.com/app/id1403753865)：Argus 后端把告警发给 Bark，
点开通知经 `argus://` 回到出事的那一页。通知的文字会经过 Bark 的服务器。哪天有了付费账号，只需要换掉后端 `phone.rs` 里发送的那一段。

## 登录

系统的登录窗口走 Apollo（PKCE），换回一把只读、90 天不用就失效的钥匙，存在钥匙串里。在网页面板的设置里可以随时移除某台手机。

## 改代码

用任何编辑器改完推上去就行，不需要 Xcode：工程文件由 `project.yml` 生成，GitHub 的 macOS 机器负责编译、测试、
对着 `tools/mock.py` 走一遍界面并截图，最后在 Releases 里放一个没签名的 `Argus.ipa`。

有 Mac 与 Xcode 时：

```sh
brew install xcodegen && xcodegen generate
python3 tools/mock.py &   # 假数据；ARGUS_URL=http://127.0.0.1:21790 ARGUS_KEY=demo
open JUS.xcodeproj
```

| 文件 | 里面是什么 |
| --- | --- |
| `ArgusApp.swift` | 登录态、实时画面、标签页、`argus://` 的去处 |
| `Api.swift` | 数据形状、请求、登录、钥匙串 |
| `Parts.swift` | 数字与时间的写法、颜色、卡片、曲线 |
| `Servers` `Services` `Incidents` `Settings` | 各自的列表与详情 |
| `Traffic.swift` `FlowGraph.swift` | 流量页与图的布局 |

## 装到手机上

免费的 Apple ID 可以给自己的手机签名：签名 7 天到期，同时最多装 3 个这样的应用（AltStore 自己算一个）。
用 [AltStore Classic](https://altstore.io) 装，第一次要一台电脑，之后可以只靠手机续签。

1. 在 Mac 上装 AltServer，数据线连上 iPhone 并信任这台电脑；菜单栏的 AltServer 里选 Install AltStore，用 Apple ID 登录。
2. iPhone 上：设置 → 通用 → VPN 与设备管理，信任自己的 Apple ID；设置 → 隐私与安全性 → 开发者模式，打开并重启。
3. 用 iPhone 从 [Releases](../../releases/latest) 下载 `Argus.ipa`，在“文件”里分享给 AltStore，它会签好并装上。
4. 续签：Mac 上的 AltServer 开着、手机在同一个 Wi-Fi 时，AltStore 会自己续；不想依赖电脑，就在 AltStore 的设置里
   [Set up Remote AltServer](https://faq.altstore.io/altstore-classic/remote-altservers)，以后在 Wi-Fi 下由手机自己续。

签名过期时应用打不开，但通知照样会来：响铃的是 Bark，它来自 App Store。

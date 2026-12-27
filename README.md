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

免费的 Apple ID 可以给自己的手机签名：签名 7 天到期，同时最多装 3 个这样的应用（SideStore 自己算一个）。
用 [SideStore](https://docs.sidestore.io/docs/installation/prerequisites) 装：只有第一次要电脑，以后在手机上续签。

1. iPhone 装 App Store 里的 WireGuard，导入 SideStore 文档给的 `SideStore.conf`。
2. Mac 上装 [iloader](https://github.com/nab138/iloader)，数据线连上 iPhone，登录 Apple ID，选 Install SideStore (Stable)。
3. iPhone 上：“设置 → 通用 → VPN 与设备管理”里信任自己；“隐私与安全性”里打开开发者模式（会重启）。
4. 打开 WireGuard 的隧道；SideStore 的 Settings → User Customizations 里开启 EMProxy (WireGuard) Server 并重启它，
   登录同一个 Apple ID，在 My Apps 里点一次“7 DAYS”。
5. 从 [Releases](../../releases/latest) 下载 `Argus.ipa`，在 SideStore 的 My Apps 里导入。
6. 续签：连着 Wi-Fi、开着隧道，在 My Apps 里点剩余天数。它也会在后台自己续，但不保证，每周看一眼。

签名过期时应用打不开，但通知照样会来：响铃的是 Bark，它来自 App Store。

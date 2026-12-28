# Jian Unified System · iOS 与 macOS

JUS 的苹果应用。目前只有一个：**Argus**，看服务器、服务、流量与事件，出事时 iPhone 会响，Mac 会弹通知。

- 后端：[Jian-Unified-System-Rust](https://github.com/Jian-GitHub/Jian-Unified-System-Rust) 的 `argus`
- 网页面板：[Jian-Unified-System-Vue](https://github.com/Jian-GitHub/Jian-Unified-System-Vue) 的 `argus`

看与改都在应用里做：加服务器、改规则、改账户资料都是原生界面，不跳网页。

## 怎么响

苹果只给付费的开发者账号开放推送，所以响铃借用 App Store 里的免费应用 [Bark](https://apps.apple.com/app/id1403753865)：Argus 后端把告警发给 Bark，
点开通知经 `argus://` 回到出事的那一页。通知的文字会经过 Bark 的服务器。哪天有了付费账号，只需要换掉后端 `phone.rs` 里发送的那一段。

Mac 上不用 Bark：应用留在菜单栏里、连接不断，事情一来由它自己弹通知。退出应用或 Mac 睡眠时弹不了；睡醒后，还没结束的会补说一遍。

## 登录

在应用里填 Apollo 的邮箱与密码；密码只发给 Apollo，换回一次性的码（PKCE），再向 Argus 换两把钥匙：一把只能看，90 天不用就失效；
另一把能改，取用它要过面容或手机密码。Google 与 GitHub 只认自己的网页，点了才打开浏览器。在网页面板的设置里可以随时移除某台手机。

Mac 上这两把钥匙由安全隔区加密后存成文件，用第二把时不再问触控 ID 或登录密码。不用钥匙串：临时签名每次更新都会变，钥匙串会反复要密码。

### 以后有了付费的开发者账号：打开通行密钥登录

代码在 `Passkey.swift`，入口默认藏着，**还没有在真机上跑过**。系统只许有“关联域名”权限的应用调用通行密钥，临时签名硬写上它，应用一启动就会被杀掉。

1. 在开发者后台给两个应用的 App ID 打开 Associated Domains，用带这项权限的描述文件签名。
2. 权限文件里写 `com.apple.developer.associated-domains`: `webcredentials:account.jianunifiedsystem.com`。
3. 让 `https://account.jianunifiedsystem.com/.well-known/apple-app-site-association` 以 JSON 返回
   `{"webcredentials":{"apps":["<Team ID>.com.jianunifiedsystem.argus","<Team ID>.com.jianunifiedsystem.argus.mac"]}}`。
4. `project.yml` 里把 `SYSTEM_PASSKEYS` 改成 `"YES"`，并改掉工作流里重新做临时签名的那几行。

改姓名、生日、密码与令牌之前再核对一次密码，换来的会话只在内存里，一小时有效，退出登录就清掉；看过的令牌列表（名字与日期，没有令牌本身）存在这台设备上，下次打开先显示。

## 改代码

用任何编辑器改完推上去就行，不需要 Xcode：工程文件由 `project.yml` 生成，GitHub 的 macOS 机器负责编译、测试、
对着 `tools/mock.py` 走一遍界面并截图，最后在 Releases 里放没签名的 `Argus.ipa` 与 Mac 用的 `Argus.dmg`。

有 Mac 与 Xcode 时：

```sh
brew install xcodegen && xcodegen generate
python3 tools/mock.py &   # 假数据；ARGUS_URL=http://127.0.0.1:21790 ARGUS_KEY=demo
open JUS.xcodeproj
```

| 文件 | 里面是什么 |
| --- | --- |
| `ArgusApp.swift` | 登录态、实时画面、标签页、`argus://` 的去处 |
| `Platform.swift` | iPhone 与 Mac 不一样的地方 |
| `Api.swift` | 数据形状、请求、登录、钥匙串 |
| `Parts.swift` | 数字与时间的写法、颜色、卡片、曲线 |
| `Servers` `Services` `Incidents` `Settings` | 各自的列表与详情 |
| `Traffic.swift` `FlowFilter.swift` | 流量页；筛选与归并 |
| `FlowGraph.swift` `Galaxy.swift` | 流向图与星系图的布局 |
| `Account.swift` | 登录页与账户页 |
| `Passkey.swift` | 系统的通行密钥登录，入口先藏着 |
| `Manage.swift` `Forms.swift` | 表单的外壳与服务器；服务、规则、渠道 |

只有 Mac 才有的在 `Mac/`：`ArgusMac.swift` 是窗口、菜单栏与设置，`Watch.swift` 是通知，`Vault.swift` 存钥匙。

## 装到 Mac 上

要 macOS 26 以上、苹果芯片。不会到期，也不用苹果账号。

1. 从 [Releases](../../releases/latest) 下载 `Argus.dmg`，打开后把 Argus 拖进“应用程序”。
2. 第一次打开会被拦下，因为它没有经过苹果公证。去“系统设置 → 隐私与安全性”，在最下面点“仍要打开”。

## 装到手机上

免费的 Apple ID 可以给自己的手机签名：签名 7 天到期，同时最多装 3 个这样的应用。

1. 从 [Releases](../../releases/latest) 下载 `Argus.ipa`。
2. Mac 上装 [iloader](https://github.com/nab138/iloader)，数据线连上 iPhone，登录 Apple ID，导入这个 IPA。
3. iPhone 上：“设置 → 通用 → VPN 与设备管理”里信任自己；“隐私与安全性”里打开开发者模式（会重启）。
4. 每 7 天连线再装一次，就是续签。

SideStore 可以在手机上续签，但 2026-11-20 起苹果拒绝它的登录（[503](https://github.com/SideStore/SideStore/issues/1745)），官方还没修，暂时不用。

签名过期时应用打不开，但通知照样会来：响铃的是 Bark，它来自 App Store。

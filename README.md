# Jian Unified System · Apple

一个 Xcode 工程包含 Argus 监控面板和 Chronos 翻页钟。两个应用分别提供 iOS 和 macOS 版本。

| 应用 | Xcode Scheme | 最低系统版本 | 安装包 |
| --- | --- | --- | --- |
| Argus | `Argus` | iOS 17.4 | `Argus.ipa` |
| Argus | `ArgusMac` | macOS 26.0 | `Argus.dmg` |
| Chronos | `Chronos` | iOS 17.4 | `Chronos.ipa` |
| Chronos | `ChronosMac` | macOS 14.4 | `Chronos-macOS.zip` |

## 打开工程

在仓库根目录用 XcodeGen 生成工程，然后在 Xcode 中选择上表的 Scheme。项目配置以 [project.yml](project.yml) 为准，生成的 `JUS.xcodeproj` 不进入版本控制。

```sh
brew install xcodegen
xcodegen generate
open JUS.xcodeproj
```

[Argus 工作流](.github/workflows/argus.yml)编译两个平台并运行单元测试，界面测试可手动运行。[Chronos 工作流](.github/workflows/chronos.yml)编译两个平台并运行测试与截图。修改共享工程配置会触发两组检查。主分支推送默认在相应检查通过后发布安装包。只更新代码时，在推送的最后一个提交信息中加入 `[skip release]`，保留构建和测试并跳过发布。

## Chronos

两个平台共享 [Chronos](Chronos/) 的翻页时钟和历法计算。双击切换明暗，长按切换 JUS 历和当地时间。Mac 还可以使用“显示”菜单，或按 ⌘D 和 ⌘J。

在 [Releases](https://github.com/Jian-GitHub/Jian-Unified-System-Apple/releases) 中查找 `chronos-` 开头的版本。Mac 端解压 `Chronos-macOS.zip`，iOS 端使用 `Chronos.ipa`。安装包采用临时签名或需自行签名。

## Argus

- 后端：[Jian-Unified-System-Rust](https://github.com/Jian-GitHub/Jian-Unified-System-Rust) 的 `argus`
- 网页面板：[Jian-Unified-System-Vue](https://github.com/Jian-GitHub/Jian-Unified-System-Vue) 的 `argus`

可以在应用内添加服务器、调整告警规则和管理令牌。

在「服务器」中，拖动卡片或在菜单中选择「上移」「下移」，就会切换到「自定义顺序」。顺序按服务器编号保存在当前设备，切换到其他排序后仍可切回。筛选时只移动可见的卡片。

在「流量 → 地球」中，蓝色圆点表示请求来源，绿色圆点表示服务器。背光面带有淡淡的阴影，晨昏交界处自然过渡。昼夜按设备当前时间计算，切换流量统计时段不会改变光照时间。开启「减少动态效果」时，地球停止自转，昼夜每 30 秒刷新一次。

### 告警通知

苹果只给付费的开发者账号开放推送，所以响铃借用 App Store 里的免费应用 [Bark](https://apps.apple.com/app/id1403753865)：Argus 后端把告警发给 Bark，
点开通知经 `argus://` 回到出事的那一页。通知的文字会经过 Bark 的服务器。哪天有了付费账号，只需要换掉后端 `phone.rs` 里发送的那一段。

Mac 上不用 Bark：应用留在菜单栏里、连接不断，事情一来由它自己弹通知。退出应用或 Mac 睡眠时弹不了；睡醒后，还没结束的会补说一遍。

### 登录

在应用里填 Apollo 的邮箱与密码；密码只发给 Apollo，换回一次性的码（PKCE），再向 Argus 换两把钥匙：一把只能看，90 天不用就失效；
另一把能改，取用它要过面容或手机密码。Google 与 GitHub 只认自己的网页，点了才打开浏览器。在网页面板的设置里可以随时移除某台手机。

Mac 上这两把钥匙由安全隔区加密后存成文件，用第二把时不再问触控 ID 或登录密码。不用钥匙串：临时签名每次更新都会变，钥匙串会反复要密码。

#### 启用通行密钥登录

代码在 `Passkey.swift`，入口默认藏着，**还没有在真机上跑过**。系统只许有“关联域名”权限的应用调用通行密钥，临时签名硬写上它，应用一启动就会被杀掉。

1. 在开发者后台给两个应用的 App ID 打开 Associated Domains，用带这项权限的描述文件签名。
2. 权限文件里写 `com.apple.developer.associated-domains`: `webcredentials:account.jianunifiedsystem.com`。
3. 让 `https://account.jianunifiedsystem.com/.well-known/apple-app-site-association` 以 JSON 返回
   `{"webcredentials":{"apps":["<Team ID>.com.jianunifiedsystem.argus","<Team ID>.com.jianunifiedsystem.argus.mac"]}}`。
4. `project.yml` 里把 `SYSTEM_PASSKEYS` 改成 `"YES"`，并改掉工作流里重新做临时签名的那几行。

令牌列表在本机缓存名称和日期，不保存创建时显示的令牌原文。

### 调试与源码

在仓库根目录运行 `python3 tools/mock.py`，在 Argus 的运行方案中指定 `ARGUS_URL=http://127.0.0.1:21790` 和 `ARGUS_KEY=demo`，即可使用测试数据。下表文件位于 [Argus](Argus/)。

| 文件 | 里面是什么 |
| --- | --- |
| `ArgusApp.swift` | 登录态、实时画面、标签页、`argus://` 的去处 |
| `Platform.swift` | iPhone 与 Mac 不一样的地方 |
| `Api.swift` | 数据形状、请求、登录、钥匙串 |
| `Parts.swift` | 数字与时间的写法、颜色、卡片、曲线 |
| `Servers` `Services` `Incidents` `Settings` | 各自的列表与详情 |
| `Traffic.swift` `FlowFilter.swift` | 流量页；筛选与归并 |
| `FlowGraph.swift` `Galaxy.swift` | 流向图与星系图的布局 |
| `Globe.swift` | 请求来源、实时昼夜、晨昏线与地球手势 |
| `Account.swift` | 登录与令牌管理 |
| `Passkey.swift` | 系统的通行密钥登录，入口先藏着 |
| `Manage.swift` `Forms.swift` | 表单的外壳与服务器；服务、规则、渠道 |

只有 Mac 才有的在 `Mac/`：`ArgusMac.swift` 是窗口、菜单栏与设置，`Watch.swift` 是通知，`Vault.swift` 存钥匙。

### 安装 Argus Mac

要 macOS 26 以上、苹果芯片。不会到期，也不用苹果账号。

1. 从 [Releases](https://github.com/Jian-GitHub/Jian-Unified-System-Apple/releases) 选择带有 `Argus.dmg` 的版本并下载，打开后把 Argus 拖进“应用程序”。
2. 第一次打开会被拦下，因为它没有经过苹果公证。去“系统设置 → 隐私与安全性”，在最下面点“仍要打开”。

### 安装 iOS 应用

免费的 Apple ID 可以给自己的手机签名：签名 7 天到期，同时最多装 3 个这样的应用。

1. 从 [Releases](https://github.com/Jian-GitHub/Jian-Unified-System-Apple/releases) 选择带有 `Argus.ipa` 或 `Chronos.ipa` 的版本。
2. Mac 上装 [iloader](https://github.com/nab138/iloader)，数据线连上 iPhone，登录 Apple ID，导入这个 IPA。
3. iPhone 上：“设置 → 通用 → VPN 与设备管理”里信任自己；“隐私与安全性”里打开开发者模式（会重启）。
4. 每 7 天连线再装一次，就是续签。

签名过期时应用打不开，但通知照样会来：响铃的是 Bark，它来自 App Store。

# Pulse

Pulse 是一款 iPhone 和 Android 原生服务器监控客户端。把 CF-Server-Monitor、Komari、极简探针、[Lite](#lite) 和 [Nezha Zero](#nezha-zero) 接到一起，在总览里看哪台机器离线、流量还剩多少、哪台即将到期。点进一台服务器，查看实时资源和网速，按面板提供的历史记录回看线路表现。

**[下载 IPA 和 APK](https://github.com/Karal23/Pulse/releases/latest)** · [兼容性](#面板兼容性) · [截图](#界面预览) · [导入主题](#主题与布局) · [指南](docs/guide.md)

**Pulse 7.1.0** 新增 Nezha Zero 只读监控，并修复 iPhone 上调整主题卡片顺序后「对比」页跳错位置的问题。iPhone 和 [Android](Android/README.md) 可使用同一份[主题包](#主题与布局)，升级时无需重新导入。

![Pulse 汇总五个面板的在线状态、流量与到期时间，右侧打开面板切换菜单](docs/screenshots/multi-panel.webp)

## 面板兼容性

Pulse 直接访问面板 API。下表列出对接的**面板服务端版本**，服务器上的采集 Agent 另有版本号。前三项在 iPhone 版 6.0.0 实际连接验证过，Lite 从 7.0.0 起支持。7.1.0 使用 Nezha Zero 官方服务端验证了默认接口及可选的 V1 兼容接口。

| 面板 | 服务端版本 | 私有面板的访问方式 |
| --- | --- | --- |
| [CF-Server-Monitor](https://github.com/huilang-me/CF-Server-Monitor) | [2.8.8 Beta3](https://github.com/huilang-me/CF-Server-Monitor/blob/9e21fa8c9a804bb2332dcc8ef833cab4f23a2c6c/version.json) | 只读 App 口令或面板账号 |
| [Komari](https://github.com/komari-monitor/komari) | [1.7.0](https://github.com/komari-monitor/komari/releases/tag/1.7.0) | 账号密码，支持两步验证。也可用系统 API Key 查看 |
| [极简探针](https://github.com/monitor-probe/monitor) | [v1.6.1](https://github.com/monitor-probe/monitor/releases/tag/v1.6.1) | 应急密码 |
| [Lite](https://github.com/nuomiiiii/Lite) | [2.4.0](https://github.com/nuomiiiii/Lite/releases/tag/2.4.0) | 账号密码，支持两步验证。也可用系统 API Key 查看 |
| [Nezha Zero](https://github.com/railzen/nezha-zero) | [v0.20.29](https://github.com/railzen/nezha-zero/releases/tag/v0.20.29) | 查看密码或 API Token。开启 V1 兼容接口并允许密码登录时也可用账号。仅查看 |

CF 的实测环境基于上述版本做过定制，线上验证限于访客读取。版本号仅表示验证范围。**面板升级或二次开发可能改变接口**，影响登录、实时更新、历史记录或管理操作。反馈问题时请附上 Pulse 和面板的版本号，并隐去真实地址、账号和凭据。

## 安装与连接

在 [Releases](https://github.com/Karal23/Pulse/releases/latest) 选择安装包。可用同一版本的 `SHA256SUMS` 核对下载文件。

| 平台 | 系统要求 | 安装方式 |
| --- | --- | --- |
| iPhone | iOS 26.0 及以上 | 下载未签名 IPA，自行签名安装。更新时沿用原签名团队、包标识和钥匙串权限 |
| Android | Android 9 及以上，arm64-v8a 或 x86_64 | 下载已签名 APK 安装。与 Pulse Lab 可并存，面板和主题需单独配置 |

1. 输入自己的域名或 HTTPS 地址，保留反向代理的路径前缀。默认自动识别面板类型，也可[手动选择](docs/screenshots/connection.webp)。公开面板直接点「连接面板」，私有面板按上表选择身份。
2. 在总览右上角点叠层图标添加或切换面板。选「全部面板」跨站查看，点服务器进入它所属面板的详情。管理时先切回单个面板，再用管理身份登录。

**回退到 7.0.0 前**，请先在新版移除本机保存的 Nezha Zero 连接。7.0.0 无法读取含新面板类型的列表。5.x 也无法读取多面板配置。[连接、切换与升级说明](docs/guide.md#添加和切换面板)

## 界面预览

下方示例来自 iPhone 模拟器，使用虚构面板和演示数据。点图放大，或查看 [iPhone 与 Android 双端对照](docs/screenshots/platforms.webp)及 [Android 单机详情](docs/screenshots/nezha-zero/android.webp)。

### Nezha Zero

香港节点还有 **75 GB**，5 天后到期。从「线路」点开延迟升高的探测点，可对照同一台机器的多条曲线。最近 1、6、24 小时可切换，样本充足时显示中位数和 P95。[查看完整图集](docs/screenshots/nezha-zero/)

<p align="center">
  <img src="docs/screenshots/nezha-zero/overview.webp" width="400" alt="Nezha Zero 总览与单机实时资源、网速和三条线路">
  <img src="docs/screenshots/nezha-zero/network.webp" width="400" alt="各台服务器的线路表现与选中探测点的延迟统计">
</p>

默认接口提供实时资源、累计收发和线路延迟记录。开启 V1 兼容接口、配置周期流量规则及套餐备注后，Pulse 还可显示规则余量和到期日。线路历史不含丢包率，拖动时资源与网速仍显示实时值。[接入说明](docs/guide.md#接入-nezha-zero)

### Lite

台北节点还剩 **188 GB**，6 天后到期。在「对比」里按到期日查看各台余量，再点进「流量与续费」核对下次重置时间。带宽、有效额度、到期时刻和剩余价值按面板返回的数据展示。[查看 Lite 全部 7 张](docs/screenshots/lite/)

<p align="center">
  <img src="docs/screenshots/lite/overview.webp" width="400" alt="Lite 总览中台北节点余量最少，进入单机查看资源、上下行和三条线路">
  <img src="docs/screenshots/lite/plans.webp" width="400" alt="按到期日比较流量，台北节点共 500 GB、已用 312 GB，详情列出下次重置、到期时刻和剩余价值">
</p>

### CF-Server-Monitor

选中丢包时段，找到受影响的服务器和线路，再看当时的延迟与丢包率。管理员可维护服务器、探测和通知设置，后台配置读取权限后还能查看 Cloudflare 账号用量。[查看全部 7 张](docs/screenshots/cf-server-monitor/)

<p align="center">
  <img src="docs/screenshots/cf-server-monitor/network.webp" width="400" alt="选中三台服务器丢包的时段，进入大阪节点查看同一时段的延迟、丢包率和 P95">
  <img src="docs/screenshots/cf-server-monitor/admin.webp" width="400" alt="CF-Server-Monitor 的服务器管理、站点设置与 Cloudflare 今日用量">
</p>

### Komari

从资源热力表点开 CPU，查看各台机器用了几核、还剩几核。进入「流量与续费」，可以核对本期起止时间、计量方式和余量。[查看全部 7 张](docs/screenshots/komari/)

<p align="center">
  <img src="docs/screenshots/komari/comparison.webp" width="400" alt="六台 Komari 服务器按 CPU 排序的热力表和逐台 CPU 占用排名">
  <img src="docs/screenshots/komari/plans.webp" width="400" alt="按到期日排序的流量余量和东京节点按固定天数计算的流量周期">
</p>

### 极简探针

在总览中定位离线或需要关注的服务器，进入单机详情对照多条线路的延迟与区间丢包率。管理员可设置每台机器的流量限额、计量方式和重置日。[查看全部 7 张](docs/screenshots/monitor/)

<p align="center">
  <img src="docs/screenshots/monitor/overview.webp" width="400" alt="极简探针的服务器总览和首尔节点的资源、上下行及三条线路">
  <img src="docs/screenshots/monitor/admin.webp" width="400" alt="极简探针服务器管理及单台服务器的限额、计量方式和每月重置日">
</p>

## 主题与布局

「极光手帐」把总览换成格纸上的双列手绘卡片。切换深色外观，山间的太阳也会换成月亮和星星。

1. 从连接页的「外观」或面板的「设置」进入「主题与布局」。
2. 在「我的主题」粘贴[极光手帐的仓库地址](https://github.com/Karal23/Pulse-Themes)或下面的简写，点「导入」。

   ```text
   Karal23/Pulse-Themes
   ```

3. 点「极光手帐」预览总览、对比和单机页，试试切换明暗、单双列或读数样式。**点「应用」才会切换整个 App**，只点「保存」会保留调整，当前主题不变。

<p align="center">
  <img src="docs/screenshots/themes/import.webp" width="400" alt="输入 GitHub 仓库地址，导入后极光手帐出现在我的主题中，当前仍使用 Pulse">
  <img src="docs/screenshots/themes/overview.webp" width="400" alt="极光手帐应用后的浅色和深色总览，格纸上有手绘山景、胶带和圆环读数">
</p>

[查看完整图解（4 张）](docs/screenshots/themes/) · [极光手帐主题文件](Themes/Pulse-Prism.pulsetheme) · [制作与分享主题](Themes/README.md)

## 数据与权限

- 监控数据直接来自你配置的面板。Pulse 在前台同步，优先使用 WebSocket，并合并重复历史请求。请求会计入面板所用服务的用量。[请求频率](docs/guide.md#请求频率)
- iPhone 上每个面板的连接信息和访问凭据分别保存在本机钥匙串。Pulse 不保存管理员密码、应急密码或两步验证码。使用 Komari 或 Lite 系统 API Key 时，Pulse 只提供查看功能，密钥本身在服务端可能仍有写权限。[数据与隐私](docs/guide.md#数据与隐私)
- 「全部面板」仅汇总成功读取的来源。同一台物理机上报到两个面板会计两次。流量按每台的计费规则计算，不同套餐的余额不能互相抵扣。[指标口径](docs/guide.md#指标口径)
- CF、Komari、极简探针和 Lite 支持管理。以管理身份登录单个面板后出现「管理」标签。保存设置和增删服务器会直接改动所连面板。Nezha Zero 仅提供查看功能。[管理说明](docs/guide.md#管理)

## 从源码构建

iOS 客户端使用 SwiftUI、Swift Charts 和 SwiftPM，无第三方运行时依赖。Android 请参阅 [Android 构建说明](Android/README.md#构建)。可在配置好 iPhoneOS SDK 和 xtool 的环境中运行以下命令。

```bash
swift test
xtool dev build -c release --ipa
python3 Scripts/check-icons.py xtool/Pulse.ipa
```

未签名的 arm64 安装包位于 `xtool/Pulse.ipa`。[构建环境与模拟器说明](docs/guide.md#构建)

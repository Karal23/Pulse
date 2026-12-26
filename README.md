# Pulse

Pulse 是 [CF-Server-Monitor](https://github.com/huilang-me/CF-Server-Monitor) 的第三方原生 iPhone 客户端。在一屏里看哪些服务器离线、流量还剩多少、哪台快到期。点进一台服务器，就能回看同一时刻的资源、网速和线路表现。

**[下载最新版本](https://github.com/Karal23/Pulse/releases/latest)** · [使用指南](docs/guide.md) · [指标口径](docs/guide.md#指标口径) · [请求频率](docs/guide.md#请求频率)

![浅色总览显示 6 台服务器的在线状态和流量，深色详情显示华东节点的资源、网速与三条线路](docs/screenshots/overview.png)

## 安装与连接

1. 从 [Releases](https://github.com/Karal23/Pulse/releases) 下载以 `-unsigned.ipa` 结尾的安装包。需要 **iOS 26.0 或更高版本**，请自行签名后安装。
2. 打开 Pulse，填写自己的面板域名或 HTTPS 地址。如果使用反向代理，请保留路径前缀。
3. 公开面板直接点「连接面板」。私有面板可使用面板支持的只读 App 口令，或点「登录」使用管理员账号。站点要求特定 User-Agent 时，可在连接页填写。

Pulse 一次连接一个面板。可见服务器、历史范围和管理功能取决于面板版本、配置和当前身份。覆盖安装时请沿用原签名团队、包标识与钥匙串权限。

## 界面预览

截图来自 iOS 模拟器，使用演示数据。点图可以放大查看。

### 逐台对比，回看峰值

在[对比页](docs/guide.md#对比)按 CPU 排序，或查看每台机器占总网速的比例。点进[单机详情](docs/guide.md#单机详情)，选中 CPU 峰值，就能看到当时的上传和下载速度。

<p align="center">
  <img src="docs/screenshots/comparison.png" width="400" alt="资源热力表和最近 60 秒的上下行网速、逐台占比">
  <img src="docs/screenshots/history.png" width="400" alt="在近 7 天历史中选中 CPU 峰值，下载和上传读数同步到同一次采样">
</p>

### 查看套餐与线路

从总览的「最近到期」进入[流量与到期](docs/guide.md#对比)，查看哪台机器需要续费。在[线路页](docs/guide.md#线路)选中丢包时段，再点一条线路查看延迟曲线、丢包率和 P95。

<p align="center">
  <img src="docs/screenshots/plans.png" width="400" alt="按到期日排列各台余量，展开一台服务器的计费方式、重置日与续费信息">
  <img src="docs/screenshots/network.png" width="400" alt="选中丢包高峰后查看对应节点的延迟、丢包率和 P95">
</p>

### 连接与管理

按面板设置选择[访问方式](docs/guide.md#开始使用)。管理员可以在[管理页](docs/guide.md#管理)维护服务器、调整探测与通知设置，查看 Cloudflare 账号用量。

<p align="center">
  <img src="docs/screenshots/connection.png" width="400" alt="连接页支持只读口令和自定义 User-Agent，管理员可查看站点访问权限">
  <img src="docs/screenshots/admin.png" width="400" alt="管理员可维护服务器、修改站点设置并查看 Cloudflare 账号用量">
</p>

## 数据与权限

- 监控数据直接来自你配置的面板。Pulse 在前台同步，优先使用 WebSocket，并合并重复历史请求。请求会计入面板所用服务的用量。
- 连接信息与登录令牌保存在本机钥匙串。Pulse 不保存管理员密码。只想查看时可以使用访客或只读身份。
- 登录后出现「管理」标签。保存配置、增删服务器会直接修改所连面板。Cloudflare 用量需要在面板后台配置读取权限。

详见[数据与隐私](docs/guide.md#数据与隐私)。提交问题时，请移除面板地址、账号、口令、令牌等敏感信息。

## 从源码构建

项目使用 SwiftUI、Swift Charts 和 SwiftPM，无第三方运行时依赖。可在配置好 iPhoneOS SDK 和 xtool 的环境中运行以下命令。

```bash
swift test
xtool dev build -c release --ipa
```

未签名的 arm64 安装包位于 `xtool/Pulse.ipa`。[构建环境与模拟器说明](docs/guide.md#构建)

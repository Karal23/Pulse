# Pulse

Pulse 是一个简体中文的原生 iPhone 客户端，用 SwiftUI 和 Swift Charts 查看 CF-Server-Monitor 面板。最低系统为 iOS 26.0，无第三方依赖。

## 使用

1. 填写面板首页的域名或 HTTPS 地址。反向代理有路径前缀时请保留前缀。公开面板可以留空口令，私有面板请填站点配置的只读 App 口令。
2. 首页把离线和需关注的服务器排在置顶项之前。点「离线」或「需关注」筛选，再点一次恢复全部。实时更新时保留行的位置，下拉刷新会重新排序。导航栏可搜索名称、地区和分组，或按分组、置顶和状态筛选。
3. 每台在线服务器同时显示 CPU、内存、磁盘、上下行速率和各线路的延迟。有异常时，名称下方会列出原因。向右轻扫可置顶。有延迟记录时，长按可预览同一时段、同一量程的各条线路。轻点服务器或在长按菜单中选「查看详情」进入详情。
4. 详情把丢包严重的线路排在前面，可以同时展开多张趋势图。横拖任意曲线、轻点大图或点「峰值」，所有指标会对齐到同一次采样。松手后可以上下滚动对照，点「回到最新」恢复实时读数。使用辅助字号时可在顶部菜单切换时段，点「最新」结束回看。使用旁白时，在指标上向下或向上轻扫可逐个切换采样。
5. 公开访问支持最近 1、6、24 小时。填写口令后可请求 7 天历史，实际权限由面板决定。切换时间范围会回到最新读数。
6. 轻点齿轮修改地址、更新口令或移除本机配置。一次连接一个面板。新配置读取成功后才替换旧配置。切换地址会清空原口令，连接不同面板后重置置顶记录。

## 数据与隐私

- 使用 `GET /api/servers`、`GET /api/history/all` 和 `wss://…/api/ws`。仅订阅列表接口返回的服务器 ID，超过 500 台时改用轮询。App 口令通过 `X-App-Password` 请求头发送，无需管理员账号。客户端拒绝重定向。
- 公开面板在口令有误时也可能返回公开列表。如果看不到隐藏服务器，或读取 7 天历史时提示权限不足，请在设置中核对只读 App 口令。
- 地址、口令和置顶 ID 一起保存在本机钥匙串。监控数据仅在内存中使用。移除面板只清除本机配置。更换签名团队或包标识可能导致无法读取旧配置。
- 前台订阅实时数据，约每分钟校准一次列表。未收到实时数据时约每 15 秒刷新，支持下拉刷新。历史图表在查看时每分钟刷新。网络故障会提示数据未更新，权限被拒时隐藏原有列表。
- 按后端规则，距离上次上报不足 5 分钟为在线。未启用或缺失的监测值不算作零。趋势按采样时间绘制，明显断档会断开。比历史记录更新的实时测量用独立圆点表示。平均与峰值取自显示的采样点。
- 「需关注」是本机筛选条件。在线服务器的 CPU、内存或磁盘使用率达到 90%，或任一线路丢包率大于零时，该服务器计入一次。此判断不会修改面板的告警设置。
- 首页的上、下两条曲线共用量程，分别表示在线服务器的上传和下载总速率。右端为最新值，保留最近 60 秒的观测，每秒最多一个点。长按预览只使用列表已有的延迟记录。进入详情后才请求单台服务器的历史。

## 构建

本项目使用 SwiftPM 和 xtool。开发环境为 Swift 6.4.4、xtool 1.24.0、iPhoneOS / iPhoneSimulator SDK 27.1。测试设备为项目隔离的 x86Sim iPhone 18 Pro，运行 iOS 27.3。

```bash
swift package dump-package >/dev/null
swift test
xtool dev build -c release --ipa
python3 ~/.codex/skills/ios-development/scripts/check-unsigned-ipa.py xtool/Pulse.ipa
```

输出为未签名的 arm64 iPhoneOS 包 `xtool/Pulse.ipa`，默认包标识为 `cc.pulsemonitor.Pulse`。签名时请确保应用可以访问自身的钥匙串。更新时请沿用相同的签名团队、包标识与钥匙串访问权限。

## 模拟器验证

调试模拟器通过 URLProtocol 提供合成数据，使用单独的 `.sim` 包标识和测试钥匙串。测试会修改并清除该模拟器中的测试面板。真机发布包不包含这些数据。

```bash
x86sim wsl start
skill="$HOME/.codex/skills/ios-development"
run="$(python3 "$skill/scripts/ui_evidence.py" begin pulse)"
Scripts/simulator.sh "$run"
Scripts/ui-tests.sh "$run"
```

可在连接页使用 `pulse.test`、`private.test`（模拟口令为 `sample`）、`empty.test`、`quiet.test`、`slow.test`、`denied.test` 或 `offline.test`，分别检查公开访问、私有访问、空列表、无历史、慢连接、拒绝访问和服务错误。使用 `healthy.test` 检查全部在线且无异常的状态，用 `live.test` 检查连续更新、三条自定义线路、高负载和全丢包。

对照实际界面、辅助功能元素与 `$run/results` 下的结果后，用技能的 `ui_evidence.py review` 记录简要结论并清理通过的检查。用完自行启动的设备后执行 `x86sim wsl stop`。

## 界面取舍

依据 [Apple HIG](https://developer.apple.com/design/human-interface-guidelines) 和 [Designing for iOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ios)，概览采用单一导航栈，保留原生滑动返回、行操作、搜索和设置表单。图表按 [Charts](https://developer.apple.com/design/human-interface-guidelines/charts) 提供概要数值和可拖动的采样标记。状态同时使用文字、形状与颜色，适配深色模式、动态字体和减弱动态效果。

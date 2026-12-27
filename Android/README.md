# Pulse · Android

从 [GitHub Releases](https://github.com/Karal23/Pulse/releases/latest) 下载已签名的 APK，支持 Android 9 及以上的 arm64-v8a 和 x86_64 设备。正式版的应用标识是 `cc.pulsemonitor.pulse`，可以和 Pulse Lab 并存。首次安装要重新添加面板，使用中的自定义主题可从 Pulse Lab 导出后导入。

界面使用 [Kotlin 和 Jetpack Compose](https://developer.android.com/compose)，保留 iPhone 版的页面结构、卡片比例、指标颜色、图表交互和可收起的浮动导航。字体、输入法、返回手势、文件选择器和部分弹窗由 Android 系统提供。

![Nezha Zero 演示数据下的 Android 浅色总览和深色单机详情](../docs/screenshots/nezha-zero/android.webp)

[查看 iPhone 与 Android 双端对照](../docs/screenshots/platforms.webp)

## 可以体验什么

- 自行添加 CF-Server-Monitor、Komari、极简探针、[Lite 2.4.0](https://github.com/nuomiiiii/Lite/releases/tag/2.4.0) 和 [Nezha Zero v0.20.29](https://github.com/railzen/nezha-zero/releases/tag/v0.20.29)，切换访客与登录身份，或在「全部面板」汇总。面板凭据单独存储，使用 Android Keystore 保护本机密钥。
- 在总览查看流量、到期和需要关注的主机。按指标对比服务器，从线路页选中时段后进入单机，查看同一时刻的延迟、丢包、CPU、内存和网速。具体数据取决于面板与访问权限。
- [Nezha Zero](../docs/guide.md#接入-nezha-zero) 支持访客、查看密码、API Token 以及 V1 账号登录。可查看实时资源、累计收发和最近 24 小时的线路延迟。V1 还可按面板配置显示流量规则及套餐到期日。所有身份均为只读。
- 「外观」和设置中提供[主题与布局](../Themes/README.md)，直接粘贴 GitHub 公开仓库地址即可导入。也可以和 iPhone 版交换本地主题文件。
- 登录有管理权限的单个面板后，可编辑站点、添加和编辑服务器，或在服务器行末菜单中确认删除。访客和「全部面板」不显示管理入口。保存会实际修改所连接的面板，请优先使用测试环境。
- CF 支持服务器排序、Cloudflare 用量、上报时段、探测地址、流量与到期提醒、离线及资源告警。通知沿用站点已有渠道，App 只显示渠道和访问保护状态，不提供通知密钥及只读口令的修改入口。
- Komari、Lite 和极简探针支持给单台服务器分配或取消面板中已有的探测任务。

当前已在 Android API 36 的 x86_64 隔离模拟器上验证主要界面与测试数据。arm64 已交叉编译，尚未在实体手机上验收。已发布 iOS 版的线上验证结果不能直接视为 Android 的兼容性承诺。

## 构建

已在 Linux / WSL 使用以下环境构建。Gradle Wrapper 固定为 8.13，Android Gradle Plugin 为 8.10.1，Kotlin 为 2.1.21。

1. 安装 JDK 21、Android SDK Platform 36、Build Tools 35.0.0、Platform Tools 和 NDK r30（30.0.16248370）。设置 `JAVA_HOME`、`ANDROID_HOME` 和 `ANDROID_NDK_HOME`，其中最后一个指向 NDK 版本目录。
2. 安装 Swift 6.4.4 和匹配的 [Swift SDK for Android](https://www.swift.org/documentation/articles/swift-sdk-for-android-getting-started.html)。按 SDK 指引在设置 NDK 环境变量后运行一次包内的 `swift-android/scripts/setup-android-sdk.sh`。若安装在自定义目录，用 `SWIFT_SDKS_PATH` 指向包含 `.artifactbundle` 的文件夹。
3. 从仓库根目录执行以下命令。Gradle 会调用 [原生库构建脚本](../Scripts/android-core.sh) 编译 Swift，无需手工复制动态库。

```sh
cd Android
./gradlew testDebugUnitTest lintDebug assembleDebug
```

生成的 `build/outputs/apk/debug/Pulse-debug.apk` 使用调试签名，应用标识为 `cc.pulsemonitor.pulse.experiment`。默认包含两个架构。只测试单个架构可添加 `-Ppulse.abis=x86_64` 或 `-Ppulse.abis=arm64-v8a`。执行 `./gradlew assembleRelease` 生成不带演示面板的未签名 APK。

## 隔离验证

只连接一台专用于测试的 Android 模拟器，执行 `./gradlew -Ppulse.abis=x86_64 connectedDebugAndroidTest`。共享核心的测试在仓库根目录运行 `swift test`。Android 测试会通过 JNI 调用实际编译的 Swift 库。

调试版连接页可以直接输入下表中的保留测试域名，不需要部署服务。在本地验收时请使用模拟数据，不要填入真实面板或凭据。

| 地址 | 用途 |
| --- | --- |
| `fleet.test` | CF 六台服务器，含线路、流量与到期记录 |
| `komari.test` | Komari 监控数据 |
| `lite.test` | Lite 监控数据、线路、重置与续费信息 |
| `hub.test` | 极简探针监控数据 |
| `nezha.test` | Nezha Zero 公开面板、延迟、周期流量和到期日 |
| `nz-lock.test` | Nezha Zero 私有面板，查看密码或 API Token 均可使用演示值 `sample` |
| `forty.test` | 长列表与分组 |
| `change.test` | 告警变化和滚动位置 |

要离线体验主题导入，可以在调试版的「GitHub 仓库地址」中输入 `github.test/lab/orbit`（单个主题）或 `github.test/lab/collection`（多个主题）。这两个地址只使用本机的演示响应。

## 两端如何共享代码

[PulseCore](../Sources/PulseCore/) 和 [Monitor](../Sources/Pulse/Monitor.swift) 负责五种探针协议、鉴权、实时数据、刷新与统计。[Android 适配层](../Sources/Pulse/Android/) 通过 JNI 向 Kotlin 提供页面所需的数据。主题导入、预览与导出使用独立的校验入口，不会读取面板配置。两种构建都使用优化后的 Swift 库，只有调试构建为 Swift 打开演示数据。

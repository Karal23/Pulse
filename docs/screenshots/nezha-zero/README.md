# Pulse · Nezha Zero

[首页](../../../README.md) · [接入指南](../../guide.md#接入-nezha-zero) · [CF](../cf-server-monitor/) · [Komari](../komari/) · [极简探针](../monitor/) · [Lite](../lite/) · [主题](../themes/)

Pulse 7.1.0 · [Nezha Zero v0.20.29](https://github.com/railzen/nezha-zero/releases/tag/v0.20.29) · iPhone 与 Android 模拟器演示数据

## 集群总览与单机详情

五台在线，一台离线。东京节点还剩 183 GB，29 天后到期。进入单机详情，可以同时查看实时资源、上下行速度和三个探测点的延迟。

![总览与东京节点的资源、网速及线路](overview.webp)

## 资源热力表与 CPU 排名

每行代表一台服务器。先按颜色比较 CPU、内存和磁盘，再点 CPU 查看已用核数和剩余核数。

![六台服务器的资源对比与 CPU 排名](comparison.webp)

## 流量余量与套餐到期

示例面板开启了 V1 兼容接口，并提供周期流量规则和套餐备注。东京节点的规则限额为 500 GB，已用 317 GB。累计收发单独统计。

![按到期日比较各台余量及东京节点的流量周期与续费信息](plans.webp)

## 线路延迟与 P95

香港节点的广州联通线路延迟升高。点进这条线路，切到 6 小时，可查看中位数与 P95。回看只改变延迟读数，网速与资源保持实时。

![各台服务器的线路与香港节点的延迟分布](network.webp)

## 连接与只读登录

支持[自动识别与手动选择](../connection.webp)。公开面板可直接连接。私有面板可使用查看密码或 API Token，账号登录需要 V1 兼容接口及密码登录权限。

![连接 Nezha Zero 面板和选择登录方式](access.webp)

## 手帐主题与卡片定位

[极光手帐](../themes/) 把流量卡片排在资源之前。从总览点在线台数可直接跳到资源卡片。只有延迟读数的线路会显示最高延迟。

![手帐主题的双列节点卡片与对比页中的资源表](theme.webp)

## Android

![Android 浅色总览与深色单机详情](android.webp)

[在 iPhone 和 Android 上查看同一个面板](../platforms.webp)

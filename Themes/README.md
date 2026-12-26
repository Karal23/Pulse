# Pulse 主题

在连接页的「外观」或已连接面板的设置里打开「主题与布局」，**粘贴 GitHub 公开仓库地址，点「导入」**。只有一个主题时立即应用，多个主题时选一个。可以当场撤销，失败时保留原来的主题。下次启动直接使用本机保存的内容。

## 分享自己的主题

1. 从「Pulse」「青屿」「暮光」「星轨」任选一个起点。点「自定义」可调整总览、对比和单机页，预览使用演示读数。点「应用」保留修改。
2. 点「导出主题」，将导出的 `.pulsetheme` 文件放在 GitHub 公开仓库的默认分支根目录，分享仓库地址即可。也可以直接使用 [星轨示例](Orbit.pulsetheme) 或 [青屿示例](Lagoon.pulsetheme)。
3. 如果要分享一组主题，把文件放在同一目录。Pulse 先找根目录里的 `*.pulsetheme` 和 `theme.json`，找不到时再查 `Themes/`。也支持指定目录或主题文件的 GitHub 链接。无需提供账号或令牌。

导入只在手动触发时访问 [GitHub Contents API](https://docs.github.com/en/rest/repos/contents)。Pulse 不发送面板凭据，也不保存仓库地址。要更新主题，重新导入即可。导入和应用的自定义主题保留最近 8 个，同名主题以最后一次为准。也可以用「本地文件」打开已下载的主题，预览后点「应用」。两端文件通用，系统、浅色和深色偏好各自保留。

## 文件格式

`.pulsetheme` 是不超过 32 KiB 的 UTF-8 JSON 文件。v1 需要下表所有字段，v2 额外需要 `style` 对象。两端使用同一份 [Swift 校验逻辑](../Sources/PulseCore/PulseTheme.swift)，拒绝额外字段、不支持的版本或重复的卡片。

| 字段 | 取值 |
| --- | --- |
| `version` | 整数 1 或 2 |
| `name` | 最多 32 个 Unicode 标量，允许字母、数字、组合标记、空格、下划线、连字符和间隔号 `·`，不能全为空格 |
| `light`、`dark` | 浅色和深色下的强调色，用 `#RRGGBB` 表示。与对应明暗背景的对比度至少为 4.5 比 1 |
| `radius` | 12 到 30 的整数，默认 22。不同卡片保留原有圆角差异 |
| `compact` | 布尔值，控制卡片间距和列表密度 |
| `home` | 总览顺序。必须有 `status` 在线状态，可选 `totals` 网速与用量、`plans` 流量与到期 |
| `comparison` | 对比页的三张主卡片，`resources` 资源、`plans` 流量与到期、`network` 实时网速各一次 |
| `detail` | 单机页的四组内容，`resources` 资源与网速、`lines` 线路、`plan` 流量与续费、`machine` 设备与系统各一次 |

### v2 的 style

| 字段 | 取值 |
| --- | --- |
| `layout` | 总览服务器卡片排列。单列 `list` 或双列 `grid`。屏幕较窄或系统字体较大时优先保留可读性，自动使用单列 |
| `gauge` | 主读数的比例条 `meter`、圆环 `ring` 或数字 `value` |
| `metrics` | 依次显示 1 至 3 个不同指标。处理器 `cpu`、内存 `memory`、磁盘 `disk`、交换空间 `swap`、已用流量比例 `quota`、磁盘繁忙度 `utilization` |
| `rows` | 按顺序显示网速 `speed`、线路 `lines`、剩余流量和到期时间 `plan`。可省略任意行或使用空数组，不能重复 |
| `comparison` | 资源对比用热力 `heat`、横条 `bars` 或数字 `numbers` |
| `history` | 趋势图用折线 `line`、面积 `area` 或阶梯 `step` |
| `surface` | 卡片用纯色 `plain`、微染 `tinted` 或描边 `outline` |
| `backdrop` | 背景用柔光 `glow`、纯色 `flat` 或极光 `aurora` |

例如，把单机页的 `lines` 移到第一位，打开服务器就先看线路。面板没提供的数据和当前身份无权查看的字段不会因为主题设置而出现。在线、故障、流量超额等状态保留原有语义颜色。

主题仅能选择和排列内置模块。文件中不含面板配置、身份信息或监控读数，不加载外部资源，也不执行脚本。

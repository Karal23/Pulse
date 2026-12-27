# Pulse 主题

在连接页的「外观」或已连接面板的设置里打开「主题与布局」，**粘贴 GitHub 公开仓库地址，点「导入」**。只有一个主题时立即应用，多个主题时选一个。可以当场撤销，失败时保留原来的主题。下次启动直接使用本机保存的内容。

## 分享自己的主题

1. 从「Pulse」「青屿」「暮光」「星轨」任选一个起点。点「自定义」可调整总览、对比和单机页，预览使用演示读数。点「应用」保留修改。
2. 点「导出主题」，将导出的 `.pulsetheme` 文件放在 GitHub 公开仓库的默认分支根目录，分享仓库地址即可。示例有 [青屿](Lagoon.pulsetheme)、[星轨](Orbit.pulsetheme) 和 [极光手帐](Pulse-Prism.pulsetheme)。
3. 如果要分享一组主题，把文件放在同一目录。Pulse 先找根目录里的 `*.pulsetheme` 和 `theme.json`，找不到时再查 `Themes/`。也支持指定目录或主题文件的 GitHub 链接。无需提供账号或令牌。

导入只在手动触发时访问 [GitHub Contents API](https://docs.github.com/en/rest/repos/contents)。Pulse 不发送面板凭据，也不保存仓库地址。要更新主题，重新导入即可。导入和应用的自定义主题保留最近 8 个，同名主题以最后一次为准。也可以用「本地文件」打开已下载的主题，预览后点「应用」。两端文件通用，系统、浅色和深色偏好各自保留。

## 文件格式

`.pulsetheme` 是不超过 32 KiB 的 UTF-8 JSON 文件。v1 需要下表所有字段，v2 增加 `style`，v3 在 `style` 内增加 `skin`。两端使用同一份 [Swift 校验逻辑](../Sources/PulseCore/PulseTheme.swift)，拒绝额外字段、不支持的版本或重复的卡片。已有的 v1、v2 文件可直接使用。

| 字段 | 取值 |
| --- | --- |
| `version` | 整数 1、2 或 3 |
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

### v3 的 style.skin

极光手帐的山、帐篷、猫和格纸都画在主题文件里。换掉图形、配色、字体和卡片顺序，可以用同一份 App 做出截然不同的界面。App 里的「自定义」可调整标题字体、边线和插画开关，导出时会保留原图形。主题不含面板配置、身份信息或监控读数，不加载外部资源，也不执行脚本。

把 `version` 改为 3 后，在 v2 的 `style` 中加入下面的 `skin` 对象即可试做一款带点阵背景的主题。v3 以 `page` 和可选的 `tile` 控制背景，保留 `backdrop` 字段。所有颜色对都按浅色、深色的顺序书写。

```json
{
  "font": "serif",
  "illustrations": true,
  "page": ["#F7F7FF", "#111325"],
  "card": ["#FFFFFF", "#1A1D33"],
  "ink": ["#231C49", "#F5F2FF"],
  "secondary": ["#5C5B77", "#BDBAD7"],
  "palette": [["#7050CF", "#AB96FF"], ["#189E97", "#54DEBB"]],
  "border": 1,
  "shadow": 0,
  "tint": 0.08,
  "tile": {
    "width": 20, "height": 20,
    "paths": [{"path": [[9, 10], [11, 10]], "stroke": "0", "width": 2, "opacity": 0.18}]
  }
}
```

| 必填字段 | 用途和限制 |
| --- | --- |
| `font` | 标题字体可选 `system`、`rounded`、`serif`、`handwritten`。读数使用系统字体。手写选项使用随 App 分发的 [小赖字体 v3.126](https://github.com/lxgw/kose-font/releases/tag/v3.126) 子集，已重命名，附 [OFL 1.1 许可](../Resources/Fonts/OFL.txt) |
| `page`、`card` | 页面和卡片底色，浅色相对亮度至少 0.70，深色至多 0.095 |
| `ink`、`secondary` | 正文和辅助文字颜色，在上述两种底色上对比度分别至少 4.5 比 1 和 3 比 1 |
| `palette` | 1 到 8 组颜色对，用于卡片、标题衬色和插画 |
| `border`、`shadow`、`tint` | 边线宽度 0 到 3，阴影偏移 0 到 4，微染卡片的着色强度 0 到 0.28 |
| `illustrations` | 布尔值，控制页首插画、卡片角标和离线插画 |

**自定义形状**可用 `frame` 画卡片轮廓、`mark` 画标题衬色和比例条、`ring` 画进度环。它们都是可选路径，坐标在 0 到 1 之间，每条最多 24 段（含起点）。轮廓最外侧 10% 的区域随圆角尺寸缩放。进度沿路径从起点绘制。

**插画**由 `width`、`height` 和 `paths` 组成。下面四处都可省略。每条路径的坐标以图形自身的宽高为界。

| 字段 | 出现位置 | 宽 × 高 | 路径上限 |
| --- | --- | --- | --- |
| `tile` | 背景重复单元 | 14–128 × 14–128 | 4 |
| `banner` | 连接页和总览顶部，超大字号时让位给读数 | 64–320 × 32–190 | 100 |
| `badge` | 服务器卡片右上角 | 10–68 × 4–18 | 20 |
| `offline` | 双列布局的离线卡片 | 32–240 × 16–128 | 64 |

`paths` 中每一项需要 `path` 和至少一个 `fill` 或 `stroke`。颜色可写 `ink`、`secondary`、`page`、`card`、`accent`、`tint`（当前卡片色）或调色板的字符串下标（从 `"0"` 起）。`width` 为线宽 0.25 到 6，`opacity` 为 0 到 1，有填充时只影响填充。用 `dark` 限定路径只在深色或浅色下显示，省略时两种模式都画。

每条路径从 `[x,y]` 起笔，后续每段依次给出零到两个控制点和终点，分别表示直线、二次曲线和三次曲线。控制点最多可越界 35%。背景每条路径最多 10 段，其余插画最多 48 段，均含起点。除背景外可设 `tilt` 为 −12 到 12 度。仅 `banner` 支持 `drift`（0 到 4）和路径上的 `floats: true`，用来让部分图案轻微浮动。

完整限制见 [ThemeSkin.swift](../Sources/PulseCore/ThemeSkin.swift)。建议先用本地文件预览浅色、深色和较大字号，确认数据和状态都清晰后再分享。

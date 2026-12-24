---
name: DataFlow
description: 在 Mac 上查找小红书笔记，阅读原帖和 Codex 分析。
colors:
  navigation-ground: "#0D0D0D"
  session-ground: "#121212"
  graphite: "rgb(8.3% 8.3% 8.7%)"
  reading-ground: "#1B1C1E"
  dock-ground: "#232426"
  dock-glass: "rgb(35 36 38 / 70%)"
  tool-glass: "rgb(35 36 38 / 44%)"
  tool-glass-dense: "rgb(35 36 38 / 65%)"
  tool-glass-contrast: "rgb(35 36 38 / 84%)"
  tool-supporting-ink: "rgb(255 255 255 / 88%)"
  tool-choice-selected: "rgb(255 255 255 / 15%)"
  tool-icon-hover: "rgb(255 255 255 / 11%)"
  tool-icon-active: "rgb(255 255 255 / 17%)"
  journey-glass: "rgb(35 36 38 / 38%)"
  white: "#ffffff"
  note-ink: "rgb(255 255 255 / 94%)"
  lead-ink: "rgb(255 255 255 / 88%)"
  reading-ink: "#c5cbd4"
  time-ink: "#e7c698"
  clock-ink: "#d1c0f3"
  transfer-ink: "#a6cdc4"
  disclosure-ink: "#b4b9c2"
  solar-ink: "#ffbc72"
  calendar-solar-ink: "#ffd6a2"
  citation-fill: "rgb(255 255 255 / 10%)"
  quiet: "rgb(255 255 255 / 68%)"
  metadata: "rgb(255 255 255 / 76%)"
  separator-line: "rgb(255 255 255 / 14%)"
  focus-ink: "rgb(68% 84% 100%)"
  primary: "rgb(255 255 255 / 97%)"
  primary-hover: "rgb(255 255 255 / 88%)"
  primary-pressed: "rgb(255 255 255 / 72%)"
  surface: "rgb(255 255 255 / 5%)"
  secondary: "rgb(255 255 255 / 8%)"
  selected: "rgb(255 255 255 / 12%)"
  hover: "rgb(255 255 255 / 15%)"
  pressed: "rgb(255 255 255 / 22%)"
  search: "rgb(255 255 255 / 6.8%)"
  search-focus: "rgb(255 255 255 / 9.5%)"
  search-stroke: "rgb(255 255 255 / 16%)"
  search-stroke-focus: "rgb(255 255 255 / 55%)"
  search-stroke-busy: "rgb(255 255 255 / 13.5%)"
  media-overlay: "rgb(0 0 0 / 52%)"
  rim-cyan: "rgb(20% 85% 94%)"
  rim-blue: "rgb(30% 48% 98%)"
  rim-violet: "rgb(64% 38% 94%)"
typography:
  headline: {fontFamily: "-apple-system, system-ui", fontSize: "24pt", fontWeight: 500}
  headline-compact: {fontFamily: "-apple-system, system-ui", fontSize: "21pt", fontWeight: 500}
  reader-title: {fontFamily: "-apple-system, system-ui", fontSize: "22pt", fontWeight: 500}
  panel-heading: {fontFamily: "-apple-system, system-ui", fontSize: "20pt", fontWeight: 600}
  title: {fontFamily: "-apple-system, system-ui", fontSize: "15.5pt", fontWeight: 400}
  topic-expanded: {fontFamily: "-apple-system, system-ui", fontSize: "23pt", fontWeight: 500}
  topic: {fontFamily: "-apple-system, system-ui", fontSize: "20pt", fontWeight: 500}
  topic-compact: {fontFamily: "-apple-system, system-ui", fontSize: "18pt", fontWeight: 500}
  item-heading: {fontFamily: "-apple-system, system-ui", fontSize: "16pt", fontWeight: 500}
  item-heading-wide: {fontFamily: "-apple-system, system-ui", fontSize: "17pt", fontWeight: 500}
  timeline-clock: {fontFamily: "-apple-system, system-ui", fontSize: "21pt", fontWeight: 500}
  timeline-clock-vertical: {fontFamily: "-apple-system, system-ui", fontSize: "17pt", fontWeight: 500}
  calendar-solar: {fontFamily: "-apple-system, system-ui", fontSize: "13pt", fontWeight: 500}
  citation: {fontFamily: "ui-rounded, -apple-system, system-ui", fontSize: "10.5pt", fontWeight: 400}
  dock: {fontFamily: "-apple-system, system-ui", fontSize: "13.5pt", fontWeight: 400}
  search: {fontFamily: "-apple-system, system-ui", fontSize: "16.5pt", fontWeight: 400}
  summary: {fontFamily: "-apple-system, system-ui", fontSize: "16.5pt", fontWeight: 400}
  body: {fontFamily: "-apple-system, system-ui", fontSize: "15pt", fontWeight: 400}
  body-small: {fontFamily: "-apple-system, system-ui", fontSize: "14pt", fontWeight: 400}
  editor: {fontFamily: "-apple-system, system-ui", fontSize: "14.5pt", fontWeight: 400}
  label: {fontFamily: "-apple-system, system-ui", fontSize: "13.5pt", fontWeight: 500}
  tool-label: {fontFamily: "-apple-system, system-ui", fontSize: "14.5pt", fontWeight: 500}
  action: {fontFamily: "-apple-system, system-ui", fontSize: "15pt", fontWeight: 500}
  metadata: {fontFamily: "-apple-system, system-ui", fontSize: "13pt", fontWeight: 400}
  hint: {fontFamily: "-apple-system, system-ui", fontSize: "12.5pt", fontWeight: 400}
  count: {fontFamily: "-apple-system, system-ui", fontSize: "23pt", fontWeight: 300}
  navigation: {fontFamily: "-apple-system, system-ui", fontSize: "16pt", fontWeight: 500}
  navigation-selected: {fontFamily: "-apple-system, system-ui", fontSize: "16pt", fontWeight: 600}
rounded:
  rail-button: "8pt"
  search-tab: "6pt"
  search-field: "12pt"
  citation: "5pt"
  thumbnail: "9pt"
  group: "10pt"
  cover: "12pt"
  row: "14pt"
  layout-choice: "17pt"
  calendar: "27pt"
  capsule: "50%"
spacing:
  detail: "4pt"
  choice: "6pt"
  tile: "8pt"
  control: "10pt"
  search: "11pt"
  toolbar: "12pt"
  directory: "13pt"
  row: "14pt"
  column: "15pt"
  section: "16pt"
  pane: "18pt"
  stack: "22pt"
  panel: "24pt"
  pane-gap: "32pt"
  pane-gap-wide: "42pt"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.graphite}"
    typography: "{typography.label}"
    rounded: "{rounded.capsule}"
    padding: "0pt 15pt"
    height: "34pt"
  button-primary-hover: {backgroundColor: "{colors.primary-hover}"}
  button-primary-pressed: {backgroundColor: "{colors.primary-pressed}"}
  button-secondary:
    backgroundColor: "{colors.secondary}"
    textColor: "{colors.white}"
    typography: "{typography.label}"
    rounded: "{rounded.capsule}"
    padding: "0pt 15pt"
    height: "34pt"
  button-subtle:
    textColor: "{colors.quiet}"
    typography: "{typography.label}"
    rounded: "{rounded.capsule}"
    padding: "0pt 10pt"
    height: "34pt"
  button-secondary-hover: {backgroundColor: "{colors.hover}"}
  button-secondary-pressed: {backgroundColor: "{colors.pressed}"}
  choice-selected:
    backgroundColor: "{colors.selected}"
    textColor: "{colors.white}"
    typography: "{typography.label}"
    rounded: "{rounded.capsule}"
    padding: "0pt 10pt"
    height: "34pt"
  search-field:
    backgroundColor: "{colors.search}"
    typography: "{typography.search}"
    rounded: "{rounded.search-field}"
    height: "48pt"
    padding: "7pt 7pt 7pt 14pt"
  search-field-compact:
    backgroundColor: "{colors.search}"
    typography: "{typography.body}"
    rounded: "{rounded.search-field}"
    height: "42pt"
    padding: "6pt 6pt 6pt 12pt"
  search-field-focus: {backgroundColor: "{colors.search-focus}"}
  search-progress: {size: "116pt"}
  search-progress-compact: {size: "37pt"}
  search-submit:
    textColor: "{colors.graphite}"
    backgroundColor: "{colors.white}"
    size: "34pt"
    rounded: "{rounded.capsule}"
  search-submit-compact: {size: "30pt"}
  search-mode-icon: {size: "18pt", textColor: "{colors.white}"}
  search-mode-icon-compact: {size: "16pt", textColor: "{colors.white}"}
  workspace-rail: {width: "48pt", backgroundColor: "{colors.navigation-ground}"}
  workspace-rail-button: {size: "36pt", rounded: "{rounded.rail-button}"}
  workspace-sidebar: {width: "220pt", backgroundColor: "{colors.session-ground}"}
  workspace-record: {height: "32pt", rounded: "{rounded.search-tab}"}
  workspace-tab: {rounded: "{rounded.search-tab}"}
  workspace-tab-active: {backgroundColor: "{colors.selected}"}
  workspace-navigation:
    typography: "{typography.navigation}"
    rounded: "{rounded.capsule}"
    width: "256pt"
    height: "50pt"
  workspace-navigation-selected: {typography: "{typography.navigation-selected}", textColor: "{colors.white}"}
  workspace-tools: {rounded: "{rounded.capsule}"}
  tool-icon-hover: {backgroundColor: "{colors.tool-icon-hover}", textColor: "{colors.white}", rounded: "{rounded.capsule}"}
  tool-icon-active: {backgroundColor: "{colors.tool-icon-active}", textColor: "{colors.white}", rounded: "{rounded.capsule}"}
  tool-layout: {backgroundColor: "{colors.tool-glass}", width: "342pt", height: "106pt", padding: "{spacing.control}"}
  tool-layout-choice: {rounded: "{rounded.layout-choice}"}
  tool-layout-symbol: {width: "44pt", height: "30pt"}
  tool-recent: {backgroundColor: "{colors.tool-glass-dense}", width: "638pt"}
  tool-recent-row: {typography: "{typography.action}", height: "63pt", rounded: "{rounded.row}", padding: "0pt 9pt 0pt 14pt"}
  tool-recent-field: {width: "230pt", height: "34pt", rounded: "{rounded.capsule}", padding: "0pt 13pt"}
  tool-settings: {backgroundColor: "{colors.tool-glass-dense}", width: "718pt", padding: "0pt 24pt"}
  tool-heading: {typography: "{typography.headline-compact}", textColor: "{colors.white}"}
  tool-setting-label: {typography: "{typography.tool-label}", width: "98pt"}
  tool-setting-hint: {typography: "{typography.hint}", textColor: "{colors.tool-supporting-ink}"}
  tool-choice: {typography: "{typography.dock}", textColor: "{colors.tool-supporting-ink}", rounded: "{rounded.capsule}", padding: "0pt 11pt", height: "32pt"}
  tool-choice-selected: {typography: "{typography.label}", backgroundColor: "{colors.tool-choice-selected}", textColor: "{colors.white}"}
  tool-target-field: {width: "54pt", height: "30pt", rounded: "{rounded.capsule}"}
  tool-more: {backgroundColor: "{colors.tool-glass}", width: "222pt", height: "136pt", padding: "{spacing.search}"}
  tool-more-row: {typography: "{typography.body-small}", height: "38pt", padding: "0pt 12pt"}
  tool-contrast: {backgroundColor: "{colors.tool-glass-contrast}"}
  tool-solid: {backgroundColor: "{colors.dock-ground}"}
  result-dock: {backgroundColor: "{colors.dock-glass}", typography: "{typography.dock}", rounded: "{rounded.capsule}", padding: "0pt 10pt", height: "49pt"}
  result-dock-solid: {backgroundColor: "{colors.dock-ground}"}
  dock-button: {typography: "{typography.dock}", rounded: "{rounded.capsule}", padding: "0pt 10pt", height: "33pt"}
  note-tabs: {typography: "{typography.body}", textColor: "{colors.quiet}", padding: "9pt 0pt"}
  note-cover: {rounded: "{rounded.cover}"}
  note-title: {typography: "{typography.title}", textColor: "{colors.note-ink}", padding: "0pt 2pt"}
  note-metadata: {typography: "{typography.metadata}", textColor: "{colors.metadata}", padding: "0pt 2pt"}
  note-avatar: {size: "21pt", rounded: "{rounded.capsule}"}
  source-thumbnail: {width: "65pt", rounded: "{rounded.thumbnail}"}
  insight-sidebar: {backgroundColor: "{colors.reading-ground}"}
  insight-topic: {typography: "{typography.topic}", textColor: "{colors.white}"}
  insight-topic-compact: {typography: "{typography.topic-compact}", textColor: "{colors.white}"}
  insight-topic-expanded: {typography: "{typography.topic-expanded}", textColor: "{colors.white}"}
  insight-lead: {typography: "{typography.body}", textColor: "{colors.lead-ink}"}
  insight-lead-expanded: {typography: "{typography.summary}", textColor: "{colors.lead-ink}"}
  section-heading: {typography: "{typography.topic-compact}", textColor: "{colors.focus-ink}"}
  section-heading-wide: {typography: "{typography.topic}", textColor: "{colors.focus-ink}"}
  item-heading: {typography: "{typography.item-heading}", textColor: "{colors.white}"}
  item-heading-wide: {typography: "{typography.item-heading-wide}", textColor: "{colors.white}"}
  item-detail: {typography: "{typography.body-small}", textColor: "{colors.reading-ink}"}
  item-detail-wide: {typography: "{typography.body}", textColor: "{colors.reading-ink}"}
  comparison-heading: {typography: "{typography.body-small}", textColor: "{colors.time-ink}"}
  source-count: {backgroundColor: "{colors.citation-fill}", textColor: "{colors.reading-ink}", typography: "{typography.citation}", rounded: "{rounded.citation}", padding: "0pt 4pt"}
  source-count-hover: {backgroundColor: "{colors.pressed}", textColor: "{colors.white}"}
  map-preview: {height: "182pt", rounded: "{rounded.cover}"}
  map-preview-compact: {height: "130pt", rounded: "{rounded.cover}"}
  roadbook-clock: {textColor: "{colors.clock-ink}", typography: "{typography.metadata}"}
  roadbook-transfer: {textColor: "{colors.transfer-ink}", typography: "{typography.metadata}"}
  roadbook-disclosure: {textColor: "{colors.disclosure-ink}", typography: "{typography.hint}"}
  roadbook-solar: {textColor: "{colors.solar-ink}", typography: "{typography.hint}"}
  journey-actions: {padding: "16pt 6pt 18pt", height: "80pt"}
  journey-action: {backgroundColor: "{colors.journey-glass}", textColor: "{colors.white}", typography: "{typography.action}", rounded: "{rounded.capsule}", padding: "0pt 8pt", height: "46pt"}
  journey-action-solid: {backgroundColor: "{colors.dock-ground}"}
  journey-action-symbol: {size: "22pt"}
  planning-date: {rounded: "{rounded.capsule}", height: "36pt", padding: "0pt 15pt"}
  planning-calendar: {width: "316pt", rounded: "{rounded.calendar}", padding: "{spacing.pane}"}
  calendar-solar: {textColor: "{colors.calendar-solar-ink}", typography: "{typography.calendar-solar}"}
  timeline-clock: {textColor: "{colors.clock-ink}", typography: "{typography.timeline-clock}"}
  timeline-clock-vertical: {textColor: "{colors.clock-ink}", typography: "{typography.timeline-clock-vertical}"}
  timeline-node: {size: "17pt", rounded: "{rounded.capsule}"}
  daylight-rail-horizontal: {height: "11pt", rounded: "{rounded.capsule}"}
  daylight-rail-vertical: {width: "9pt", rounded: "{rounded.capsule}"}
  map-reveal-cue: {textColor: "{colors.disclosure-ink}", typography: "{typography.body-small}"}
  map-reveal-cue-compact: {textColor: "{colors.disclosure-ink}", typography: "{typography.hint}"}
  plan-review-bar: {height: "62pt", padding: "0pt 24pt"}
  plan-review-bar-error: {height: "76pt"}
  plan-review-expanded: {backgroundColor: "{colors.dock-ground}"}
  group-row: {rounded: "{rounded.group}", padding: "9pt 10pt"}
  overview-count: {typography: "{typography.count}"}
  collection-row: {rounded: "{rounded.row}", padding: "{spacing.row}"}
  editor:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.cover}"
    typography: "{typography.editor}"
  panel: {backgroundColor: "{colors.graphite}", padding: "{spacing.panel}"}
  divider: {backgroundColor: "{colors.separator-line}", height: "1pt"}
---

# DataFlow 设计规范

## Overview

**原生多标签工作区**

1.6.2 用 SwiftUI 移植 [Paradev](https://github.com/ParadevAI/Paradev) 的图标栏、记录栏和标签栏。仅复用界面，搜索、分析和草稿仍由 DataFlow 管理。无需 Paradev 或 Electron 运行时。授权见 [MIT 许可声明](Resources/Paradev-LICENSE.txt)。

沿用 Stillroom 的玻璃工具组和 Arcspot 的焦点过渡与等待动效。浏览时保留封面比例和原色。点开笔记后，封面在原窗口内展开。返回后可以接着浏览。

本文记录 DataFlow 的实际用法。新应用的取舍与验收见 [macOS 应用设计开发基准](Design/macOS-App-Guide.md)。

**主要特征**

- 宽窗口在左侧切换搜索、草稿、规划。按日期查看记录，顶部标签切换已打开的搜索。
- 窄窗口在系统标题栏中显示三个页签。两种布局共用快捷键和搜索记录。
- 右侧四项工具从同一块液态玻璃原位展开，阅读位置和地图留在原处。
- 笔记按封面比例和标题高度排成瀑布流。
- 结果操作浮在笔记区底部，查找和多选共用同一条工具栏。
- Codex 按问题组合分析内容和地图，点数字角标可查看来源。
- 路书按站列出攻略，底部的规划按钮等宽等高，整组居中。存入规划后，时间轴随当地天色变化。

## Colors

### Primary

白色用于主操作、分析主题和条目标题。主要按钮以近白色填充，配石墨灰字。封面下的标题用 `note-ink`，分析导语用 `lead-ink`。

### Secondary

浅蓝色 `focus-ink` 标明章节与路书标题、选中地点和多选笔记。暖沙色 `time-ink` 用于关键数字、对比表头、用餐标记和异常提示。蓝灰色 `reading-ink` 用于解释、表格内容与来源数字。

**行程配色** 淡紫色 `clock-ink` 标明时刻、时段和分析时间线节点。青绿色 `transfer-ink` 标明交通方式与路程。浅灰色 `disclosure-ink` 用于展开、收起和滚动提示。暖橙色 `solar-ink` 标明各站预计日出与日落。月历底部改用更亮的杏色 `calendar-solar-ink`。

### Neutral

图标栏与窗口底色用 `navigation-ground`，记录栏用 `session-ground`，笔记区用 `graphite`，解读与阅读侧栏用 `reading-ground`。笔记作者和点赞数使用 `metadata`，辅助说明使用 `quiet`。章节和表格内用 1 pt 的 `separator-line`。读取异常用系统橙色，输入错误用系统红色，并附具体说明。

**边光** 指针靠近导航或移入收起的工具组时出现边光，移开后淡出。搜索框背后的柔光只在处理请求时出现。

**玻璃上的文字** 搜索记录的问题、时间、篇数和设置说明用 `tool-supporting-ink`。检查浅色地图和明亮照片上的文字。稳定深底上的辅助文字沿用 `quiet`。

## Typography

界面使用 macOS 系统字体，中文随系统匹配。来源数字用圆体常规字。沿用原生行高，下列间距为 SwiftUI 额外行距。

| 用途 | 字号与字重 | 排版 |
| --- | --- | --- |
| 搜索结果与列表标题 | 24 pt 中等，紧凑结果标题 21 pt 中等 | 结果标题只显示一行主题 |
| 笔记标题 | 瀑布流 15.5 pt 常规，阅读页 22 pt 中等 | 最多两行与三行，行距 3 pt 与 4 pt |
| 分析主题 | 紧凑 18 pt，常规 20 pt，展开 23 pt，均为中等 | 最多三行，行距 4 pt，操作放不下时独占上行 |
| 章节与条目标题 | 侧栏 18 pt 与 16 pt，展开 20 pt 与 17 pt，均为中等 | 章节留白，条目紧接来源角标 |
| 右侧与展开后的导语 | 15 pt 与 16.5 pt 常规 | 行距 6 pt 与 7 pt，可选取 |
| 分析说明 | 侧栏 14 pt，展开 15 pt，均为常规 | 行距 5 pt 与 6 pt，表格固定 14 pt |
| 路书 | 标题 22 pt，站名 17 pt，紧凑时分别为 18 pt 和 16 pt，均为中等 | 时刻用 13 pt 等宽数字，攻略用 14.5 pt 常规，紧凑时用 13.5 pt |
| 规划时间轴 | 横排时刻 21 pt，站名 18 pt，竖排两者均为 17 pt，均为中等 | 时刻用等宽数字，竖排靠右对齐。站名默认白色，选中后用浅蓝色 |
| 正文与评论 | 15 pt 与 14 pt 常规 | 行距分别为 7 pt 和 5 pt |
| 操作与说明 | 底栏 13.5 pt 常规，胶囊按钮 13.5 pt 中等，说明 13 pt 或 12.5 pt 常规 | 操作单行，说明允许换行 |
| 标题栏工具 | 记录与设置标题 21 pt 中等，设置标签 14.5 pt 中等，选项 13.5 pt 常规 | 选中项改用中等字重，说明 12.5 pt，可换行 |
| 记录与路书操作 | 记录标题与路书操作 15 pt 中等 | 记录问题 13 pt，时间与篇数用等宽数字，靠右对齐 |

**计数对齐** 来源角标使用 10.5 pt 常规字。分组概览的篇数和日期分别使用 23 pt 和 15 pt 细体。篇数、点赞数和图片序号使用等宽数字，中文单位保持常规字宽。

## Layout

所有尺寸均为 macOS 逻辑点。窗口默认 1350 × 865 pt，内容至少 855 × 575 pt。宽度达到 1124 pt 时显示左侧图标栏，主内容水平内边距为 19 pt，右侧和底部各留 5 pt。更窄时收起左栏，主内容水平内边距改为 17 pt。两种布局的主内容区均用 12 pt 圆角，顶部留 12 pt。

布局选择器依次为左侧分组、顶部概览、右侧解读。首次默认右侧解读，之后记住用户选择。下表的百分比按扣除水平边距后的内容宽度计算。

| 布局 | 搜索框 | 分析区域 |
| --- | --- | --- |
| 左侧分组 A | 紧凑，宽度 51% | 左栏占 18.5%，宽 220 到 292 pt，距笔记 32 pt |
| 顶部概览 C | 紧凑，宽度 61.5% | 摘要占 40%，最宽 530 pt，右侧横向滚动分组或目录。无地图时高 120 pt，有地图时高 140 pt |
| 右侧解读 B | 常规，居中，最大宽度取 62.5%，限制在 635 到 858 pt | 右栏占 27.7%，宽 294 到 432 pt，距笔记 32 pt，内容宽度超过 1180 pt 时放宽到 42 pt |

只有 Codex 调用展示工具且用户未收起时才分配分析区域。切换布局保留搜索结果。右侧解读在内容宽度超过 1220 pt 时使用常规结果标题，另两种布局在超过 1380 pt 时使用，其余情况用紧凑标题。顶部概览宽度不足 980 pt 时缩小分析主题，摘要限两行。

瀑布流按笔记区实际宽度计算列数。小于 564 pt 排两列，小于 813 pt 排三列，其余按 `floor((宽度 + 15) / 233)` 排列，限制在四到十二列。列间距 15 pt，上下间距 22 pt。每次将下一篇放入当前最短的一列。

规划首屏在上方按主站分组，最多四列，共用一个滚动区。下方时间轴横排，站点较多时可横向滚动或分段翻看。切到竖排后，左侧时间轴占内容宽度的 44.5%，最窄 366 pt。右侧显示地图，交通控件留在地图下方。

## Elevation & Depth

**分区过渡** 只模糊区域底色。导航与笔记区交界的模糊半径为 32 pt，两侧解读与阅读侧栏为 38 pt，顶部概览为 27 pt。文字、封面和地图保持清晰，栏间留白。

**工具衬底** 标题栏工具用系统液态玻璃。展开时在玻璃与文字之间加深灰衬底。布局与更多用 `tool-glass`，搜索记录与设置用 `tool-glass-dense`。增强对比度时统一用 `tool-glass-contrast`。减少透明度时关闭这组玻璃效果，改用 `dock-ground` 实底。

窄窗导航、浮动工具栏和翻页控件使用系统玻璃，覆盖图片时加深底色。底栏叠加 70% 不透明度的深灰，黑色阴影不透明度 31%，半径 12 pt，向下偏移 5 pt。降低透明度时底栏改用实色。阅读页沿用分区底色，底层结果降至 12% 不透明度并停止响应。

**焦点过渡** 工作区切换使用弹簧动画，响应时间 0.42 秒，阻尼比 0.88。封面展开用 0.44 秒，收回用 0.34 秒，分段选择用 0.18 秒。开启减弱动态效果后取消封面位移，使用 0.10 到 0.12 秒的淡入淡出。开启降低透明度后导航改用实色底，关闭模糊背光。

## Shapes

胶囊两端半径等于高度的一半。圆形用于头像、提交、播放和停止按钮。来源角标圆角 5 pt，缩略图 9 pt，分组行 10 pt，封面、地图和编辑框 12 pt，列表悬停区域 14 pt，布局选项 17 pt。自定篇数输入框使用胶囊形。笔记标题和作者直接排在封面下方。

## Components

### 标题栏

使用系统原生单行标题栏与窗口控制，由系统决定标题栏高度。窗口左侧按需显示记录栏开关和返回按钮，右侧依次为搜索记录、布局、搜索设置和更多。页面不重复应用图标和字标。

### 工作区导航

搜索、草稿、规划分别对应 ⌘1、⌘2、⌘3。「发送记录」归在草稿下。按 ⌘N 打开空白搜索，⌘K 聚焦当前输入，⌘Y 打开完整搜索记录。

**同心圆角** 内容区使用系统同心圆角，最小 10 pt。宽窗底部和右侧各内缩 5 pt。图标栏底部账号与「管理搜索记录」垂直居中对齐，中心距窗口左边与下边均为 24 pt。胶囊搜索框按实际高度调整两端边距，发送圆钮与右侧半圆共用圆心。

**宽窗图标栏** 左侧宽 48 pt，上方为三个主页面，下方为搜索设置和账号管理。每个按钮命中区为 36 × 36 pt。头像图标为 21 pt，悬停时使用直径 32 pt 的圆形底色。其他图标的底色圆角为 8 pt。图标提供悬停提示和辅助功能名称。主页面按钮获得焦点时可用上下方向键切换。

**记录栏** 默认宽 220 pt。拖动右边缘在 190 至 312 pt 之间调整，给主内容保留至少 855 pt。双击边缘恢复默认宽度，按 ⌃⌘S 收放。宽度和展开状态保存在本机。每行高 32 pt，标题左对齐，篇数右对齐，不在每条历史记录前重复放大镜。按本地搜索日期分为「今天」「昨天」「过去七天」「更早」，其中「过去七天」收纳前 2 到 6 天的记录。各组可折叠，查找标题或问题时展开匹配组。底部的「管理搜索记录」打开完整记录工具。

**顶部标签** 宽窗口的搜索页显示已打开的搜索，每个标签宽 72 至 160 pt，圆角 6 pt。超出宽度时横向滚动，滚动区外为新搜索按钮留 40 pt。点击当前标签聚焦输入。关闭当前标签保留本机记录，优先显示右侧相邻标签，其次选左侧，没有其他标签时显示新搜索。搜索中或切换记录时禁用标签操作。其他页面在标题栏中间显示当前页名称。

**窄窗页签** 三项导航共用一个玻璃胶囊，基准尺寸 256 × 50 pt，按窗口宽度缩放。文字基准 16 pt，选中后加粗。支持点击、拖动、左右方向键和相同的页面快捷键。

### 标题栏工具

**原位展开** 四个按钮共用一个玻璃胶囊。固定右上角，沿左下方向连续展开。当前按钮原位换成关闭图标，其余按钮保持可点。切换工具时沿用同一块玻璃，改变轮廓和内容。展开与切换用 0.32 秒，收回用 0.23 秒，内容淡入淡出用 0.15 秒。减弱动态效果时尺寸直接切换，内容过渡缩短到 0.10 秒。

`ToolAnchor` 将同一个 `NSHostingView` 锚定到窗口标题栏。窗口缩放或换屏时校正位置，搜索进度变化时保留编辑状态。`WorkspaceTools` 以 `ToolOutline` 同时裁切内容、绘制玻璃和判断点击，沿用同一个 `glassEffectID`。透明区域不参与工具命中测试。按 Esc 或点击外侧收起，避免同时打开底下的笔记。中文组词时先交给输入法处理 Esc。

窄窗工具组与导航胶囊等高，每个工具按钮的点击宽度至少 36 pt。展开内容距按钮行 8 pt。下表为内容区尺寸，窗口较矮时只滚动记录列表或设置表单，保留标题与操作。

| 工具 | 内容区 | 操作 |
| --- | --- | --- |
| 搜索记录 | 宽 638 pt，最高 548 pt | ⌘Y 打开，按标题或问题查找。每行高 63 pt，当前记录带浅蓝勾选标记，删除在行内确认 |
| 布局 | 342 × 106 pt | 三幅 44 × 30 pt 小图标出解读区的位置。左右方向键移动焦点，选择后回到搜索结果 |
| 搜索设置 | 宽 718 pt，最高 648 pt | ⌘, 打开，⌘S 保存。搜索框和结果底栏的设置入口也打开这块玻璃 |
| 更多 | 222 × 136 pt | 三行分别打开账号管理、发送记录和搜索说明，每行高 38 pt |

**历史与刷新** 点记录打开当时的结果。记录行保留搜索时间和篇数。历史结果标题旁保留刷新按钮。右侧解读和宽版标题同时显示时间。紧凑的左栏或顶部布局可在悬停提示和辅助功能标签中查看时间。刷新用原问题和当前设置查询。搜索进行中暂停记录切换和删除。

### 搜索

首次搜索与右侧解读使用常规框。左侧分组和顶部概览使用紧凑框。搜索方式、输入区、清空和提交按钮排在同一行。空闲、输入和搜索中，底色与描边始终共用胶囊形轮廓，两端半径随高度变化。两档高度均指单行，长文字最多显示三行。

| 样式 | 搜索方式图标 | 单行高度 | 输入字号 | 提交按钮直径 |
| --- | --- | --- | --- | --- |
| 常规 | 18 pt | 48 pt | 16.5 pt | 34 pt |
| 紧凑 | 16 pt | 42 pt | 15 pt | 30 pt |

首页的「账号管理」、左下角头像、放大镜菜单、搜索设置和「更多」都打开同一块账号面板。小红书与 Codex 各自授权，保留用户已输入的搜索条件。

搜索方式菜单固定为 26 × 28 pt，Codex 模式用 `text.magnifyingglass`，关键词模式用 `magnifyingglass`，不使用品牌标志。聚焦时提高底色和 0.85 pt 描边的明度。空输入禁用提交，搜索中圆钮切换为停止。⌘K 聚焦，回车提交，按住 Shift 换行，中文选词期间保留输入法对回车的处理。

搜索时保留查询文字，调淡搜索框描边。框后柔光顺时针移动，每圈 7.2 秒。柔光覆盖周长的 58%，两端按升余弦曲线渐隐，以半径 54 pt 的径向渐变向外扩散。柔光不勾边，前端不加亮点。

笔记区中央显示 116 pt 的 Arcspot Bloub 小球。三道彩色弧线按原有的 1.3 秒周期环绕，动效授权见 `Resources/Bloub-LICENSE.txt`。点「查看笔记」后，小球缩至 37 pt，移到笔记区底部。两处都固定显示「正在阅读小红书」，不轮换阶段或篇数。

小球可见时，眼睛跟随当前活动窗口内的鼠标。指针移出窗口或窗口失去焦点后，视线缓缓复位。开启减弱动态效果后，小球和柔光保持静止，眼睛停止跟随，文字保留。

### 结果工具栏

玻璃胶囊在笔记区底部居中，高 49 pt，距底边 19 pt。瀑布流底部留 84 pt，最后一行可滚到工具栏上方。三种布局都让工具栏留在笔记区内。

- 浏览时可查找、筛选、排序和多选。Codex 结果提供「深入分析」与「继续找」，收起解读后可在此恢复。
- ⌘F 在原位查找标题或作者，显示匹配篇数。点「完成」保留条件。
- 多选时显示已选篇数，可全选筛选后的笔记并复制标题。选中封面以 2 pt 浅蓝描边和勾选标记指示。
- 更多菜单可复制分析和出处、打开「本次检索」或搜索设置。部分检索或分析未完成时显示橙点。「本次检索」分别列出去重、入选、已读正文与引用篇数，另列核对目标、尝试和未读到正文的篇数。

### 按钮与设置

通用胶囊按钮默认最小高度 34 pt。主操作和次操作左右各留 15 pt，弱化操作各留 10 pt。选中项增加 0.8 pt 内描边。悬停和按下分别调整底色，禁用时整体不透明度降至 44%。图标按钮提供操作名称与悬停提示。

搜索设置左右各留 24 pt，标签列宽 98 pt，选项间隔 6 pt。选项至少 44 × 32 pt，左右各留 11 pt。选中时半透明白底在同组选项间移动。自定篇数限 1 到 100 的整数，错误时显示提示并禁用保存。保存后新设置生效，收起时丢弃未保存的改动。「继续找」沿用原搜索条件。

Codex 模式单列「核对正文」，可选自动或 12、24、40、60、100 篇。说明随选择更新。自动模式入选 60 篇时，普通分析目标为 40 篇，深入分析最多读 60 篇。已读篇数以实际取得的正文为准。

「补充材料」把图中文字和公开评论分开，默认都关闭。先读作者正文，再按选项在本机识别最多 12 张图片或读取最多 4 篇笔记的 20 条公开评论。两项可同时开启。

### 笔记与来源

封面按原始宽高比显示，比例限制在 0.2 到 5，缺失时使用 4 比 5。封面、标题、作者行相隔 8 pt。悬停时略微提亮封面。图片失效时显示摘要或标题。

分析主题、条目和地点名右上方的角标只显示来源篇数。角标最小 16 × 15 pt，点击区至少 23 × 24 pt。悬停时提亮底色和文字。悬停提示和辅助功能标签写明操作与来源篇数。

单篇来源直接打开原笔记。多篇来源在弹出窗中列出宽 65 pt 的封面缩略图、标题与作者，可打开任一篇或选择「只看这些」。阅读返回后保留已展开的分析。分组标题可以筛选笔记。选择追问会把内容填入搜索框。

### 分析与地图

**先答问题** 标题直说主题。导语给出首选、理由和换方案的条件。每条只说一件事，写清地点、动作和限制。区分原作者经历、图中文字、读者反馈与推断。时效信息带上有依据的日期，分歧会改变决定时再说明。引用原帖时保留原文。

按需组合要点、分组、行程、发帖时间线、关键数字、对比表、地图、清单与待核实事项。目录与正文共用小标题。右栏直接展示内容，左栏和顶部可按章节进入。「深入分析」按当前核对设置重读同一组选帖，另存新记录。

有多种可靠选择时，默认按同一组维度比较两到四种方案，说明适用条件和取舍。点与路线同名的方案可在地图中查看。展开后，正文宽度达到 138 pt 加每列 118 pt 时排成表格，空间不足时逐项列出。

地图预览高 182 pt，紧凑布局高 130 pt。图旁省去地点总数和图例。点地图或右上角按钮展开。无地图时正文居中，最宽 785 pt。有地图时左侧用系统地图，右侧正文占 41%，宽 351 到 625 pt，栏间留 36 pt。

展开地图后，行程选择器与交通方式并排放在地图下方。交通可选自动、步行或驾车。图层菜单可查看全部地点和范围。地点用白色编号，聚合时显示数量，浅蓝色标明选中地点。圆形和多边形用半透明填充。

**道路与站序** 自动匹配地点，无需手动选址。只用实线绘制查到的道路。缺失路段时保留站点和编号，不用虚线连接。为缺失部分预留时间，受影响的到达时刻前标「≈」。重试查到完整路线后自动重排。

### 路书

右栏只显示所选行程的路书。切换行程时同步更新道路、站序、时间和攻略。点站名定位到地图，点地图上的站点可回到对应段落。总用时与分段用时均含上下车时间。交通行可展开逐步路线，地铁备选另列。

攻略在各站下方分点列出，按独立来源数从多到少排列。默认显示两条，紧凑时显示一条，余下内容可展开。

**路书操作居中** 预览和展开视图都把操作组固定在路书滚动区底部中央。「存入规划」与「合并行程」用等宽等高的交互式玻璃胶囊。每项高 46 pt，最宽 140 pt，间隔 10 pt。图标框 22 pt，图文相距 8 pt。两侧各留 6 pt 后均分可用宽度，整组最宽 290 pt。只剩一个操作时仍居中。

用 `safeAreaInset` 为整组操作预留空间，上方留 16 pt、下方留 18 pt，连同按钮共占 80 pt。检查最后一站的攻略和引用能完整滚到按钮上方。已保存的路线显示「查看规划」。可合并时提供「合并行程」或标出天数。

### 规划与月历

点「具体地点」整体收放各站清单，保留勾选。可按站补充地点、调整到达时间和停留时长，锁定后保留该站时长。预约、用餐、休息和地铁备选用不同图标标明。

点日期胶囊，在下方打开宽 316 pt、圆角 27 pt 的液态玻璃月历。周一排在首列，选中日用浅蓝圆底配石墨灰数字。悬停或用方向键浏览时，底部预览当地日出和日落，深色渐变衬托亮色时刻。优先采用日落站，其次为首站。缺少可靠数据时隐藏预览。点击日期或按回车确认，按 Esc 关闭。

### 时间轴与地图

**天色随时刻变化** 一根连续的圆头粗线穿过各站圆心，延伸至最后一站结束。横向高 11 pt，上缘是天空，下缘是地平线。竖向宽 9 pt，左侧是天空，右侧是地平线。圆形节点直径 17 pt，白色描边，选中时改为浅蓝色。

每段按日期、站点经纬度和当地时刻估算太阳高度，计入停留、休息和路程。清晨从靛蓝过渡到浅蓝，傍晚渐入暮蓝。整条线加 0.6 pt 的白色内描边，不透明度 13%，让深色区段在石墨灰背景上可辨。行程经过日出或日落时刻且空间足够时，地平线上露出半轮太阳。沿线的暖光半径取太阳到该段较近一端距离的 68%，上限 44 pt。缺少地点或时刻的区段用灰色。

**滚动提示** 横轴下方单独放置可点击的「向下滚动查看地图」。应用建议后，提示改为「向下滚动查看行程和地图」。浅灰文字每 3.7 秒扫光一次，下方只有一个轻轻起落的箭头。扫光和箭头都留在提示内。开启减弱动态效果后提示静止，仍可点击。

在时间轴上向下滚动或点击提示时，整块地点清单收起，时刻、节点和站名移到左侧竖排，地图从右侧滑入。竖排滚到顶部后继续向上滚动可还原。地点区滚动和地图缩放各自独立。也可用 ⇧⌘M 切换。减弱动态效果时省去位移。

**规划分栏** 时间轴与地图之间只留 34 pt 空白，窄窗口缩至 22 pt，不画竖线。偏好输入框与「Codex 审查」按钮均用胶囊形，单行时按钮距上、下、右各 8 pt。窄栏提示为「写下行程偏好」。

### Codex 审查

点「Codex 审查」后，底部升起高 62 pt 的横条，显示计时和停止按钮。失败时增高至 76 pt，可重试或关闭。建议就绪后，横条原位自动展开为全页，列出时间、各站调整和细分安排。收起可对照原计划，点「保留原安排」放弃建议。

**确认应用** 只有点「应用」才更新规划。应用后在左侧竖向时间轴上方显示「具体行程」，右侧保留地图。继续编辑前可点「撤销应用」恢复原安排。

### 阅读与起草

「账号管理」面板宽 520 pt，左右各留 24 pt。小红书与 Codex 分两行，标志、名称、说明、状态和操作分别对齐。左侧保留 42 pt 宽度，放置透明红色小红书字标或白色 Codex 标志，不加圆角底框。状态点配文字，操作区域均为 110 × 32 pt。授权等待和错误提示在对应行下方展开。一次只进行一项操作，关闭面板停止等待。

打开面板先查本机状态。小红书有登录记录但近期未核验时显示「待确认」，点「检查状态」不会申请新码。点「扫码登录」后在白底上展示 160 pt 二维码，右侧显示确认说明和剩余时间。短暂断线保留原码，过期撤下图片。Codex 在系统浏览器中完成 ChatGPT 授权，等待期间可以重新打开浏览器或取消。沿用本机账号时只提供单独登录选项，只有 DataFlow 独立登录的账号可以在这里退出。

阅读页左侧完整显示媒体，右栏占可用宽度的 35%，宽 360 到 518 pt。正文与评论用 2 pt 白色下划线标明当前选项。先展示卡片或最近 90 秒内读到的正文。分别标明预览、公开正文和评论加载状态。完整笔记到达后更新内容，发布日期与读取时间分别标注。读取失败时保留可用内容并提供重试。

完整笔记可用后才启用写评论。可回复原笔记中的评论，或点击「Codex 起草」后自行修改。公开发送前逐条核对账号、对象和正文。普通私信草稿可接续到手机。

**旧版数据** 移除线索和通知入口，升级保留历史搜索、收藏、备注、草稿、发送记录和规划。来自旧通知的草稿显示「本机草稿」，使用本地头像占位。可查看、修改、保存、复制或删除，隐藏 Codex 起草、预览、发送和手机接续操作。旧发送记录不再跳转到通知。

## Do's and Don'ts

### Do

- 用短中文说明操作。将检索统计放入「本次检索」，结果标题只写主题。
- 保留来源、读取状态和失败原因。缺失的互动数显示为破折号。
- 缩窄窗口时先调整列数和文本行数，保持图标尺寸稳定。
- 切换工具时保留阅读位置，收起后检查原来的内容和地图。
- 同级操作在所属面板内居中，检查最窄窗口和末行的可见范围。

### Don't

- 不用中点串联标签。工具和搜索方式以功能图标区分。
- 不模糊笔记、地图和文字，不在解读栏边缘画竖线。
- 不为缺失的分析内容预留空栏，不用示例数据填充真实结果。
- 不把分享预览当作完整笔记，不据此发送评论。
- 不为标题栏四项工具另开弹出窗或设置页。
- 不把历史正文当成本轮依据，不用检索时间代替事情发生的日期。

# Rednote Dataflow

Rednote Dataflow 是一款原生 macOS 应用，支持检索和分析小红书公开笔记，并将旅行攻略中的地点与路线整理成可编辑的多日行程。

[下载 macOS 版](https://github.com/rigorhormist/Rednote-Dataflow/releases/download/v1.6.4/DataFlow-1.6.4-macOS-arm64.zip)　[版本说明](https://github.com/rigorhormist/Rednote-Dataflow/releases/tag/v1.6.4)　[使用指南](GUIDE.md)　[从源码构建](DEVELOPMENT.md#构建与安装)

![杭州三日行程示例，左侧显示各站活动、步行时间和住宿安排，右侧地图标出当日路线](docs/screenshots/itinerary.png)

## 行程规划

- **路线对比**　在地图上查看各条路线的站点顺序、距离和预计用时，将选定的路线保存为行程。
- **时间安排**　调整出发时间和各站停留时长，后续到达时间随之更新。时间轴标出预计日出、日落时刻。
- **多日衔接**　合并单日行程，调整游览顺序和住宿地点，按天查看地图与时间表。
- **全程审查**　Codex 结合住宿、交通和个人偏好检查行程衔接。可以锁定重要站点的停留时长，逐天预览建议，确认后再应用。

![每日时间轴，可勾选具体地点、锁定停留时间并查看预计日落时刻](docs/screenshots/timeline.png)

*杭州三日行程示例。首日 15:00 从断桥残雪出发，在平湖秋月停留 40 分钟，预计 17:43 到达曲院风荷，距日落约 40 分钟。*

## 笔记检索与总结

- **搜索与筛选**　输入关键词或直接提问，按发布时间、笔记类型等条件筛选。「继续找」沿用原条件补搜并去重。
- **多篇笔记总结**　Codex 可对比产品使用体验，归纳用户反复提到的问题和不同意见，按需生成对比表、时间线或核对清单。
- **深入分析**　重新读取多轮搜索中入选的笔记，合并分析并保留原有结果。
- **来源核对**　点击引用即可查看原帖。可选用图中文字和公开评论作为补充，与作者正文分开标注。

DataFlow 还支持根据原帖和评论起草回复，公开发送前需逐条确认。

<details>
<summary>查看耳机选购对比示例、搜索设置和账号管理</summary>

示例使用模拟笔记，对比佩戴眼镜时不同耳机在通勤和办公场景中的舒适度。

![检索结果与带原帖引用的对比分析](docs/screenshots/workspace.png)

![设置检索范围、笔记类型和分析材料](docs/screenshots/settings.png)

![在同一面板管理小红书和 Codex 登录](docs/screenshots/accounts.png)

</details>

## 安装与使用

适用于搭载 Apple 芯片、运行 macOS 26 或更高版本的 Mac。下载并解压后，将 DataFlow.app 移至「应用程序」文件夹。当前安装包未经 Apple 公证。

登录小红书即可使用关键词搜索。安装包内置 Codex CLI，使用智能分析时可沿用本机已有的登录状态，也可在「账号管理」中登录 ChatGPT。

搜索记录、草稿和行程保存在本机。使用 Codex 时，相关内容会提交给模型处理，并消耗账号额度或产生 API 费用。

## 许可证

Rednote Dataflow 的原创代码采用 [GNU 通用公共许可证第 3 版](LICENSE)（`GPL-3.0-only`）。第三方组件、数据和图标遵循各自的许可，详见 [Resources](Resources/)。

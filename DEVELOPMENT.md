# 本机开发

新项目与现有界面先查 [macOS 应用设计开发基准](Design/macOS-App-Guide.md)。参数和 SwiftUI 示例可用 `.venv/bin/python -B scripts/design-kit.py --export` 核对并打包。若工具栏度量、轮廓与过渡代码发生有意改动，更新 [参数](Design/macOS-Tokens.json) 和说明后用 `--sync --export` 同步示例并用 Swift 6 检查。导出包只含四份通用文件，不打包截图、个人数据或应用资源。

本项目由原生 macOS 客户端和后台检索服务组成。主界面不加载网页，旧书签只会尝试唤起 DataFlow。1.6.4 在同一个「账号管理」面板中显示小红书和 Codex 两行，分别处理扫码和系统浏览器授权。完整安装包包含小红书 MCP、配套浏览器及官方开源 Codex CLI。

1.6.2 仅移植 [Paradev](https://github.com/ParadevAI/Paradev) 的工作区界面。图标栏、记录侧栏和标签栏由 SwiftUI 原生绘制，沿用 DataFlow 的后台和存储。构建和运行均无需 Paradev 或 Electron。移植来源及 MIT 许可见 [Paradev-LICENSE.txt](Resources/Paradev-LICENSE.txt)。

## 代码入口

- `Sources/DataFlow/DataFlowApp.swift` 负责应用、窗口、快捷键和页面导航。导航样式在 `Navigation`。搜索页、笔记、设置、解读和草稿各有独立视图。
- 宽窗口左侧图标栏依次切换搜索、草稿、规划，旁边是按日期分组的搜索记录，可收起。顶部标签显示当前搜索，⌘N 开始新搜索。窄窗口保留三个页签。两种宽度均可用 ⌘1、⌘2、⌘3 切页，用 ⌘Y 打开完整记录工具。右上角仍提供布局、搜索记录、搜索设置和更多操作。
- `Workspace.swift` 管理当前搜索、停止和恢复。`Service.swift` 访问回环接口。`LinkPreview.swift` 仅读取所选原帖的公开分享字段，检查原帖编号和媒体域名，不执行页面脚本。
- `server.py` 提供本机接口。读笔记时 `reader` 返回卡片和本轮可用正文，缺完整详情再调 `open`。已在途的详情请求会合并。只有完整记录可用来选择公开评论对象。历史搜索中可见封面两条链接都失效后，`cover` 只返回经原帖编号核对的图片地址。
- `Navigation/ToolAnchor.swift` 把工具组附着在原生窗口。布局、记录、设置与更多由 `WorkspaceTools.swift` 内同一条轮廓和同一块系统玻璃承载。按真实形状检查标题栏命中。布局变化保留工具身份，输入和滚动不触发重建。记录与设置用 65% 衬底和 88% 白色辅助文字。
- `discovery.py` 把选帖与分析分开。第一轮 Codex CLI 只能使用 `search_feeds`，返回入选编号和 `analyze`。需要分析时，用独立访问凭证将范围限于已入选笔记，重新编号，允许 `read_notes`、`show_window`、`compare_notes`、`compare_options` 和 `draw_map`。只看原帖时没有第二轮。取消同时终止当前读取并撤销凭证。分析失败时仍返回已选笔记和真实阅读统计。
- `presentation.py` 校验结构化输入、地点、途经点、圆和多边形。模型只能指定原文中存在的地名和从 1 开始的地点编号，不能传入坐标。每轮至多 7 个部分、1 张图、32 个点、4 条路线与 4 个范围。每条路线至多 16 站，合计不超过 36 段。每处可给出 12 条分点攻略和 32 个有原文依据的细分地点。`roadbook.py` 按已读正文的原始时间戳为旧搜索补充来源与细节，仅处理返回值。分析旧查询走 `/api/analyze`，只接受检索 ID。后端从已保存的入选集合建立只读会话，不再检索，成功时在最近 30 条中另存新版本。
- `Insights.swift`、`AnalysisSections.swift` 组合分析正文、目录、来源、表格和清单。地图小图和展开页共用 `MapScene.swift`。切换行程时 `RoadbookView.swift` 和 `MapViews.swift` 一起更新。点位、道路和地图图层只缓存在内存中。
- `RouteMatching.swift` 在同地区、名称匹配的候选中考虑相邻站点，核对出口。游客中心与海鲜市场的别名可以省略景区描述词。省掉方向词时还要求相邻的独立匹配点在 12 公里内，并在名称或地址中含有同一地名。只有明确允许重排、没有固定时刻和交通要求时才在起终点之间减少折返。旧方案里的纯地铁出站点作为备选。
- `PlaceSelection.swift` 为同城候选保留原始 MapKit 对象。每轮最多 8 站，每站最多 10 个候选，用编号和到附近地标及相邻站点的距离交给 `matchPlaces`。首次搜索后每站最多换词两次。改写保留原名核心词，重新核对地区、分店和出入口，已否决的候选不再采用。核对结果按批更新地图、道路和时间。取消场景时中止地图请求并发送 `stopMatching`。
- `geoselection.py` 仅读取原搜索引用且版本一致的已读笔记，每站最多 3 处短摘录。核对使用禁用工具的独立 Codex CLI 会话，单批 45 秒超时。返回的编号必须覆盖本批每一站，选择 0 时可提交备选词。成功批次只在服务内存中缓存输入摘要与编号，不写数据库。删除历史后按已存公开提示核对，不读取其他笔记。关键词检索不启用此功能。
- `RoadDirections.swift` 查询步行或驾车道路。优先采用起终点都在容差内的系统路线。起点匹配但终点有偏差时，仅在偏差不超过 600 米、且不超过起终点直线距离的 40% 时保留已有道路，标为末段缺失。只画路线服务实际返回并核验的折线，重试失败保留原有路段。
- `InternationalMap.swift` 和 `worldplaces.py` 通过 `worldAreas`、`worldPlaces` 和 `stopWorld` 协作。先查城市并显示原生底图，再批量按地名查坐标，未匹配的才交给 Codex 补别名。旧路书的 locality 仅为已识别的海外国家或地区时，只用原图列出的公开地名查精确条目。至少两处不同坐标在同一国家和时区内聚集才选择该区域。同样密集的异地候选会被舍弃，区域中心不能替代站点。维基百科只采用主坐标，Photon 仅补查少量地点并核对国家。距城市中心超过 45 公里的候选不采用。海外道路按坐标向 FOSSGIS 请求，步行和驾车共用 1.1 秒请求间隔，失败时回退到系统路线。所有坐标和道路缓存仅在内存中。
- `Resources/WorldCities.json.gz` 来自 [GeoNames](https://download.geonames.org/export/dump/) 的 cities15000.zip，署名和 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 许可见 `Resources/WorldCities-LICENSE.txt`。在 macOS 上用 `.venv/bin/python -B scripts/build-cities.py /path/to/cities15000.zip` 手动更新。发布包的隔离测试会验证城市索引。
- `SavedPlan.swift` 和 `PlanLibrary.swift` 管理本地规划。正式应用按用户权限 0600 写入临时文件，再原子替换 `~/Library/Application Support/DataFlow/plans.json`。文件损坏时保留原件。只保存用户选择和地点文字，不写坐标或导航折线。
- `PlanTrip.swift` 在旧存档上增加可选的 `trips` 字段，引用每日已有的 UUID。组内顺序决定连续日期，每晚住宿记录在前一天，切换日期会记住上次打开的天数。合并、整组拆分及全程应用只提交一次。`TripPicker.swift` 在确认前操作值副本，`TripDays.swift` 提供日期切换和住宿编辑。
- `reviewTrip` 接收按日期排列的 days 及相邻 nights。逐天独立校验原有锁定、停留和偏好。时区和夏令时按当地日期换算，间隔含可能的转场。固定出发时间不得改变，其余建议与原安排相差不超过三小时。原子应用前再次核对整组 ID 和各站建议。
- `PlanList.swift` 直接显示存档中的行程，按 ID 打开、重命名和删除。列表的查询、排序和显示状态独立于存档中的选中 ID，不触发逐条查路。选「规划」进入列表，路书保存后直接进入详情。预览与展开页把 `JourneySave` 放进各自滚动容器的底部安全区，两个动作等宽等高，在各自路书栏中居中。
- `TripSchedule.swift` 按目的地当地时刻排程，包含用餐、休息、上下车和预约。系统道路耗时与未覆盖部分的预留时间分开显示。预留按 5 分钟向上取整。缺少整段道路时，步行按直线距离每 50 米预留 1 分钟，驾车每 280 米预留 1 分钟再加 5 分钟。仅末段缺失时，每 50 米预留 1 分钟再加 3 分钟。缺少地点时，步行和驾车分别先留 20 和 30 分钟。以上是本地排程假设。审查数据的 travel 已含 reserveMinutes，禁止重复计入。日照按 [NOAA 太阳位置公式](https://gml.noaa.gov/grad/solcalc/solareqns.PDF) 在本地计算。`DaylightRail.swift` 按时间节点位置映射太阳高度，跨日重新计算。月历在 `PlanningCalendar.swift`。
- `PlanningPage.swift` 组合地点清单、横向与竖向时间轴。切换和手势位于 `PlanPresentation.swift`。仅时间轴接收转向手势，竖向视图到顶后才会还原。整块地点区域共用一个展开状态。地图提前按最终尺寸布局。
- `planning.py` 接收用户发起的 `reviewPlan`，按所选细节、时长、锁定和偏好调用不带工具的 Codex 会话。校验顺序、数量和时长后交给 `PlanReview.swift`，建议只在内存中。取消时调用 `stopReview`，过时请求的结果会被丢弃。只有应用后才保存建议和停留时长。
- `WorkspaceBackground.swift` 从布局锚点取得区域边界，仅对独立底色层应用模糊。`SearchMotion.swift` 的两个 Canvas 共享搜索起始时间。空闲、进入后台、查看详情和「减弱动态效果」时停止刷新。`BloubGaze.swift` 只在可见的活动窗口内读取鼠标相对小球的位置，移出时恢复初始视线。两个位置共用 `BotProgress.caption`，后台阶段变化不会改动提示或打断浏览。
- `ResultDock.swift` 支持本地筛选、查找、多选和复制所选笔记的标题。列表筛选不改变深入分析的取材范围。
- `transport.py` 连接本机小红书服务，`writer.py` 选择 Codex CLI 及其账号目录，并运行分析、起草等任务。`model.py` 管理 SQLite。`manage.py` 仅管理当前用户的 DataFlow 服务。
- 设计约定见 [PRODUCT.md](PRODUCT.md)、[DESIGN.md](DESIGN.md) 和[通用界面设计基准](Design/macOS-App-Guide.md)。旧版的概念图、出图提示和实机截图仅留本地，源码包不含这些资料。

## 分析取材

1. `Run.search` 以本轮小红书 MCP 响应作为候选集。搜索目标超过 20 篇时，Codex 可把互补词放入 `also`，同时最多两个请求，每个单独计入预算。显式筛选优先。未指定时，「今天」「本周」等要求可触发最新排序和相应发布时间。综合图文且无其他筛选时，先对真实返回类型过滤，首批全为视频再请求图文排名。只有明确的连接中断才允许同一查询重试一次。登录失效或平台拒绝时停止调度，不替换账号。
2. `Run.prepare_sources` 只读取入选编号。自动目标为 `min(n, 60, max(12, ceil(2n / 3)))`，深入分析为 `min(n, 100)`。显式 `readLimit` 限 1 到 100，再按入选数截断。继续找只分析新增部分，深入分析按当前取材设置重读同一批原帖。两者都不能将旧详情当成新读取。
3. `DataFlowContent` 从标准输入接收单项任务，使用系统网络栈。原帖限制 1 MiB，图片限制 6 MiB。固定允许的来源，禁用 Cookie、重定向和磁盘缓存。公开页面最多同时 4 项，只验收唯一匹配的原帖 URL、可见正文和一致的分享说明。仅元数据、脚本内容、隐藏或截断文本都不计入正文。每项结束后进程退出，取消时清理子进程。
4. 未达目标时，原有详情通道最多同时 3 项。首轮自动阅读已取得至少四分之三且不少于 3 篇时，给补读最多 29 秒。否则遵守总预算和单篇 42 秒上限。连续错误会收窄并发。`transport.SharedDetails` 共用正在进行的同一详情，最后一位使用者离开才取消。更多评论走单独请求。
5. 选中的补充通道并行执行，总等待上限 26 秒。设备端 Vision 优先读文字少的 6 篇，每篇最多 2 张图，并行度 2。另取最多 4 篇的前几条公开留言，每篇不超过 5 条。过滤账号字段、外链与常见联系方式。正文变化时丢弃旧图片识别内容。只有可关联到同一篇已核正文的补充文字和时间标签能交给 Codex。图中文字和评论始终有独立标记。正文计数不包含它们。
6. Codex 收到所有入选标题和已核正文，正文初始总预算约 36,000 字，保留长文首尾。可用 `read_notes` 按编号补读较长原文，单篇上限 12,000 字。概览、行程、数字、清单、注意事项与对比要求正文支持。分组与公开地点可使用标题。工具输入验证后，先显示已选列表与首个可读分节，成功完成才保存整份结果。取消不替换上次结果。
7. 记录里的 `reviewed` 表示该次分析取得的正文。目标数、尝试和未读到的数量在 `reading` 中，本次的公开正文、详情、图片和评论统计在 `channels` 中。搜索记录、草稿和原有详情存储保留。公开页面、图片识别和评论的分析材料不另建本地笔记库。地图保留从本次正文提取的路书细节和少量地点语境，后者不通过搜索响应下发。展示副本最多 90 秒内可用，重跑分析不会以此作为新来源。
8. `language.py` 维护通用中文规则。选帖与标题、分析、行程审查、跨天审查和草稿共享语气。原帖原文不套用生成文案规则。

## 离线验证

在项目目录运行。需要 Apple Silicon、macOS 26 或更高版本、已安装的 Xcode、Python 3.10 和 uv。Swift 工程没有第三方包。没有开发环境时先创建环境并安装锁定的依赖。

```bash
uv venv --python 3.10 .venv
uv pip install --python .venv/bin/python -r requirements.txt
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
.venv/bin/python -B -m unittest discover -s tests
swift test
swift test -c release
```

客户端测试会启动内存数据库和模拟上游，使用随机本机端口。不会打开正式数据库、提交内容或运行真实搜索。开发预览版使用 `scripts/build-app.sh debug`，输出 `.build/Preview/DataFlow.app`。

用以下命令检查工作区。调试版只截取自身窗口，使用临时目录、模拟笔记和独立的回环服务。脚本检查工具栏的点击范围，截图存放在 `.build/workspace-review`。如需静音切页录屏，运行第二行时加上 `DATAFLOW_REVIEW_RECORD=1`。

```bash
DATAFLOW_VISUAL_TEST=1 scripts/build-app.sh debug
.venv/bin/python -B scripts/review-workspace.py
```

## 构建与安装

### 本地测试完整安装包

先按上节创建 Python 环境。在 Apple Silicon 机器上运行下列命令。该模式采用本机临时签名，无需 Apple 开发者证书，不会覆盖 /Applications 或 dist/DataFlow.app。

```bash
scripts/build-app.sh standalone
ditto -c -k --keepParent dist/Standalone/DataFlow.app dist/DataFlow-1.6.4-macOS-arm64.zip
.venv/bin/python -B scripts/verify-native.py dist/DataFlow-1.6.4-macOS-arm64.zip
```

验证工具用临时 HOME、空数据目录和随机端口，默认检查签名、资源、无账号启动与关键词回退，并发起和取消一次内置 Codex 登录，既不打开授权页也不完成授权。额外传 `--login-code` 会在临时目录解压浏览器并向小红书请求一次二维码。仅检查格式与有效期，不显示、不扫码、不登录，不发起模型请求。此操作需要联网。

首次构建独立包和签名版时，[build-codex.sh](scripts/build-codex.sh) 从官方 npm 包下载 [OpenAI Codex CLI 0.180.0](https://github.com/openai/codex/releases/tag/rust-v0.180.0) 的 macOS arm64 版本。脚本校验压缩包和可执行文件的 SHA-256、代码签名及版本号。构建缓存位于 `.build/codex/`，应用内路径为 `Contents/Helpers/DataFlowService.app/Contents/MacOS/codex`。用户无需另装 CLI。打包时保留 [Codex 许可](Resources/Codex-LICENSE.txt)与[第三方声明](Resources/Codex-NOTICES.txt)，不打包本机账号目录。

首次运行 [build-xhs.sh](scripts/build-xhs.sh) 时，[原生组件构建脚本](scripts/build-xhs-native.sh) 下载 [xiaohongshu-mcp v2.8.0 的固定提交](https://github.com/xpzouying/xiaohongshu-mcp/tree/795641f9ef051d8514b0ded54caf5a1658ce01b2) 和 Go 1.27.5，校验 SHA-256，应用[登录补丁](scripts/xhs-login.patch)，核对模块后在 `.build/xhs-native/` 编译。无需全局安装 Go。补丁或构建脚本有变化时重新构建。

[xhs_browser.py](xhs_browser.py) 校验 [Chromium 148.0.7778.215](https://github.com/adryfish/fingerprint-chromium/releases/tag/148.0.7778.215) 的 macOS arm64 镜像，在构建时只读挂载并将 Chromium.app 封装为可校验的 tar.gz。调试版从 `.build/xhs/` 加载组件，独立包和签名版的 DataFlowService.app 包含可执行文件和浏览器压缩包。首次取码在本机离线校验、解压并核对签名，后续复用已安装的浏览器。

### 账号管理与 Codex 运行环境

- 首页、左下角头像、放大镜菜单、搜索设置和「更多」均打开「账号管理」。小红书和 Codex 的登录状态分别更新。关键词搜索只需登录小红书。
- 「小红书」一行提供「扫码登录」，状态待确认时可点「检查状态」。在「Codex」一行点「登录 ChatGPT」，官方 CLI 通过 [Codex App Server](https://developers.openai.com/codex/app-server/) 发起登录，用户在系统浏览器授权后，面板自动更新。已登录时点「管理」可检查状态，沿用本机登录时可以选择「单独登录 ChatGPT」，独立登录时可退出。
- 从关键词模式点「使用 Codex 搜索」时，应保留原输入，不自动提交。从搜索设置进入时，点「选用 Codex 并返回」后应保留未保存的条件，点「保存」才提交更改。
- [AccountPanel.swift](Sources/DataFlow/AccountPanel.swift) 和 [CodexAccount.swift](Sources/DataFlow/CodexAccount.swift) 通过本机服务处理登录。[codex_account.py](codex_account.py) 与官方 CLI 通信。做隔离测试时使用临时 HOME 和空数据目录，避免影响本机已有会话。
- `writer.find_cli()` 依次检查环境变量 `DATAFLOW_CODEX_CLI`、数据目录的 `codex-path` 文件、应用内置 CLI、常用安装目录、PATH 内的绝对目录和 ChatGPT 附带的 CLI。前两项为显式覆盖，值应为可执行文件的单行绝对路径，失效时不会自动换版本。launchd 不继承交互式终端设置，需固定路径时可使用 `codex-path`。从源码启动服务时可将 `DATAFLOW_CODEX_CLI` 指向已校验的 `.build/codex/codex` 的绝对路径。
- 可沿用 `~/.codex` 的本机登录。在 DataFlow 中发起的新登录使用独立的 `CODEX_HOME`，对应 `PRIVATE / "codex-home"`，安装版默认位于 `~/Library/Application Support/DataFlow/codex-home/`。登录凭据由官方 CLI 管理。应用内退出只影响独立登录，随后可能自动沿用原有的本机登录。勿提交或共享账号目录、授权链接及日志中的登录信息。
- 使用 ChatGPT 登录时，模型请求消耗当前账号的 Codex 额度。若沿用本机已有的 API 密钥登录，调用可能按量计费。应用不提供输入密钥的入口，CLI 子进程也不继承交互式终端的 API 密钥环境变量。认证方式与凭据存储见 [Codex 认证文档](https://developers.openai.com/codex/auth/)。

### 运行与升级

1.6.2 停用了线索和通知相关接口，不再拉取未读数或标记已读。保留 SQLite 的原表和列，升级时不清理旧收藏、备注、通知缓存、草稿、发送记录或规划。以 `notice/` 开头的旧草稿引用只能打开本地副本，可编辑、复制或删除。旧引用不能再用来起草建议、预览发送或手机接续。原帖评论和对评论的回复仍须逐条确认，普通私信草稿仍可在手机上接续。商机调研继续使用搜索与原文分析。

- 打开「账号管理」时，小红书一行只读取本机状态。120 秒内确认的状态可复用，有会话文件也需要确认登录是否有效。手动检查与取码都可取消。内置组件直接等待相关网页元素，页面阶段限时 12 秒。仅在首次导航未收到响应即断开或连接重置时，允许在同一时限内重连一次。已返回的页面不会自动重新加载。后台对组件响应等待 18 秒，含排队和准备的账号请求总预算为 22 秒。关闭面板会取消尚未完成的请求，已发出二维码的扫码确认由组件按原有效期管理。

- [xhs_runtime.py](xhs_runtime.py) 使用随机回环端口，为每个进程单独生成临时令牌，检查监听者属于本次子进程后才使用。浏览器用单独的 HOME，登录记录保存在 DataFlow 数据目录的 `xiaohongshu/session.json`。后台关闭时停止它管理的子进程。启动应用和浏览历史不启动浏览器。
- 1.5 用户先退出旧版并执行 `停止.command`。原收藏、计划、草稿和登录目录均保留。1.6 默认使用新的独立会话。若要继续维护既有外部服务，可在数据目录自行创建单行 `xhs-mode`，内容为 `external`，保留原 `backend-path` 和上游 `private/auth.env`，自行启动受保护的 127.0.0.1:18060 服务。更换模式时先关闭后台。移走该文件恢复内置模式。仅留下旧路径不会启动 Docker。
- 升级上游时同步检查版本、镜像、摘要、授权及登录 API。许可材料包括 [MCP](Resources/Xiaohongshu-MCP-LICENSE.txt)、[Go 组件](Resources/Xiaohongshu-MCP-NOTICES.txt)和[浏览器及第三方组件](Resources/Chromium-NOTICES.txt)。完整包内也保留这些文本。公开分发前需复核第三方源码提供条件、数据平台规则、所有嵌套二进制签名和公证。

### 开发者本机签名版

```bash
scripts/build-app.sh release
.venv/bin/python -B scripts/install-local.py
open /Applications/DataFlow.app
```

正式构建使用本机 Developer ID Application 签名、Hardened Runtime 和 Xcode 的应用图标编译器。若钥匙串中有多个有效身份，设置 `DATAFLOW_SIGN_IDENTITY` 为目标身份的完整 SHA-1 标识。PyInstaller 在独立环境中构建搜索服务。发布前会在临时目录启动两次并检查设置恢复和访问范围。正式安装仅用于本机，未提交公证。

安装前退出应用并等已有搜索完成。安装脚本核对签名、标识、服务状态和所有数据库表，在 `private/backup-native-日期-时间` 留下数据库快照，并在存在规划时一同备份 `plans.json`。全新安装由服务建空库。已有源码版安装会将数据库、规划及可选路径配置迁移至 `~/Library/Application Support/DataFlow`。后续安装沿用该目录。已有正式版会另外备份为 `DataFlow.zip`。安装失败时尝试恢复原应用和服务。手动回退时先退出应用、停止服务，保留一份最新数据库，恢复旧应用后重新启动。不要用旧快照覆盖新创建的搜索记录、规划或草稿。

```bash
codesign --verify --strict --deep /Applications/DataFlow.app
.venv/bin/python -B manage.py status
```

`启动.command` 依次查找本机独立构建、应用程序目录和调试预览版。停止脚本保留本机资料和外部服务。开发时可用 `DATAFLOW_FROM_SOURCE=1 .venv/bin/python -B manage.py restart` 临时切到源码，完成后用不带该环境变量的 `restart` 恢复正式服务。两者共用数据，不可同时占用 18082。

## 可选实机检查

下列旧实机脚本中，`verify-live.py`、`benchmark-content.py` 以及启用真实补读的 `verify-analysis.py` 和 `review-data.py` 使用外部服务的既有路径，只有仍维护旧部署时才运行。它们不会复制内置浏览器会话。新安装包的无账号验证请使用上面的 `verify-native.py`。

- `DATAFLOW_REVIEW_CONTENT=1 DATAFLOW_REVIEW_READING=1 DATAFLOW_REVIEW_RECORD=1 DATAFLOW_REVIEW_FOLDER="$PWD/.impeccable/review/refresh" scripts/review-app.sh` 检查两档窗口的玻璃展开、原生点击区、路书操作和阶段性结果。使用含对比方案与至少两条路线的已有搜索副本。可见封面和地图需要联网。复测录屏时使用空输出目录。
- `.venv/bin/python -B scripts/benchmark-reading.py --pool 12 --count 8` 只取最近一次搜索的编号与卡片到内存，正文从空状态联网读取。用 `--source` 指向旧版本源码目录可按同一参数复测。开发版先运行 `swift build -c release --product DataFlowContent`。
- `.venv/bin/python -B scripts/benchmark-content.py --app dist/DataFlow.app` 使用打包后的服务、临时数据目录和真实 Codex 查询，记录候选、筛选、首条结论与完成时间。会消耗本机服务与 Codex 额度，不应作为离线单测。

- `scripts/review-app.sh` 在单独的调试应用中，用临时数据库副本渲染当前项目的上海散步样例。可用 `DATAFLOW_REVIEW_QUERY` 指定已保存的搜索。屏幕捕获限定在调试进程自己的窗口。加 `DATAFLOW_TEST_OPEN=1` 会额外读取一篇尚未缓存的笔记，核对预览与完整内容。
- 用已有地图的搜索设置 `DATAFLOW_REVIEW_QUERY`、`DATAFLOW_REVIEW_READING=1`、`DATAFLOW_REVIEW_PLACES=1` 和独立的 `DATAFLOW_REVIEW_FOLDER`，运行 `scripts/review-app.sh` 可实测换词、选址与路段。该开关会使用真实地图和 Codex 额度。普通界面回放不调用选址模型。
- 设 `DATAFLOW_REVIEW_WORLD=1`、`DATAFLOW_REVIEW_PLACES=1` 可在已存的海外结果上依次打开全部分析和路线，检查地图定位与切换。指定两日行程搜索并设置 `DATAFLOW_REVIEW_MULTIDAY` 为存档路径时，测试在临时副本上检查合并、按天切换、全程审查和重新打开，涉及真实地图和 Codex 请求。
- 选择包含多条路线的搜索，另设 `DATAFLOW_REVIEW_LIST` 指向含规划的 `plans.json`，可检查路书悬浮按钮、末站留白、列表检索与重新打开流程。调试应用将存档复制到临时位置，只改副本。
- `DATAFLOW_REVIEW_READING=1 DATAFLOW_REVIEW_FOLDER="$PWD/.impeccable/review/reading" scripts/review-app.sh` 检查阅读、加载与窄窗口。可用 `DATAFLOW_RECAPTURE=desktop,expanded` 指定视图。`DATAFLOW_REVIEW_VARIANTS` 接受同批笔记的方案 JSON，`DATAFLOW_REVIEW_MOTION` 指定逐帧采样目录。调试路径只编入 Debug 包。
- 复核视线与光晕时，加上 `DATAFLOW_REVIEW_GAZE=1 DATAFLOW_RECAPTURE=progress,progress-next,progress-mini,progress-compact`。调试窗口自行模拟指针，不移动系统鼠标。设置逐帧采样目录后，可按每秒 30 帧播放 216 帧，查看一整圈光晕。
- `.venv/bin/python -B scripts/verify-live.py` 用已打包的服务在临时目录执行一次真实检索，检查只看原帖时不生成分析。添加 `--map` 可验证步行路线、1 公里范围和来源。两者都会访问小红书并使用 Codex 额度，结果不会写入正式数据库。
- `DATAFLOW_REVIEW_ANALYSIS="$PWD/.build/analysis.json" .venv/bin/python -B scripts/verify-analysis.py` 在临时数据库上用真实 Codex 分析当前查询。默认只使用已有材料，`DATAFLOW_REVIEW_FETCH=1` 允许补读正文，`DATAFLOW_REVIEW_BUNDLE=1` 使用打包的服务。将相同的 `DATAFLOW_REVIEW_ANALYSIS` 和单独的 `DATAFLOW_REVIEW_FOLDER` 传给 `scripts/review-app.sh` 可验证含地图的分析。操作使用当前账号额度，样本保留在本机，不能提交。
- 规划检查使用有多条路线的已存样本，调试应用只对临时副本操作。设置 `DATAFLOW_REVIEW_READING=1`、`DATAFLOW_REVIEW_QUERY`、`DATAFLOW_REVIEW_TRIP` 和 `DATAFLOW_REVIEW_FOLDER` 后执行 `scripts/review-app.sh`。其中 `DATAFLOW_REVIEW_TRIP` 是审查结果 JSON 路径。已有结果时回放，文件缺失时仅在明确设置 `DATAFLOW_LIVE_REVIEW=1` 后访问真实 Codex 并保存结果。地图会联网查路。回放时可将 `DATAFLOW_TRIP_MOVIE` 指向尚不存在的本地 MP4 文件。加上 `DATAFLOW_REVIEW_SKY=1` 可对照同一行程清晨、午后和入夜的时间线。
- 复测已保存的规划时设置 `DATAFLOW_REVIEW_SAVED=1`，并将 `DATAFLOW_REVIEW_TRIP` 改为规划存档路径。调试窗口在临时副本上复现原行程，检查逐站时间、横向、竖向与窄栏，不调用新的 Codex 审查。
- 旧网页源代码和相应的浏览器测试保存在本机迁移前备份中。项目的构建不再包含网页资源。不要提交数据库、原始回复、访问凭据或实际账号截图。

账号管理的两行各用透明标志标识对应服务，不加外层底框。小红书字标来自 [Simple Icons](https://github.com/simple-icons/simple-icons/blob/develop/icons/xiaohongshu.svg)，Codex 单色图形来自 [Lobe Icons](https://github.com/lobehub/lobe-icons/blob/master/packages/static-svg/icons/codex.svg)。两个 SVG、[来源说明](Resources/Account-Logos.txt) 和 [MIT 许可](LOBEHUB-LICENSE) 随应用打包。主界面不重复 DataFlow 标志。搜索方式用系统图标区分，左侧历史记录只显示标题和篇数。

加载动画移植自 Arcspot 设计资产库中的 [Bloub](https://github.com/jeremy-prt/bloub/tree/b4bb3c1b5f93c7b87a2e8d620f667c4093d97749) 旋转状态。SwiftUI 版本保留环带参数、颜色和前后遮挡，按桌面尺寸适配眼睛与循环。应用包附带 [MIT 许可](Resources/Bloub-LICENSE.txt)。

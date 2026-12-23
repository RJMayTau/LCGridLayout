LCGridLayout v24.7-jia（Jia 版，基于 YikeShu19 v24.1）

基于 Kan9e/LCGridLayout 原版 v24、YikeShu19 v24.1 修改的 LiveContainer 宿主侧 UI 插件。v24.2-jia 在网格设置里增加排序模式菜单，v24.3-jia 修正添加时间的取值，v24.4-jia 增加名称 Z 到 A 与最近使用两档，v24.5-jia 增加应用分类（顶部筛选条、批量归类、分类管理），其余功能保持 v24.1 不变。

项目地址：YikeShu19/LCGridLayout
下载：Releases
原版项目：Kan9e/LCGridLayout
许可证：AGPL-3.0

功能

原版功能

* 4 / 5 列切换，图标名称可显示或隐藏
* 搜索应用、下拉刷新
* 长按图标（0.3 秒，带触感）：
    * 按住后移动 → 直接拖动排序，松手保存；顺序会持久化，原生列表若已选自定义排序也会同步
    * 按住后保持不动约 0.35 秒 → 不用松手，菜单就会弹出（隐藏 / 卸载）
    * 长按后很快松手 → 同样弹出菜单
* 底部计数条：显示“共 N 个 App”；连续点 3 次（与原生一致）并通过面容/密码认证后，隐藏应用会出现在网格末尾，重启 LiveContainer 自动上锁
* 加锁应用显示锁标，点按后仍由 LiveContainer 弹原生解锁
* 自定义背景：从系统相册选图（PHPicker，不需要相册权限），最长边压到 2200px 的 JPEG 存在插件自己的目录，重启保留，可随时移除
* 顶部“恢复原生”（带回退图标）一键回到原生列表
* “网格设置”里可切换列数、名称显隐、排序方式、顶部间距（紧凑 / 宽松）、更换或移除背景、导出调试日志
* 排序方式六档：自定义拖动、名称 A 到 Z、名称 Z 到 A、添加时间新到旧、添加时间旧到新、最近使用；只有自定义档允许长按拖动，其他档不会覆盖已拖好的自定义顺序，切回自定义仍在。添加时间按 LiveContainer 写入 LCAppInfo.plist 的 installationDate（无则退回 .app 文件夹创建时间/修改时间），最近使用按同文件的 lastLaunched（从未启动的排在已启动之后、按名称）
* 应用分类：搜索框下方有一排可横滑的分类标签（全部 / 未分类 / 自建分类，都带数量），点一下只看这一类，冷启动保留当前分类；在网格上左右快滑也能直接切换分类（左滑下一个、右滑上一个，按标签顺序循环，带滑入动画；滑标签排本身仍是滚动标签，屏幕边缘留给系统返回）；右上角「归类」可打开批量归类清单（可搜应用名、分类或「未分类」，一次勾选多个应用归入已有或新建分类，归完不退出、可连续分下一批）、新建分类和管理分类（改名、拖动排序、删除，删除后里面的应用变未分类）。长按单个图标也能「设置分类…」。分类只存在插件自己的 NSUserDefaults（应用文件夹 → 分类名），不改 LiveContainer 的任何 plist；搜索同时匹配应用名、分类名和 Bundle ID，分类筛选和六档排序可叠加，自定义档在单个分类里拖动排序只换这一类内部的位置，不会把它们顶到「全部」最前
* 图标点击通过 LiveContainer 的启动逻辑处理，加锁、JIT、容器选择等功能仍由 LiveContainer 原生逻辑负责

v24.1 修复内容

* 修复宫格点击应用后错误启动其他 App 的问题：现在会启动实际点击的目标应用，不再出现点击一个应用却打开 Nyxian 等其他应用的情况。
* 恢复 LiveContainer 原生多任务启动逻辑：根据 LiveContainer 原生逻辑判断是否进入多任务模式，符合条件时调用原生多任务启动方法。
* 恢复多任务悬浮控制：宫格模式启动应用后，LiveContainer 原生的最小化、全屏和关闭等控制功能恢复正常。
* 保留原有启动兼容逻辑：不符合多任务启动条件时，继续使用原有的应用启动方式。
* 统一两种布局的悬浮按钮操作：
    * 单击右下角蓝色悬浮按钮：在宫格布局与原生列表布局之间切换。
    * 长按悬浮按钮：宫格布局下打开设置；原生列表布局下显示提示，告知用户需要先切换到宫格布局才能进入设置。

本次修改主要针对应用启动和布局交互，不改变原版的图标网格、背景、隐藏应用等功能。

环境要求

* LiveContainer 3.8.0 及以上（包括 3.8.0、3.8.2、3.8.11 Nightly 等版本；低于 3.8.0 不支持）
* iOS 15+，arm64
* LiveContainer 支持 Tweak 注入，并能够对导入的 dylib 进行重签
* 需要可供 LiveContainer 使用的签名证书

安装（摘要）

1. LiveContainer → Tweaks → 全局根目录 → Import Tweak，导入 LCGridLayout_v24.7-jia.dylib
2. 点击 Tweaks 页的签名按钮，使用当前证书重签
3. Settings 底部连续点击版本号 5 次 → Developer Settings → 打开 Load Tweaks to LiveContainer Itself
4. 完全退出 LiveContainer，重新打开

细节、排错、回退和删除见 docs/INSTALL.md。

回退与删除

1. 网格内点击“恢复原生”，或进入“网格设置 → 恢复原生列表”
2. 关闭 Developer Settings 里的宿主注入开关，并重启 LiveContainer，插件便不再加载
3. 将 Tweaks 中的 dylib 删除，或将文件改名为 *.disabled（上游 TweakLoader 会跳过）
4. 可选：删除 Library/Logs/LCGridLayout.log 与 Library/Application Support/LCGridLayout/

全程不需要修改 IPA。

技术说明

* 挂载方式：在宿主的“我的应用”页上通过 addChildViewController 叠加一层覆盖层，通过 hitTest 穿透处理触摸事件，内容按安全区排版。
* 不 hook：不 swizzle 任何方法，不抢 key window，不额外挂载手势，因此能够与 LCFloatingMenu 等插件共存。
* 发现宿主：启动后前 1.2 秒按 30ms、之后按 0.1 秒轮询；启动动画期间（前台非活跃）就开始挂载，导航标题还没写入时也接受宿主页。
* 图标：首帧直接读取 .app 内的 AppIcon*.png，之后使用宿主自己的 generateIconForBundleURL:style:hasBorder: 逐个替换为主题图标，不阻塞主线程。
* 应用启动：优先遵循 LiveContainer 原生多任务启动判断和启动方法；不符合多任务条件时使用原有启动逻辑。
* 日志：Library/Logs/LCGridLayout.log，上限 128 KB，超出后重写；设置里可一键导出。

当前状态与测试

* v24.1 已在 LiveContainer 3.8.11 Nightly / iPhone 环境完成实际测试。
* 已验证宫格模式下可以正常启动对应应用，不再错误跳转到其他应用。
* 已验证多任务启动正常，LiveContainer 原生最小化、全屏和关闭等悬浮控制功能恢复。
* 已验证宫格与原生列表之间的切换、悬浮按钮单击和长按操作正常。
* 原版已有的图标网格、自定义背景、隐藏应用等功能予以保留。

尚未完成全面验证：其他 LiveContainer 版本、iPad、横屏以及不同 iOS 版本的兼容性仍需更多设备测试。不同版本的 LiveContainer 如果调整界面结构或启动 API，可能需要进一步适配。

构建

在具备完整 Xcode 和 iPhoneOS SDK 的 macOS 环境中执行：

bash scripts/build.sh

构建产物：

dist/LCGridLayout_v24.1-yikeshu19.dylib

脚本要求完整 Xcode 环境及其 iPhoneOS SDK，只在编译、签名校验、Mach-O 平台/架构和依赖检查全部通过后才复制产物；任一步失败即退出。

版本与文件命名

VERSION 文件中的内容决定构建产物名称。

当前版本文件内容：

24.1-yikeshu19

scripts/build.sh 会根据该内容生成：

dist/LCGridLayout_v24.1-yikeshu19.dylib

同时更新：

dist/LCGridLayout.dylib

使其指向当前版本的动态库。

运行日志会打印实际加载的文件名。以下仅为格式示例：

Host gate passed: LiveContainer 3.8.11 (>= 3.8.0); LCGridLayout_v10.dylib loaded; no method hooks installed

装到设备时，Tweaks 中只能保留一个 LCGridLayout* 文件，多个副本可能会被同时加载，造成冲突。

已知限制

* 依赖 LiveContainer 3.8.x 的界面结构（标题、Tab、TweakLoader 行为）；后续大版本调整界面或内部 API 时可能需要跟进
* 全局 Tweaks 只有 1 个条目时，部分 3.8.0 上游 TweakLoader 会跳过加载，需要至少两个条目
* ad hoc 签名无效，必须在 LiveContainer 内使用当前证书重签
* iPad / 横屏下 4–5 列可能明显留白（单元格宽度按屏宽均分）
* builtinSideStore 这类虚拟应用没有 .app 文件夹，不会出现在网格
* 自定义档不复用原生列表已有的自定义排序（首次需在网格里拖一遍）；名称 / 添加时间档为自动排序，不可拖动
* 自定义背景固定叠加 35% 黑色遮罩，暂不提供透明度调节
* 隐藏 / 卸载是直接修改文件，LiveContainer 的内存模型不会立刻更新；操作后建议完全退出并重新打开一次
* 卸载不会清理钥匙串里的旧条目（原生卸载会清理，但插件无法调用对应的 Swift 接口）
* 卸载只对非共享应用开放；共享应用请在原生列表中操作
* 多任务里正在运行的应用不建议卸载，请先关闭应用再操作
* 要从网格启动隐藏应用，需要关闭 LiveContainer 的“严格隐藏”：该模式下 LC 的 URL 启动不会查找隐藏列表（原生列表能启动，是因为它直接调用内存模型，插件无法调用该接口）。关闭后，LiveContainer 仍会通过 Face ID 等方式保护隐藏应用

变更记录

* v24.7-jia：主界面网格左右快滑直接切换分类（按标签顺序循环），不影响纵向滚动、长按拖动排序和标签排横滑。
* v24.6-jia：「未分类」移到分类标签排和单个应用分类菜单的最后，全部和自建分类在前。
* v24.5-jia：增加应用分类。顶部横滑标签筛选（全部 / 未分类 / 自建分类带数量），「归类」里可批量勾选归类、新建分类、管理分类（改名 / 排序 / 删除），长按图标可单独设置分类；搜索扩展到分类名和 Bundle ID；分类内拖动排序按原槽位合并回全局自定义顺序。
* v24.4-jia：排序增加名称 Z 到 A、最近使用两档（最近使用读 LCAppInfo.plist 的 lastLaunched，与原生列表同源）。
* v24.3-jia：添加时间改读 LCAppInfo.plist 的 installationDate。v24.2 用 .app 文件夹创建时间，LC 解压 IPA 时会还原 IPA 时间戳，刚装的应用会按打包时间/名称排；真机确认后修正。
* v24.2-jia：网格设置增加排序模式菜单（自定义拖动 / 名称 A 到 Z / 添加时间新到旧 / 添加时间旧到新）；非自定义档禁用拖动且不覆盖自定义顺序；搜索状态下同样不写顺序；拖动保存时保留未显示的隐藏应用在自定义顺序中的位置。
* v24.1-yikeshu19：基于原版 v24 修改；修复宫格点击应用后错误启动其他 App 的问题；恢复 LiveContainer 原生多任务启动逻辑及最小化、全屏、关闭等悬浮控制；调整两种布局下的悬浮按钮操作。
* v23–v24：识别宿主的原生搜索框，并将输入同步到网格筛选。
* v20–v22：隐藏应用静默生效，调整长按菜单位置，修复解锁后无法启动的问题。
* v16–v19：长按移动即可拖动，停留则弹出菜单，并缩短识别和等待时间。
* v14–v15：调整底部计数样式，简化长按菜单的系统预览。
* v11–v13：加入拖动排序、隐藏和卸载，以及底部计数和三击认证。
* v7–v10：优化顶部间距与冷启动挂载，支持 LiveContainer 3.8.0 及以上。
* v4–v6：加入自定义背景、按版本命名、图标延后加载和日志导出。
* v1–v3：首个可注入网格，逐步加入锁标、启动错误提示和刷新缓存。

目录

Sources/LCGridLayout.m      插件源码
scripts/build.sh            构建 + 校验 + 复制产物
scripts/verify_macho.py     Mach-O 平台/架构/依赖校验
docs/INSTALL.md             安装、使用、排错、回退与删除
docs/TESTING.md             真机验收清单
VERSION                     当前版本序号（决定产物文件名）

许可证

本项目基于 Kan9e/LCGridLayout 修改，遵循原项目的 AGPL-3.0 许可证。

原作者的版权声明及许可证文件予以保留。修改后的源码及相关构建文件也遵循 AGPL-3.0 的要求。

本项目为社区修改版本，与 LiveContainer 官方项目无关。

修复版本发布者：YikeShu19

LCGridLayout 安装与使用

适用：LiveContainer 3.8.0 及以上（包括 3.8.2、3.8.11 Nightly 等版本），适用于 JIT-Less / 侧载环境，与是否越狱无关。

当前版本：v24.2-jia（Jia 版，基于 YikeShu19 v24.1）

下载：GitHub Releases

文件名：LCGridLayout_v24.2-jia.dylib

SHA-256：

（本地源码版，未编译；编译后以实际产物 SHA-256 为准）

一、安装前确认

1. LiveContainer 版本为 3.8.0 或以上。低于 3.8.0 不支持。
2. 已导入可用于 LiveContainer 的签名证书，否则 Tweaks 页可能不会出现签名按钮，无法完成 dylib 重签。
3. 全局 Tweaks 文件夹里建议至少保留两个条目。部分 LiveContainer 3.8.0 上游 TweakLoader 在全局条目只有一个且没有应用专用文件夹时会跳过加载。保留原有的 LCFloatingMenu 等插件即可满足这一条件。
4. 如果之前安装过旧版 LCGridLayout，先在 Tweaks 页面删除旧文件，避免多个副本同时加载。

二、安装（4 步）

1. 导入 dylib

LiveContainer → Tweaks 标签 → 停在全局根目录（不要进入某个应用专用子文件夹）→ 右上角 Import Tweak → 选择：

LCGridLayout_v24.2-jia.dylib

导入前先删除设备上旧的 LCGridLayout* 文件，避免多个版本同时加载。

2. 重签

停在 Tweaks 页面，点击签名按钮（signature 图标，文案为 Sign），使用当前证书对 dylib 重签。

不要跳过这一步。ad hoc 签名不能代替 LiveContainer 内的重签。

3. 打开宿主注入

Settings → 滚动到底部 → 连续点击版本号文字 5 次 → 出现 Developer Settings → 打开 Load Tweaks to LiveContainer Itself。

4. 重启并验证

从系统多任务界面完全划掉 LiveContainer，再重新打开。

进入“我的应用”页面，如果出现图标网格，说明插件已经成功加载。

首次安装建议先测试普通应用启动，再测试多任务悬浮控制。

如果没有出现网格，请查看下面的排错章节。

三、怎么用

* 网格 / 原生列表切换：网格顶部左侧的“恢复原生”按钮可以回到原生列表；原生列表模式下，点击右下角蓝色悬浮按钮可以返回网格。
* 悬浮按钮：
    * 单击：在宫格布局与原生列表布局之间切换。
    * 长按：宫格布局下打开网格设置；原生列表布局下显示提示，告知用户需要先切换到宫格布局。
* 长按图标（约 0.3 秒，带触感）：
    * 按住后移动：直接拖动排序，松手即保存。
    * 按住后保持不动约 0.35 秒：菜单自动从底部弹出；长按后快速松手也会弹出。
        * 隐藏：写入应用元数据后从网格消失；建议完全退出并重新打开 LiveContainer，让原生列表同步。
        * 卸载（仅非共享应用）：确认后删除应用包，并询问是否同时删除数据容器；操作不可撤销。
* 解锁隐藏应用：网格底部“共 N 个 App”连续点击 3 次，通过系统面容或密码认证后，隐藏应用会显示在末尾；重启 LiveContainer 后自动上锁。
* 网格设置：顶部右侧“网格设置” → 可调整 4 / 5 列、应用名称显隐、排序方式（自定义拖动 / 名称 A 到 Z / 添加时间新到旧 / 添加时间旧到新，当前档带 ✓）、顶部间距（紧凑 / 宽松）、选择或更换背景、移除背景、导出调试日志、恢复原生列表。设置保存在 NSUserDefaults，冷启动后保留。只有自定义档可长按拖动，其他档长按仍可打开隐藏 / 卸载菜单，且不会覆盖自定义顺序。
* 自定义背景：“网格设置 → 选择背景图片” → 从系统相册选择图片 → 自动裁切填充并叠加 35% 黑色遮罩。图片保存在 Library/Application Support/LCGridLayout/background.jpg，最长边压缩到 2200px。重启、切换标签后仍会保留；可在“网格设置 → 移除背景”中删除。不需要相册权限，也不会把图片写进 LiveContainer 的应用目录。
* 刷新：下拉刷新会重新扫描应用目录；从原生列表切回网格也会自动刷新。
* 搜索：顶部搜索框按应用名称过滤，清空搜索内容即可恢复。
* 加锁应用：图标右下角显示锁标，点按后仍由 LiveContainer 弹出原生解锁流程。
* 多任务启动：v24.1 会优先按照 LiveContainer 原生逻辑判断是否进入多任务模式。符合条件时调用原生多任务启动方法，保留最小化、全屏和关闭等悬浮控制；不符合条件时继续使用原有启动方式。

四、排错

日志获取方式

* 插件已经加载：网格 →“网格设置”→“导出调试日志”→ 在系统分享面板中选择 AirDrop 或“存储到文件”。
* 插件没有加载，无法进入网格：可以通过 Mac 上的 Xcode → Window → Devices and Simulators → 选择设备 → Installed Apps 中的 LiveContainer → Download Container，解压 .xcappdata 后查看 AppData/Library/Logs/LCGridLayout.log。
* 查看实时输出：使用 Mac 的 Console.app 选择设备，过滤 LCGridLayout。

日志路径：

Library/Logs/LCGridLayout.log

日志上限为 128 KB，超出后会重写。日志中包含插件加载、宿主识别、应用扫描等信息，可用于判断问题。

常见问题

现象	判断与处理
完全没反应，日志文件也不存在	可能是 dylib 没有加载。检查是否导入全局根目录、是否完成重签、宿主注入开关是否开启，以及全局 Tweaks 条目数量
有加载日志，但没有出现网格	检查是否停留在“我的应用”页面；如果仍未出现，导出日志和界面截图，以便进一步排查宿主界面识别问题
选择背景但没有变化	检查是否出现“背景图片保存失败”提示；确认设备剩余空间，或换一张普通 JPEG / PNG 图片
隐藏或卸载后原生列表仍显示	这是直接修改文件导致的状态不同步，完全退出并重新打开 LiveContainer 即可刷新
卸载选项不可用	共享应用不提供插件内卸载功能，请在原生列表中操作
解锁后点击隐藏应用没有反应	确认 LiveContainer 没有开启“严格隐藏”；如果仍然无法启动，请提供日志
网格少显示某个应用	检查网格设置中的应用数量和日志扫描结果；虚拟应用、隐藏应用或异常应用可能不会出现在网格中
出现挂载日志但看不到网格	检查是否已经切换到原生列表模式，尝试点击右下角蓝色悬浮按钮返回网格
图标显示系统占位图	可能是宿主图标接口异常，记录 iOS 和 LiveContainer 版本并提供日志
点击应用后无法启动	检查是否为隐藏应用、是否开启严格隐藏，并提供对应日志
打开 LiveContainer 后闪退	关闭 Developer Settings 中的 Load Tweaks to LiveContainer Itself，重启后即可停用插件，再提供崩溃日志

如果遇到问题，建议保留发生问题时的截图和日志，不要连续尝试多个设置，以免影响排查。

五、回退与删除

按侵入性从低到高：

1. 只是不想看网格：在网格中点击“恢复原生”，返回原生列表。
2. 暂停加载，保留文件：关闭 Settings → Developer Settings → Load Tweaks to LiveContainer Itself，然后重启 LiveContainer。
3. 停用但保留文件：在 Tweaks 中删除该 dylib，或者将文件改名为 *.disabled（上游 TweakLoader 会跳过）。
4. 彻底删除：在 Tweaks 页面删除该文件并重启；之后可以删除 Library/Logs/LCGridLayout.log 和 Library/Application Support/LCGridLayout/（后者只保存自定义背景）。

NSUserDefaults 中保存的网格设置不会影响 LiveContainer 本身。

全程不需要修改 IPA，也不需要重新安装 LiveContainer。LCFloatingMenu 的设置和文件不受影响。

六、首次试用建议

建议按下面顺序逐项测试：

1. 验证插件挂载：打开 LiveContainer，确认“我的应用”页面出现图标网格。
2. 验证普通应用启动：点击一个普通应用，确认启动的是实际选择的应用，而不是其他应用。
3. 验证多任务控制：启动支持多任务的应用，检查 LiveContainer 原生的最小化、全屏和关闭悬浮控制是否正常。
4. 验证布局切换：单击右下角蓝色悬浮按钮，在宫格与原生列表之间切换。
5. 验证悬浮按钮长按：宫格布局下长按应打开设置；原生列表布局下长按应出现提示。
6. 验证插件共存：确认 LCFloatingMenu 等其他插件仍能正常使用。
7. 验证背景：选择背景图片，切换标签、完全退出并重新打开 LiveContainer，确认背景仍然保留；最后可以尝试移除背景。

如果某一步不符合预期，请停在该步骤，保存日志和截图，再进行排查。

更多兼容性测试见 TESTING.md。

⸻

本项目基于 Kan9e/LCGridLayout 修改，遵循原项目的 AGPL-3.0 许可证。

本项目为社区修改版本，与 LiveContainer 官方项目无关。

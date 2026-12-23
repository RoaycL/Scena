<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/scena-icon-night.png">
    <img src="docs/images/scena-icon-day.png" width="112" height="112" alt="Scena 应用图标">
  </picture>
</p>

<h1 align="center">Scena</h1>

<p align="center">让壁纸成为桌面上的风景。</p>
<p align="center">原生 macOS 壁纸应用 · Wallhaven · Steam 创意工坊 · 动态桌面 · 播放列表</p>
<p align="center">
  <a href="https://github.com/RoaycL/Scena/releases/latest">下载最新版</a> ·
  <a href="CHANGELOG.md">更新记录</a> ·
  <a href="https://github.com/RoaycL/Scena/issues">反馈问题</a>
</p>
<p align="center">macOS 14.0+ · Apple 芯片与 Intel · 支持应用内更新</p>

Scena 将高清图片、动态壁纸和本地素材放在一个应用中。你可以在 Wallhaven、Pixiv、Konachan、4K Wallpapers、MotionBG、Wallsflow 与 Wallpaper Engine 创意工坊中发现壁纸，管理收藏和订阅，导入自己的图片与视频，再用播放列表自动轮换桌面。

## 界面预览

### Wallhaven · 大图浏览

以壁纸为主角的大图预览，配合底部缩略图队列、标签和快捷操作。搜索与筛选收在顶部，预览支持自动轮播。

![Scena 的 Wallhaven 发现页：大图预览、标签和底部缩略图队列](docs/images/discover-wallhaven.png)

### 创意工坊 · 网格与详情

网格浏览壁纸，右侧集中展示预览、类型、分级和订阅信息，可直接订阅、下载或加入播放列表。

![Scena 的创意工坊发现页：壁纸网格、详情预览和下载操作](docs/images/discover-workshop.png)

*以上为实际界面截图；截图中的壁纸版权归各自作者所有。*

## 主要功能

| 功能 | 说明 |
| --- | --- |
| 发现与筛选 | 多个在线图源及 Wallpaper Engine 创意工坊；按图源展示适用的筛选条件，分别记住搜索和排序；工坊支持显示或隐藏动漫内容 |
| 收藏与订阅 | 「全部」合并展示本地 Wallhaven 收藏与工坊订阅；支持收藏夹、Steam 订阅同步，以及从 Wallhaven 线上导入收藏 |
| 本地资料库 | 按来源管理下载内容，导入自己的图片、视频和已有的 Wallpaper Engine 文件夹 |
| 动态桌面 | 播放视频、工坊场景和网页壁纸，支持多显示器、音量、显示器开关及自动暂停 |
| 播放列表 | 侧栏管理多个列表，大图预览与横向缩略图队列；支持命名、多选、拖动排序、撤销及顺序或随机轮换 |
| 下载控制 | 单项或整组暂停、停止、恢复、重试；保存未完成任务，重启后可手动继续 |
| 主题与磨砂 | 日间、夜间或跟随系统；下载与筛选浮层透出模糊背景，应用图标始终跟随系统 |
| 桌面与维护 | 菜单栏控制、全局快捷键、开机启动、外接盘存储，以及带进度的应用内下载更新 |

## 下载与安装

**系统要求：macOS 14.0 或更高版本。Apple 芯片与 Intel Mac 使用同一个安装包。**

1. 前往 [最新发布页](https://github.com/RoaycL/Scena/releases/latest)，下载 `Scena-版本号.zip`。
2. 解压，将 `Scena.app` 拖入「应用程序」目录后打开。
3. 若该版本附有 `SHA256SUMS.txt`，将它与 ZIP 保存到同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt` 校验。部分历史版本（包括 `v1.0.48`）仅提供 ZIP，未附校验文件。

当前安装包使用 Apple Development 签名，尚未经过 Apple 公证。首次打开如遇系统安全检查，请确认文件来自本仓库的发布页，再到「系统设置 → 隐私与安全性」查看提示。

macOS 14 的适配已通过双架构编译和最低版本检查，尚未完成 macOS 14 实机验证。

### 应用内更新

进入「设置 → 关于」检查更新，可直接下载新版并重启安装；下载过程中显示进度及文件大小，也可取消。开启「自动下载更新」后，新版会在后台下载，完成后可选择立即重启，或稍后退出时安装。升级会保留原有设置与素材库。

从 Xcode 构建目录运行的开发版本会打开 GitHub 发布页，避免覆盖开发产物。

## 开始使用

### 浏览、收藏与本地导入

- **发现：** 在顶部来源菜单中选择 Wallhaven 或创意工坊。点击放大镜展开搜索，回车提交、Esc 收起；收起后保留搜索条件，小圆点提示当前有搜索词。
- **收藏：** 默认进入「全部」，合并本地 Wallhaven 收藏与工坊订阅；切换到单个来源后可继续管理收藏夹或订阅。
- **资料库：** 查看本地下载的内容，通过「＋」或菜单栏导入图片、视频，或添加已有的 Wallpaper Engine 文件夹。
- **播放列表：** 在缩略图右键菜单中添加壁纸。左侧选择、新建或重命名列表；队列支持单击预览、双击播放、拖动排序、Command 多选和 Shift 连选，移除后可用 ⌘Z 撤销。

大图预览默认每 5 秒切换，末尾循环；切页或切换来源后重新计时，搜索、筛选和菜单操作期间暂停。手动选择缩略图后，连续 1 分钟无操作才恢复轮播。**预览轮播不会自动更换桌面壁纸**；需要自动更换桌面时，请播放对应列表，并设置轮换间隔及是否随机。

### Wallhaven 账户

普通浏览和本地收藏不需要 API Key。如需将 Wallhaven 线上收藏导入 Scena，在「设置 → 账户」中填写 **API Key 和用户名**，再同步收藏。应用内的收藏操作保存在本地。

### Steam 创意工坊

浏览公开工坊内容不需要先登录。在「设置 → 账户」使用 Steam 手机 App 扫码，持久凭据保存在 macOS 钥匙串，重新启动时自动恢复；社区会话按需续签。凭据被撤销或过期后需要重新授权。

| 用途 | 配置方式 |
| --- | --- |
| 同步与管理订阅 | 默认手机扫码，也可选择 Steam 官方网页登录；Scena 不读取页面中输入的密码 |
| 扫码后的工坊下载 | 使用同一账号直接从 Steam CDN 下载，无需另装 SteamCMD；账号需要已购买 Wallpaper Engine |
| SteamCMD 兼容下载 | 未使用扫码登录时，安装 [SteamCMD](https://developer.valvesoftware.com/wiki/SteamCMD)，在设置中填写账号名，通过「在终端登录」完成密码和 Steam Guard 验证 |

SteamCMD 管理自己的独立登录缓存；网页登录成功不代表 SteamCMD 已登录。实现与验证说明见 [Steam 认证文档](docs/steam-authentication.md)。

Scena 与 Windows 上的 Wallpaper Engine 使用同一 Steam 账号的订阅列表。启用「自动下载其他设备上新订阅的壁纸」后，应用会先扫描本地素材，再将缺失的可播放内容加入下载队列。**同步的是订阅列表，壁纸文件仍需在每台设备上分别下载。**

### 下载暂停与恢复

打开顶部「下载任务」控制工坊单项或整组任务。Steam CDN 下载支持分片校验、进度与恢复；SteamCMD 下载暂停会终止当前进程并保留部分文件，恢复时由 SteamCMD 校验和复用。同批任务中断时，其他未完成条目会重新排队。

每批数量可在设置中选择 **1～10 项**。SteamCMD 同批共用一次登录、逐项下载；Steam CDN 使用受限并发。重启应用后，未完成任务可手动恢复。普通在线图源的下载使用缩略图或详情中的下载按钮，不属于工坊任务队列。

### 工坊壁纸更新

应用启动时及运行期间每 30 分钟检查已下载的工坊内容，也可通过顶部更新菜单或「设置 → 创意工坊」手动检查。检测到新版后，详情与缩略图显示「可更新」，支持单项更新或更新全部。旧版本记录缺失的内容单独显示「校验旧记录」，不混入更新全部。「自动更新已下载的工坊壁纸」默认关闭，开启后只将确认有新版的内容排队；不会恢复用户已暂停、停止或失败的任务。

旧版本下载及导入的壁纸没有远程版本记录，首次显示「需要校验版本」，校验成功后建立记录。更新与普通下载共用队列，支持暂停、恢复和停止；重启后仍保留更新意图。先下载到暂存目录，完整后再换入，失败保留旧版。Steam CDN 会复用未变化的文件，更新成功后刷新本地预览并重新加载正在播放的同一工坊壁纸。隐藏、删除或无法获取版本的条目不会被当作已是最新。详细边界见 [工坊更新说明](docs/workshop-updates.md)。

### 网页壁纸交互与源文件播放

已下载的网页壁纸可通过详情中的手形按钮、右键菜单或「动态壁纸 → 进入网页壁纸交互」操作。交互时壁纸临时置于前台，支持网页按钮、拖拽、滚轮和键盘；按 **Esc** 或点「退出交互」返回桌面，当前网页实例继续运行。交互期间暂停播放列表轮换，切换到其他 App、切换壁纸或系统休眠时自动退出。

「设置 → 创意工坊 → 下载后自动转为视频」同时控制是否优先播放转换视频：**关闭后，桌面和预览都使用源文件**，已生成的视频保留，正在进行的自动转换会停止。开启后才会选用有效转换视频；原生视频壁纸始终使用原视频。进入网页交互时也会使用源网页，转换视频无法提供交互。详见 [网页交互说明](docs/workshop-interaction.md)。

### Pixiv 与 Wallsflow

Pixiv 支持公开榜单和插画/漫画关键词搜索，下载作品第一页的原图；暂不支持多页漫画整本下载。男性向、女性向为综合榜，不显示不适用的类型筛选。在「设置 → 账户」中打开官方网页登录。登录页使用独立的持久浏览器资料，保留双重验证的浏览器状态，不与 Safari 共享登录；页面报错时可点击「重新加载登录页」重试。网页完成登录并返回 Pixiv 主站后才校验会话，验证成功后将凭据保存到系统钥匙串，启动时重新验证和恢复；若保存失败，会提示仅本次使用并提供重试。未登录时搜索最多浏览 10 页，默认仅显示全年龄内容；登录后可按账号权限选择受限榜单及 R-18 / R-18G 内容，仍受 Pixiv 服务端和账号的浏览设置限制。筛选支持搜索范围、日期、宽高范围、画幅、AI 显隐和创作工具；热门排序、收藏数范围需要 Pixiv 高级会员。漫画下载第一页，动图目前仅展示和下载静态封面。榜单与搜索分别显示可用条件，登录恢复后会恢复上次筛选，退出登录后回到全年龄。详细参数与验收范围见 [Pixiv 筛选说明](docs/pixiv-filters.md)。真实受限内容与会员筛选尚未完成账号验收。

Wallsflow 当前作为实验性图源提供，支持解析官网当前卡片中的封面、标题和 MP4 预览地址；原始视频仍在下载时从详情页解析。遇到 Cloudflare 安全验证时，可在内置浏览器中手动完成；应用确认原页面可以正常访问后，关闭验证窗口会继续之前的搜索、下载或应用操作。取消验证则停止该操作，不会把验证页保存成视频。验证通过的 Cookie 会保存到系统钥匙串，验证浏览器资料与 Steam、Pixiv 分别隔离；重启后可复用有效凭据，但受站点有效期和本地最长 24 小时限制；再次被拦截时需要重新验证。站点可能不接受验证后的原生网络请求，验证不保证成功；人工验证及真实下载尚未完成验收。

### 常用快捷键

以下快捷键用于主窗口；输入文字时，按键优先交给输入框。

| 操作 | 快捷键 |
| --- | --- |
| 展开搜索 | ⌘F 或 `/` |
| 收起搜索 / 关闭浮层 | Esc |
| 预览上一张 / 下一张 | ← / → |
| 设为壁纸 | Return |
| 隐藏 / 显示界面 | 空格 |
| 切换全屏 | F |
| 导入图片或视频 | ⌘O |

播放列表中的空格用于暂停或继续播放。全局快捷键可在「设置 → 通用」中自行配置。

## 存储与兼容性

### 素材保存位置

在设置中选择保存位置，可使用外接盘。选择统一存储位置后，素材按来源整理为：

```text
Scena/
├── Wallhaven/
├── Konachan/
├── Pixiv/
├── 4K Wallpapers/
├── MotionBG/
├── Wallsflow/
├── Wallpaper Engine/steamapps/workshop/content/431960/
└── Imported/
```

资料库会自动读取上述下载与导入目录，无需另外配置扫描位置。App 不再额外扫描 Steam 默认工坊目录；未设置自定义存储位置时，仍自动读取 App 实际使用的默认下载目录。通过资料库「＋」添加的外部工坊目录和既有记录仍参与读取，原文件保持在原处。

### 工坊播放支持

- **视频：** 使用系统原生播放器，支持本地导入视频及工坊中的可识别视频文件。
- **场景：** Apple 芯片、macOS 15 以上可用原生 Metal 引擎播放，需要先在「设置 → 场景引擎」里用已购买 Wallpaper Engine 的 Steam 账号下载共享资源，或选择已有的安装目录。其他情况通过 [webwallgl](https://github.com/oneincase/webwallgl) 在 WebKit 中渲染。
- **网页：** 通过 webwallgl 在 WebKit 中渲染。
- **兼容性边界：** 复杂场景、特定效果或依赖 Windows 功能的内容可能无法完整呈现；Windows「应用」类型壁纸不支持播放。

遇到无法播放的内容，请在 [Issues](https://github.com/RoaycL/Scena/issues) 中提供工坊链接、macOS 版本和问题表现。

## 从源码构建

使用 Xcode 打开 `wallhaven.xcodeproj`，选择 `wallhaven` scheme。产品名称为 `Scena.app`，工程和 scheme 名称仍保留 `wallhaven`。Kingfisher 依赖由 Swift Package Manager 获取，本地构建需要配置自己的签名团队。

当前发布构建使用 Xcode 27.0；应用最低系统版本为 macOS 14.0。

当前源码还需要 Python 3 和 .NET SDK（`helpers/ScenaSteamService/global.json` 固定为 10.0.402，允许同一功能带的更新补丁）。先生成两种架构的认证组件及 Xcode 文件清单，再构建应用。普通用户安装打包后的 `.app` 无需安装 .NET 或 Python。

原生场景引擎由 `scripts/build-scene-engine.sh` 从固定版本的源码编译（需要 Apple 芯片、CMake 和 rustup，中间文件约 3 GB，可用 `SCENA_ENGINE_WORK` 指定位置）。我们对引擎的修改在 `scripts/scene-engine-patches/`。

```bash
# 首次构建，或认证组件源码/依赖变更后执行
bash scripts/build-steam-service.sh
# dotnet 不在 PATH 时：SCENA_DOTNET=/路径/dotnet bash scripts/build-steam-service.sh

# 首次构建，或引擎版本/补丁变更后执行
bash scripts/build-scene-engine.sh

# 开发构建
xcodebuild -project wallhaven.xcodeproj -scheme wallhaven -configuration Debug build

# Apple 芯片与 Intel 双架构构建
xcodebuild -project wallhaven.xcodeproj -scheme wallhaven \
  -configuration Release -destination 'generic/platform=macOS' \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build

# 单元测试
xcodebuild test -project wallhaven.xcodeproj -scheme wallhaven \
  -destination 'platform=macOS' -only-testing:wallhavenTests
```

<details>
<summary>发布维护</summary>

1. 更新工程的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`，在 [CHANGELOG.md](CHANGELOG.md) 添加说明。
2. 构建并校验 Release 安装包，提交代码和对应的 `v版本号` 标签。
3. 上传包含顶层 `Scena.app` 的 ZIP 到 GitHub Release，并附上发布说明。建议同时生成、上传 `SHA256SUMS.txt`，让下载者可以核对文件完整性。
4. 核对线上版本、架构、签名及下载文件的完整性。

[`scripts/release.sh`](scripts/release.sh) 提供认证组件构建、应用打包和创建 Release 的辅助流程，支持 `--draft`；目前脚本仅上传 ZIP，校验文件需另行生成并上传：

```bash
# VERSION 应与本次发布的版本号一致
VERSION=1.0.48
(cd build/release && shasum -a 256 "Scena-$VERSION.zip" > SHA256SUMS.txt)
gh release upload "v$VERSION" build/release/SHA256SUMS.txt --repo RoaycL/Scena
```

必须对本次实际上传的 ZIP 计算校验和，不要复用其他构建的结果。应用的更新功能读取本仓库最新的正式 Release。认证组件采用自包含运行时，会增加安装包体积；完整依赖许可随组件一起打包。

</details>

## 致谢

- [webwallgl](https://github.com/oneincase/webwallgl)（MIT）：Wallpaper Engine 场景与网页渲染。
- [WallpaperMachine](https://github.com/MMFoundation/WallpaperMachine)（GPL-3.0-only）：原生 Metal 场景引擎，作为单独的动态库使用；依赖许可见应用内 `scene-engine-licenses.txt`。
- [Kingfisher](https://github.com/onevcat/Kingfisher)（MIT）：图片加载与缓存。
- [SteamKit2](https://github.com/SteamRE/SteamKit)（LGPL）：源码开发版的 Steam 扫码认证与社区会话；通过独立进程调用，依赖许可见应用内 `Contents/Resources/SteamService/`。
- [linux-wallpaperengine](https://github.com/Almamu/linux-wallpaperengine)、[RePKG](https://github.com/notscuffed/repkg)：目录与格式约定参考。

## 许可

Scena 以 [GPL-3.0](LICENSE) 许可发布。安装包不包含 Wallpaper Engine 的共享资源。

Scena 与 Steam、Wallpaper Engine、Wallhaven 均无官方关联。壁纸内容的版权归各自作者所有，请遵守作者及平台的使用要求。

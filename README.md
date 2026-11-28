# Easy DSH

用 Flutter 写的 DeepSeek Harness 客户端。它用三种方式把一台 Harness 装进你的手机、平板和桌面：通过 tailcat 远程访问插件的隧道，直连局域网或公网上的 `dsh web`，或者直接在这台设备上跑一个本地 DSH。

Easy DSH 是一个**非官方**客户端，与 DeepSeek 没有隶属或背书关系。插件方式连接的是在 DeepSeek Harness 上安装了 [Tailcat 远程访问插件](https://github.com/ds-hu/dsh-tailcat-remote) 的机器；直连和本地方式不需要插件。

[English](README.en.md)

![桌面端：助手列表与实时链路](docs/screenshots/home-dark.png)

## 能做什么

- **三种连法，一个列表**：添加助手时先选它在哪里运行——本地部署，还是远程连接；远程连接再选插件或直连。三种方式保存在同一个助手列表里。
- **插件连接（推荐）**：扫码或粘贴 `tc…` 地址，走 tailcat 隧道，穿透 NAT，必要时自动中继。实时延迟画在链路上：直连实线、中继虚线并标出区域。
- **直接连接**：粘贴 `dsh web` 启动时打印的地址（含启动令牌），不装插件、不走隧道。添加前会先探测：端口是否可达、对面是不是 dsh web、延迟多少，都当场告诉你。
- **本地部署**：在这台设备上装一个只属于它的 DSH。Android 用 PRoot + Ubuntu（版本在部署时选，镜像和 Node 按需下载，不内置在安装包里）；iOS 用 iSH + Alpine；桌面直接用系统 Node，缺了就在应用目录里装一个便携版。全程不需要管理员权限。
- **本地管理**：本地 DSH 有独立的页面——启动/停止、打开界面、检查并更新 DSH 版本、浏览和编辑沙箱工作区文件、管理传给 DSH 的环境变量、看运行日志、移除整个环境。
- **自动打开**：每个助手的设置里都有「打开应用时自动打开这个 DSH」。同一时间只有一个助手会自动打开。
- **显示公钥**：插件方式下每台服务器一个独立身份，添加后先给你看本机公钥，方便贴进服务器的白名单。
- **内置浏览器**：Android、iOS、macOS、Windows 直接在应用里打开 Harness 界面，HTTP、WebSocket、SSE 原样通过；Linux 用系统浏览器。

![手机端：中继链路与探测历史](docs/screenshots/detail-relayed.png)

## 怎么用

点「添加一个 DSH AI 助手」，先选它在哪里运行。

**插件连接（推荐）**

1. 在装了 Harness 的机器上打开 Tailcat 远程访问面板，拿到 `tc…` 地址或二维码。
2. 选「远程连接」→「插件连接（推荐）」，扫码、粘贴或导入二维码。
3. 如果服务器开了白名单，先复制这台设备的公钥加到白名单里。
4. 点连接。看到延迟数字稳定下来，就可以打开 Harness 了。

**直接连接**

1. 在跑 Harness 的机器上启动 `dsh web`（默认打印 `http://127.0.0.1:3080/?token=…`）。要从别的设备访问，用 `--host <地址> --trusted-host <你访问时用的地址>` 启动，或者在它前面放反向代理。
2. 选「远程连接」→「直接连接」，粘贴打印出来的完整地址（带令牌）——局域网、公网都可以；HTTPS 也可以，公网建议用 `--tls-cert` 或反向代理。
3. 添加前会探测；通过后「添加并连接」。

**本地部署**

1. 选「本地部署」。Android 会列出可用的 Ubuntu LTS 版本，选一个（默认最新）。
2. 点「开始部署」。会依次准备运行环境、Linux 镜像、基础组件、Node.js 和 DSH，每一步都有进度和日志。
3. 完成后直接打开界面；之后从助手的详情页或管理页启动、停止、更新、管理文件和环境变量。

![添加助手：选择连接方式](docs/screenshots/add-server.png)

主题跟随系统，下面是浅色下的空状态：

![浅色主题：还没有助手](docs/screenshots/empty-light.png)

## 平台

| 平台 | Harness 界面 | 扫码 | 本地部署 | 本地环境 |
| --- | --- | --- | --- | --- |
| Android 8+ | 应用内 | 相机 | 是（64 位） | PRoot 5.1 + Ubuntu LTS |
| iOS 15+ | 应用内 | 相机 | 是（arm64 真机） | iSH + Alpine |
| macOS 13+ | 应用内 | 相机 | 是 | 系统 Node，或便携版 |
| Windows 10+ | 应用内（WebView2） | — | 是 | 系统 Node，或便携版 |
| Linux | 系统浏览器 | — | 是 | 系统 Node，或便携版 |

Android 安装包按 ABI 分成三个：绝大多数手机用 `arm64`，老设备用 `armv7`，模拟器用 `x86_64`。本地部署需要 64 位且 Node.js 仍在支持 32 位 ARM 之前的版本，所以 `armv7` 只支持插件和直连。

本地部署会把镜像、Node、DSH 和工作区都放在应用的私有目录里，卸载应用即全部删除。细节和构建要求见 [docs/platforms.md](docs/platforms.md)。

## 从源码跑

```sh
flutter pub get
flutter gen-l10n
flutter run -d <设备>
```

构建产物由 GitHub Actions 生成：`build.yml` 出五个平台的包，`release.yml` 在打上 `v*` 标签后把同一批包发布到 Releases。端到端测试在 `e2e.yml`：本机 DERP 中继 + 假 Harness 门 + 真实隧道，见 [docs/e2e.md](docs/e2e.md)。

## 许可与致谢

Easy DSH 自己的代码是 MIT。鲸鱼标志与应用图标来自 DeepSeek Harness（MIT）；隧道来自 [libtailcat](https://github.com/cuplivo/libtailcat) 与 [Tailcat](https://github.com/tailscale/tailcat)（BSD 3-Clause）；字体为 IBM Plex（OFL 1.1）。

本地部署引入了两个第三方运行时：Android 的 Termux PRoot 是可执行文件形式的独立进程（GPL-2.0-or-later 等，见 `android/app/src/main/jniLibs/NOTICE`）；iOS 的 iSH 以 GPLv3 + App Store 例外静态链接进应用，因此 **包含本地部署的 iOS 构建是 GPLv3 组合作品**（出处、补丁和源码见 `ios/sandbox/NOTICE`）。完整说明见 [NOTICE](NOTICE)。

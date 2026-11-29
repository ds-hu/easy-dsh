# Easy DSH

DeepSeek Harness 的手机、平板与桌面客户端。三种方式把一台 Harness 装进设备：通过 Tailcat 插件的隧道，直连局域网或公网上的 `dsh web`，或者直接在这台设备上跑一个本地 DSH。

Easy DSH 是**非官方**客户端，与 DeepSeek 没有隶属或背书关系。

[English](README.en.md)

![桌面端：三个助手，一条实时链路](docs/screenshots/home-dark.png)

## 能做什么

- **三种连法，一个列表。** 添加助手时先选本地部署还是远程连接，远程再选插件或直连。
- **插件连接（推荐）。** 扫码或粘贴 `tc…` 地址，tailcat 隧道负责穿透与中继。实时延迟画在链路上，直连是实线，中继是琥珀色虚线。
- **直接连接。** 粘贴 `dsh web` 打印的地址（含启动令牌），不装插件。添加前先探测端口、确认对面是 DSH、量一次延迟。
- **本地部署。** 在这台设备上装一个只属于它的 DSH，不需要管理员权限，不需要另一台机器。
- **外观跟随系统。** 默认跟随系统深浅，也可以手动固定浅色或深色。
- **本地管理。** 启动、停止、更新 DSH；浏览和编辑沙箱工作区；管理环境变量；看服务日志；移除整个环境。
- **自动打开。** 每个助手都能设为「打开应用时自动打开这个 DSH」，同时只有一个。

![添加助手：先选它在哪里运行](docs/screenshots/add-choose.png)

## 怎么用

**插件连接（推荐）**：在 Harness 机器上打开 Tailcat 面板，复制 `tc…` 地址或二维码；选「远程连接」→「插件连接（推荐）」，扫码或粘贴；如果服务器开了白名单，先把本机公钥贴进去；连接，等延迟稳定，打开 Harness。

**直接连接**：在 Harness 机器上启动 `dsh web`；选「远程连接」→「直接连接」，粘贴打印出来的完整地址；探测通过后「添加并连接」。要从别的设备访问，记得用 `--host` 和 `--trusted-host` 启动，公网建议加 TLS。

**本地部署**：选「本地部署」，Android 选一个 Ubuntu 版本，点「开始部署」；运行环境、Linux 镜像、Node.js 和 DSH 依次准备好后直接打开界面。

![插件连接：本机公钥](docs/screenshots/add-server.png)

![手机端：中继链路与探测历史](docs/screenshots/detail-relayed.png)

## 平台

| 平台 | Harness 界面 | 扫码 | 本地部署 |
| --- | --- | --- | --- |
| Android 8+ | 应用内 | 相机 | 是（64 位） |
| iOS 15+ | 应用内 | 相机 | 是（arm64 真机） |
| macOS 13+ | 应用内 | 相机 | 是 |
| Windows 10+ | 应用内 | — | 是 |
| Linux | 系统浏览器 | — | 是 |

本地环境放在应用私有目录里，卸载应用即全部删除。各平台的具体做法、构建要求和限制见 [docs/platforms.md](docs/platforms.md)。

主题跟随系统，下面是浅色下的空状态：

![浅色主题：还没有助手](docs/screenshots/empty-light.png)

## 从源码跑

```sh
flutter pub get
flutter gen-l10n
flutter run -d <设备>
```

构建产物来自 GitHub Actions：`build.yml` 出五个平台的包，`release.yml` 在 `v*` 标签上发布同一批包；端到端测试在 `e2e.yml` 里跑真实隧道，见 [docs/e2e.md](docs/e2e.md)。

## 许可

Easy DSH 自己的代码是 [AGPL-3.0](LICENSE)。鲸鱼标志与图标来自 DeepSeek Harness（MIT）；隧道来自 [libtailcat](https://github.com/cuplivo/libtailcat) 与 [Tailcat](https://github.com/tailscale/tailcat)（BSD 3-Clause）；字体是 IBM Plex（OFL 1.1）。

本地部署引入第三方运行时：Android 的 Termux PRoot 以独立进程运行（GPL-2.0-or-later 等），iOS 的 iSH 以 GPLv3 + App Store 例外链接进应用，**含本地部署的 iOS 构建是 GPLv3 组合作品**，这些部分仍适用各自的许可。完整说明见 [NOTICE](NOTICE)。

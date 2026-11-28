# Easy DSH

用 Flutter 写的 DeepSeek Harness 客户端。装上它，把你的一台 Harness 装进手机、平板和桌面：扫码或粘贴地址，点一下连接，剩下的交给 tailcat 的隧道。

Easy DSH 是一个**非官方**客户端，与 DeepSeek 没有隶属或背书关系。它连接的是在 DeepSeek Harness 上安装了 [Tailcat 远程访问插件](https://github.com/ds-hu/dsh-tailcat-remote) 的机器。

[English](README.en.md)

![桌面端：服务器列表与实时链路](docs/screenshots/home-dark.png)

## 能做什么

- **扫码即连**：Harness 面板里的二维码直接扫进来；桌面端也可以粘贴地址或者导入二维码截图。
- **看得见链路**：实时探测延迟，直连画实线、走中继画虚线并标出中继区域。连接好不好，一眼就知道。
- **显示公钥**：每台服务器一个独立身份，添加后先给你看本机公钥，方便贴进服务器的白名单。
- **多台服务器**：每个 Harness 单独保存地址、身份和端口，列表里排序、改名、删除，随时切换。
- **内置浏览器**：Android、iOS、macOS、Windows 直接在应用里打开 Harness 界面，HTTP、WebSocket、SSE 原样通过。

![手机端：中继链路与探测历史](docs/screenshots/detail-relayed.png)

## 怎么用

1. 在装了 Harness 的机器上打开 Tailcat 远程访问面板，拿到 `tc…` 地址或二维码。
2. 在 Easy DSH 里点「添加服务器」，扫码、粘贴或导入二维码。
3. 如果服务器开了白名单，先复制这台设备的公钥加到白名单里。
4. 点连接。看到延迟数字稳定下来，就可以打开 Harness 了。

![添加服务器：出示本机公钥](docs/screenshots/add-server.png)

默认跟随系统的深色与浅色主题，下面是浅色下的空状态：

![浅色主题：空状态](docs/screenshots/empty-light.png)

## 平台

| 平台 | Harness 界面 | 扫码 | 从图片导入二维码 |
| --- | --- | --- | --- |
| Android 8+ | 应用内 | 相机 | 是 |
| iOS 15+ | 应用内 | 相机 | 是 |
| macOS 13+ | 应用内 | 相机 | 是 |
| Windows 10+ | 应用内（WebView2） | — | 是 |
| Linux | 系统浏览器（隧道在应用内） | — | 是 |

Android 安装包按 ABI 分成三个：绝大多数手机用 `arm64`，老设备用 `armv7`，模拟器用 `x86_64`。

Linux 上没有可嵌入的 WebView，所以隧道留在应用里，页面交给默认浏览器打开。细节和构建要求见 [docs/platforms.md](docs/platforms.md)。

## 从源码跑

```sh
flutter pub get
flutter gen-l10n
flutter run -d <设备>
```

构建产物由 GitHub Actions 生成：`build.yml` 出五个平台的包，`release.yml` 在打上 `v*` 标签后把同一批包发布到 Releases。端到端测试在 `e2e.yml`：本机 DERP 中继 + 假 Harness 门 + 真实隧道，见 [docs/e2e.md](docs/e2e.md)。

## 许可与致谢

MIT。鲸鱼标志与应用图标来自 DeepSeek Harness（MIT）；隧道来自 [libtailcat](https://github.com/cuplivo/libtailcat) 与 [Tailcat](https://github.com/tailscale/tailcat)（BSD 3-Clause）；字体为 IBM Plex（OFL 1.1）。完整说明见 [NOTICE](NOTICE)。

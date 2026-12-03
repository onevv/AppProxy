<div align="center">

<br />

<img src="AppProxy/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="120" height="120" alt="AppProxy" />

<h1>AppProxy</h1>

<p><strong>轻量、优雅的 macOS 按应用代理工具</strong></p>

<p>无需开启全局 TUN，只让你选中的应用走代理。<br />其余所有软件保持原生直连，互不干扰。</p>

<br />

<a href="https://github.com/onevv/AppProxy/releases/latest">
  <img src="https://img.shields.io/badge/下载-macOS%20安装包-0071E3?style=for-the-badge&logo=apple&logoColor=white" height="34" alt="下载 macOS 版本" />
</a>

<br /><br />

<p>
  <a href="https://github.com/onevv/AppProxy/releases"><img src="https://img.shields.io/badge/macOS-13.0%2B-1D1D1F?style=flat-square" height="20" alt="macOS 13+" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-16A34A?style=flat-square" height="20" alt="GPL-3.0" /></a>
</p>

<p>
  <a href="README.md">English</a> &nbsp;·&nbsp; <strong>简体中文</strong> &nbsp;·&nbsp; <a href="https://onevv.github.io/AppProxy/">项目官网</a>
</p>

<br />

</div>

> [!IMPORTANT]
> **合规声明** — AppProxy 仅作为 macOS 本地网络流量路由与开发调试工具，**不内置、不提供、不推荐任何代理节点服务或翻墙服务**。请严格遵守当地法律法规，严禁用于任何违法违规用途。

<br />

## 为什么需要 AppProxy？

在 macOS 上，不少桌面应用、IDE 或后台子进程会忽略系统的代理设置。以往被迫开启全局 TUN 接管整台 Mac 的所有流量，往往会导致其它软件变慢或内网访问异常。

```text
  已勾选的应用  ──▶  AppProxy  ──▶  你的代理服务（SOCKS5 / HTTP）
  其它所有应用  ──────────────────▶  原生直连（完全不受影响）
```

<br />

## 核心亮点

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🎯 按应用精准接管</h3>
      直接从 <code>/Applications</code> 勾选目标软件，或添加自定义路径，自动覆盖其后台子进程。
    </td>
    <td width="50%" valign="top">
      <h3>🔄 自动跟随系统代理</h3>
      系统代理开关或端口变更时自动热更新，也可随时手动指定任意 SOCKS5 / HTTP 代理地址。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>⚡ 按需拦截 QUIC</h3>
      仅对勾选应用拦截 UDP 443，让其平滑回退到 TCP，不再悄悄绕过代理。
    </td>
    <td width="50%" valign="top">
      <h3>📊 实时日志与自动恢复</h3>
      随时查看代理命中记录；上游代理断开时秒级提醒，休眠唤醒或切网后自动恢复。
    </td>
  </tr>
</table>

<br />

## 适用场景

- **本地抓包与接口调试** — 让不遵循系统代理的桌面软件定向接入本地调试代理端口。
- **内网环境适配** — 仅让指定办公或开发工具走内网代理，不影响日常软件正常联网。
- **清爽的日常体验** — 常驻菜单栏一键启停，按应用自由控制，告别频繁切换全局网络模式。

<br />

## 透明构建与隐私承诺

- **100% 由 GitHub Actions 公开构建** — Releases 中发布的每一个 `.dmg` 安装包，均直接基于本仓库公开源码通过 [release.yml](.github/workflows/release.yml) 全自动编译、Developer ID 签名并经 Apple 公证，构建日志全程公开并附带 `SHA256SUMS.txt` 校验和，确保安装包与源码完全一致、绝无私货。
- **仅版本更新会联网** — 除了把勾选的应用转发到你配置的代理，AppProxy 只在检查更新时访问 GitHub（读取更新列表、下载已签名的安装包）。不上传使用数据，无统计、无遥测。

<br />

## 快速上手

> [!NOTE]
> 系统要求：**macOS 13.0+**，配合任意可用的 SOCKS5 或 HTTP 代理服务使用。

**01 &nbsp; 下载安装**
前往 [Releases](https://github.com/onevv/AppProxy/releases/latest) 下载 `AppProxy-v*.dmg`，将 **AppProxy.app** 拖入 **Applications（应用程序）**。

**02 &nbsp; 开启网络扩展权限**
打开 AppProxy → **概览** → 点击 **安装扩展**。
前往 **系统设置 → 通用 → 登录项与扩展 → 扩展 → 网络扩展**，点击右侧 **ⓘ** 开启 **AppProxy**。

**03 &nbsp; 添加应用即可生效**
打开代理开关，在 **应用规则** 中勾选需要代理的应用，配置实时生效、无需重启。

> [!TIP]
> 正式版会自动检查 GitHub 更新，下载、安装、删除安装包并重启。重启后请再点击一次 **安装扩展 / 升级系统扩展**，确保系统加载新版扩展。

<br />

<details>
<summary><strong>彻底卸载</strong></summary>

<br />

1. 打开 AppProxy → **系统扩展** → 点击 **卸载扩展**。
2. 退出应用并删除 `/Applications/AppProxy.app`（如系统提示等待卸载，重启 Mac 后自动清理）。

</details>

<details>
<summary><strong>从源码构建</strong></summary>

<br />

依赖 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）：

```bash
cp Config/Local.env.example Config/Local.env
# 编辑 Config/Local.env 填入你的 DEVELOPMENT_TEAM 等配置

./scripts/build_and_install.sh           # Debug 构建并安装
./scripts/build_and_install.sh --release # Release 构建并安装
./scripts/release.sh                     # 签名、公证并打包 DMG
```

</details>

<br />

## Star 趋势

> 如果 AppProxy 帮你告别了频繁切换全局 TUN 的烦恼，欢迎点个 ⭐ **Star** 支持一下，让更多 macOS 用户发现它！

<div align="center">
  <a href="https://star-history.com/#onevv/AppProxy&Date">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=onevv/AppProxy&type=Date&theme=dark" />
      <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=onevv/AppProxy&type=Date" />
      <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=onevv/AppProxy&type=Date" width="680" />
    </picture>
  </a>
</div>

<br />

---

<div align="center">

<sub>
本项目基于 <a href="LICENSE">GNU GPL-3.0</a> 开源，按“现状（AS IS）”提供，不附带任何担保。<br />
本工具不提供任何代理节点或翻墙服务；使用者须严格遵守当地法律法规并自行承担使用后果。
</sub>

</div>

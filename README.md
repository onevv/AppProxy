<div align="center">

<br />

<img src="AppProxy/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="120" height="120" alt="AppProxy" />

<h1>AppProxy</h1>

<p><strong>Per-app proxy for macOS. No global TUN required.</strong></p>

<p>Route only the apps you choose through your proxy server.<br />Everything else stays direct, fast, and untouched.</p>

<br />

<a href="https://github.com/onevv/AppProxy/releases/latest">
  <img src="https://img.shields.io/badge/Download-for%20macOS-0071E3?style=for-the-badge&logo=apple&logoColor=white" height="34" alt="Download for macOS" />
</a>

<br /><br />

<p>
  <a href="https://github.com/onevv/AppProxy/releases"><img src="https://img.shields.io/badge/macOS-13.0%2B-1D1D1F?style=flat-square" height="20" alt="macOS 13+" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-16A34A?style=flat-square" height="20" alt="GPL-3.0" /></a>
</p>

<p>
  <strong>English</strong> &nbsp;·&nbsp; <a href="README_ZH.md">简体中文</a> &nbsp;·&nbsp; <a href="https://onevv.github.io/AppProxy/">Website</a>
</p>

<br />

</div>

> [!IMPORTANT]
> **Compliance Notice** — AppProxy is strictly a local network routing and debugging utility for macOS. **It does not include, provide, or recommend any proxy nodes, VPN services, or circumvention services.** Users must comply with all applicable local laws and regulations.

<br />

## Why AppProxy?

Many macOS desktop apps, IDEs, and background helper processes ignore system proxy settings. Turning on a global TUN mode captures *every* connection on your Mac — slowing down unrelated apps and breaking intranet access.

```text
  Selected Apps  ──▶  AppProxy  ──▶  Your Proxy Server (SOCKS5 / HTTP)
  All Other Apps ──────────────────▶  Direct Connection (Untouched)
```

<br />

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🎯 Per-App Precision</h3>
      Pick apps straight from <code>/Applications</code> or add custom executable paths. Background child processes are automatically covered.
    </td>
    <td width="50%" valign="top">
      <h3>🔄 Auto-Follow System Proxy</h3>
      Detects system proxy switches and port changes in real time with instant hot-reload — or set any manual SOCKS5 / HTTP proxy address anytime.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>⚡ Optional QUIC Blocking</h3>
      Block UDP 443 solely for selected apps so they cleanly fall back to TCP and never silently bypass your proxy.
    </td>
    <td width="50%" valign="top">
      <h3>📊 Live Logs &amp; Self-Healing</h3>
      View matched connections in real time, get instant alerts if the upstream proxy stops, and auto-recover after sleep or Wi-Fi switches.
    </td>
  </tr>
</table>

<br />

## Ideal For

- **Local Debugging &amp; Packet Inspection** — Route desktop apps that ignore system proxies straight into your local debugging proxy.
- **Intranet Proxy Adaptation** — Send only designated work or dev tools through an internal proxy without disturbing everyday apps.
- **Clean Daily Workflow** — Toggle proxying per app from the menu bar instead of flipping global network modes back and forth.

<br />

## Transparent &amp; Verifiable Builds

- **100% Built on GitHub Actions** — Every released `.dmg` is compiled, Developer ID signed, and Apple-notarized directly from this repository's public code via [release.yml](.github/workflows/release.yml), with public build logs and `SHA256SUMS.txt` checksums. What you install is guaranteed to match the open-source code with nothing hidden.
- **Update checks only** — Besides routing selected apps to your proxy, AppProxy contacts GitHub only to read the update feed and download a signed release. No telemetry, no analytics, no data collection.

<br />

## Quick Start

> [!NOTE]
> Requires **macOS 13.0+** with an accessible SOCKS5 or HTTP proxy server.

**01 &nbsp; Install**
Download `AppProxy-v*.dmg` from [Releases](https://github.com/onevv/AppProxy/releases/latest) and drag **AppProxy.app** into **Applications**.

**02 &nbsp; Enable Network Extension**
Open AppProxy → **Overview** → click **Install Extension**.
Then go to **System Settings → General → Login Items &amp; Extensions → Extensions → Network Extensions**, click **ⓘ**, and enable **AppProxy**.

**03 &nbsp; Add Apps &amp; Go**
Turn on the proxy switch and add your target apps under **App Rules** — rules apply immediately with no restart needed.

> [!TIP]
> Installed releases check GitHub for updates, then download, install, delete the package, and restart. After the app restarts, click **Install / Upgrade System Extension** once so macOS activates the updated extension.

<br />

<details>
<summary><strong>Uninstall</strong></summary>

<br />

1. Open AppProxy → **System Extension** → click **Uninstall Extension**.
2. Quit AppProxy and delete `/Applications/AppProxy.app` (if macOS marks the extension as waiting to uninstall, a reboot removes it automatically).

</details>

<details>
<summary><strong>Build from Source</strong></summary>

<br />

Requires [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`):

```bash
cp Config/Local.env.example Config/Local.env
# Fill in your DEVELOPMENT_TEAM and signing settings

./scripts/build_and_install.sh           # Build & install Debug
./scripts/build_and_install.sh --release # Build & install Release
./scripts/release.sh                     # Sign, notarize & package DMG
```

</details>

<br />

## Star History

> If AppProxy saves you from toggling global TUN mode every day, consider giving this repo a ⭐ **Star** — it helps more macOS users discover it!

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
AppProxy is licensed under <a href="LICENSE">GNU GPL-3.0</a> and provided "AS IS" without warranty of any kind.<br />
This software provides no proxy nodes or circumvention services. Users are solely responsible for complying with local laws and regulations.
</sub>

</div>

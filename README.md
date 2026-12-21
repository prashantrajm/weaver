<p align="center">
  <img src=".github/assets/icon.png" width="128" height="128" alt="Weaver app icon">
</p>

<h1 align="center">Weaver</h1>

<p align="center">
  <b>See every request your apps make.</b><br>
  The open-source alternative to Charles, Fiddler and Proxyman.<br>
  A native HTTPS debugging proxy for macOS, iOS and Android.<br>
  It runs on your own device: no account, no server, no analytics.
</p>

<p align="center">
  <a href="https://github.com/prashantrajm/weaver/releases/latest"><img src="https://img.shields.io/github/v/release/prashantrajm/weaver?style=flat-square&label=release&color=1F6FE5" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS_14+_·_iOS_26+_·_Android_10+-333?style=flat-square" alt="Platforms: macOS 14+, iOS 26+, Android 10+">
  <a href="https://github.com/prashantrajm/weaver/releases"><img src="https://img.shields.io/github/downloads/prashantrajm/weaver/total?style=flat-square&color=333" alt="Downloads"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/prashantrajm/weaver?style=flat-square&color=333" alt="License: Apache 2.0"></a>
</p>

<p align="center">
  <a href="https://github.com/prashantrajm/weaver/releases/download/v1.0.0/Weaver-1.0.0.dmg"><img src="https://img.shields.io/badge/Download_for_macOS-1.0.0-1F6FE5?style=for-the-badge&logo=apple&logoColor=white" height="36" alt="Download Weaver 1.0.0 for macOS"></a>
</p>

<p align="center">
  <sub>Signed and notarized · Universal binary for Apple silicon and Intel</sub><br>
  <a href="guide/README.md">User guide</a> ·
  <a href="guide/ios/build-and-install.md">iOS</a> ·
  <a href="guide/android/build-and-install.md">Android</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="https://buymeacoffee.com/rajmauryaf1">Buy me a coffee</a>
</p>

<p align="center">
  <img src=".github/assets/hero.png" width="900" alt="Weaver for macOS showing live traffic from Chrome and curl, with a JSON response from the GitHub API open in the inspector">
</p>

## Features

<table>
<tr>
<td width="40%" valign="middle">
<h3>Every app, every request</h3>
Each request is tagged with the app that made it, with its real icon, and
grouped by app and by domain. Capture the Mac itself, phones on the same
Wi-Fi, or an iPhone or Android phone on its own.
</td>
<td width="60%"><img src=".github/assets/capture.png" alt="Traffic grouped by app and domain"></td>
</tr>
<tr>
<td width="40%" valign="middle">
<h3>Read any payload</h3>
JSON and XML as formatted text or a collapsible tree, with search inside the
body. Images, video, fonts and HTML pages preview in place, with scripts and
network access off.
</td>
<td width="60%"><img src=".github/assets/inspect.png" alt="A JSON response shown as a collapsible tree"></td>
</tr>
<tr>
<td width="40%" valign="middle">
<h3>GraphQL and gRPC, decoded</h3>
GraphQL requests are labelled by operation, with the document, variables and
errors laid out. gRPC messages decode without a <code>.proto</code>.
</td>
<td width="60%"><img src=".github/assets/graphql.png" alt="A GraphQL query with its variables"></td>
</tr>
<tr>
<td width="40%" valign="middle">
<h3>Live streams</h3>
WebSocket messages, Server-Sent Events and streaming gRPC calls appear as
they arrive.
</td>
<td width="60%"><img src=".github/assets/events.png" alt="Server-Sent Events arriving live"></td>
</tr>
</table>

**Change traffic** *(macOS and iOS)*. Resend a request, edit it or write one
from scratch. Answer matching URLs with a local file (Map Local), pause requests
and responses at a breakpoint, and bypass, block or allow hosts.

**Keep your work** *(macOS and iOS)*. Save requests into folders, pin, highlight
and annotate them, save whole sessions and open HAR files. Copy any request as
cURL, `fetch`, Python, Swift or Go.

**Ask your AI assistant** *(macOS)*. Turn on **Settings › AI Assistants** and
Claude, Codex, Cursor or any MCP client can search captured traffic, read
requests and, if you allow it, resend them. It runs on your Mac only, and an
assistant can start Weaver in the background when it's closed. See
[AI Assistants](guide/macos/settings.md#ai-assistants).

Weaver for Android covers capture, search, filters and the inspector, and
exports HAR and cURL.

## Get started

1. **[Download Weaver](https://github.com/prashantrajm/weaver/releases/download/v1.0.0/Weaver-1.0.0.dmg)**,
   open the disk image and drag Weaver to Applications.
2. Open Weaver and press **Start Capture**. The first time, macOS asks you to
   trust Weaver's certificate with Touch ID or your password.
3. Use any app or browser. Requests appear as they happen. Press **Stop** and
   your Mac's network settings go back to how they were.

To capture an iPhone or iPad from your Mac, see
[Capture an iPhone, iPad or another computer](guide/macos/capture.md#capture-an-iphone-ipad-or-another-computer).

## Platforms

| | macOS | iOS | Android |
|---|---|---|---|
| **Captures** | This Mac, and devices on the same Wi-Fi | The iPhone or iPad itself, through a local VPN | The phone itself, through a local VPN |
| **Requires** | macOS 14 or later | iOS 26 or later | Android 10 or later, 64-bit |
| **Get it** | [Download the DMG](https://github.com/prashantrajm/weaver/releases/download/v1.0.0/Weaver-1.0.0.dmg) | [Build with Xcode](guide/ios/build-and-install.md) | [Build from source](guide/android/build-and-install.md) |

The iOS and Android apps aren't on the App Store or Google Play. You build and
sign them yourself, and the guides walk you through it.

## Privacy

Weaver decrypts HTTPS with a root certificate it generates on your device. Its
private key never leaves that device, and nothing you capture is sent anywhere.
[How decryption works](guide/certificates-and-privacy.md).

Weaver doesn't defeat certificate pinning, and HTTP/3 (QUIC) can't be
decrypted. See [what Weaver can't decrypt](guide/certificates-and-privacy.md#what-weaver-cant-decrypt).

## Build from source

The macOS app builds with Xcode 16 or later (Swift 6):

```sh
cd apple
swift build
swift run Weaver
```

For iOS and Android, follow the [iOS](guide/ios/build-and-install.md) and
[Android](guide/android/build-and-install.md) build guides.

## Support Weaver

Weaver is free and open source. If it saves you time, you can buy me a coffee.

<a href="https://buymeacoffee.com/rajmauryaf1"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" height="48" alt="Buy me a coffee"></a>

## Feedback

Report bugs and request features in
[GitHub Issues](https://github.com/prashantrajm/weaver/issues).

## License

[Apache License 2.0](LICENSE)

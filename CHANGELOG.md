# Changelog

All notable changes to Weaver. `apple/scripts/publish-release.sh` uses the
section matching `CFBundleShortVersionString` as the GitHub release notes, so
keep the top section for the version currently in `Info.plist`.

## 1.0.1

AI assistants for Weaver on macOS. The iOS and Android apps are unchanged.

### macOS

#### Added

- **AI assistants (MCP).** A built-in MCP server lets Claude Code, Codex,
  Claude Desktop, Cursor and other MCP clients search captured traffic, read
  headers and bodies, read WebSocket messages and copy requests as code. It's
  off until you turn on **Settings › AI Assistants**, listens on `127.0.0.1`
  only, needs a token, and hides credentials by default. Clients that launch a
  command use the bundled `weaver-mcp` helper, so no token goes in their
  config.
- **Assistant actions**, off by default: resend a captured request with
  changes to the same server, and route this Mac's traffic through Weaver.
- **Background start.** With `weaver-mcp --headless`, an assistant's first
  tool call starts Weaver with no window and no Dock icon when it's closed. It
  captures only apps pointed at its proxy, leaves this Mac's proxy settings
  alone, and quits when the assistant does. Opening Weaver shows the window
  with the traffic captured so far.

#### Changed

- **Request details** open in a panel of their own below the list, so they no
  longer look like more rows. Drag the handle above the panel to resize it; the
  height is remembered.

## 1.0.0

Weaver 1.0 for macOS, and the first releases of Weaver for iOS and Android.
The [user guide](https://github.com/prashantrajm/weaver/blob/main/guide/README.md)
covers all three apps.

### macOS

#### Added

- **Map Local.** Answer matching URLs with a file on your Mac, or turn a
  captured response into a rule and edit it. Rules match by method and URL
  pattern, and the file is re-read on every request.
- **Breakpoints.** Pause matching requests before they're sent, or responses
  before the app gets them. Edit the method, URL, status, headers or body, then
  resume or drop.
- **Host rules.** Bypass, block and allow lists in one editor. Blocked hosts get
  a `403` and are listed as blocked; an allow list captures only the hosts and
  apps you name.
- **Compose and resend.** Write a request from scratch or edit a captured one
  and send it. Long responses and streams can be stopped.
- **Saved requests** with their responses, organized in folders.
- **Pins, highlights and notes**, collected in a Marked list.
- **Sessions.** Save a capture to a `.weaversession` file and open it later,
  notes included, while live capture carries on. HAR files from browsers and
  other tools open too.
- **GraphQL**: requests labelled by operation, with the document, variables,
  batches, persisted queries and response errors.
- **gRPC and gRPC-Web**: live unary and streaming calls, messages decoded
  without a `.proto`, trailers and the real gRPC status.
- **WebSocket monitor** with live messages, filters and JSON, tree and raw views.
- **Server-Sent Events**, listed as they arrive.
- **Richer inspector**: cookies, form fields and uploads, decoded
  Authorization headers and JWTs, JSON and XML trees, search inside bodies, and
  previews of images, SVG, video, audio, fonts, HTML pages and Rive files.
- **Search and filters**: search URLs, headers, bodies or everything, and filter
  by type, method, status, content type, size and duration.
- **Copy as code**: cURL, JavaScript `fetch`, Python `requests`, Swift
  `URLSession` and Go `net/http`.
- **Skip Apple services** keeps Spotlight, iCloud and similar services out of
  the capture. **Block HTTP/3** keeps apps on TCP.
- **Settings page** for capture, the certificate, device setup, rules and
  About. Open it with ⌘,.
- A guide in the empty traffic list to trust the certificate, and **Remove
  Certificate…** to remove it from inside the app.

#### Changed

- Capturing this Mac no longer needs an administrator prompt on admin accounts.
- The certificate is trusted for your user account through the Security
  framework and verified end to end before capture starts.
- A new dark interface with the capture controls in the sidebar, and full URLs
  in the traffic list.

#### Fixed

- Bodies stream through the proxy instead of being buffered.
- Decrypted HTTPS requests keep their port.
- WebSocket compression no longer breaks through the proxy.
- gzip, deflate and Brotli bodies are decoded for display, search and export.
- A certificate whose stored key doesn't match is regenerated.

### iOS

First release. Build it with Xcode and sign it with your own Apple Developer
Program team. See the
[build and install guide](https://github.com/prashantrajm/weaver/blob/main/guide/ios/build-and-install.md).

- On-device capture through a VPN extension, with no Mac and no jailbreak.
  Capture keeps running in the background
- HTTPS inspection with a per-install certificate, installed as a profile with a
  guided setup and trust check
- The same inspector as the Mac: GraphQL, gRPC, WebSocket, Server-Sent Events,
  previews, search and filters, and copy as code
- Compose, edit and resend; saved requests in folders; pins, highlights and
  notes; sessions and HAR
- Bypass, block and allow lists, Map Local, and breakpoints with notifications
  to resume or drop a paused request
- A Wi-Fi proxy mode for apps that honour the system proxy

### Android

First release. Weaver for Android isn't on Google Play; build it from source
and sign it with your own key. See the
[build and install guide](https://github.com/prashantrajm/weaver/blob/main/guide/android/build-and-install.md).

- On-device capture through a local VPN, with no computer and no root
- Optional HTTPS inspection with a per-install certificate whose key stays in
  the Android Keystore, a guided setup and a trust check
- Traffic by app or domain, full-text search, filters and request details with
  formatted, hex and image bodies and WebSocket messages
- Automatic passthrough for apps that reject the certificate, per-app scope and
  a never-decrypt list
- Copy as cURL, share, and HAR export, with cookies and authorization headers
  left out
- Quick Settings tile, always-on VPN, QUIC blocking, retention limits, scoped
  deletion and an optional biometric app lock

## 0.2.0

### Added

- **Captures this Mac automatically.** Starting the proxy sets the Mac's own
  HTTP/HTTPS system proxy to Weaver (one admin prompt per launch, no helper
  tool) and installs the root CA first if it isn't trusted yet. Settings are
  snapshotted and restored on Stop, Quit, and Ctrl-C; a crash is recovered on
  the next launch. A "This Mac" toolbar toggle turns it off for device-only
  capture.
- **Traffic attributed to the real process.** Connections from this Mac are
  resolved to the app that opened them by PID, not guessed from the
  User-Agent. Safari's and Chrome's networking helpers roll up to their app,
  CLI tools keep their own name, and the sidebar shows the real app icon.

## 0.1.0

First public release of the macOS app: HTTP/1.1, HTTP/2 and WebSocket
capture, HTTPS decryption via a per-install root CA, traffic grouped by app
and domain, request/response inspector, HAR export.

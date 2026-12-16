# Weaver

A native HTTPS debugging proxy for macOS and iOS.

Weaver captures HTTP(S) traffic, decrypts it with a locally generated root
certificate, and lets you inspect requests and responses — headers, bodies,
timing — in a native interface.

## Download

**[Download Weaver for macOS →](https://github.com/prashantrajm/weaver/releases/latest)**

Latest release, a signed and notarized DMG. Universal binary — Apple silicon and
Intel. The iOS app is coming soon.

## Features

- HTTP/1.1, HTTP/2, and WebSocket capture
- Captures the Mac it runs on automatically: the system HTTP/HTTPS proxy is set
  when capture starts (one admin prompt) and restored when it stops or the app
  quits. Turn off "This Mac" in the sidebar to capture other devices only.
- Skips Apple's own services (Spotlight, iTunes, iCloud…), which mostly can't be
  decrypted and only add noise. Turn "Skip Apple services" off to see them
- HTTPS decryption via a per-install root CA generated on your machine
- Traffic grouped by client app and by domain, with live filtering and search.
  On the Mac itself, apps are identified by their actual process (Safari,
  Chrome, curl…) with real icons, not guessed from the User-Agent
- Search URLs, headers, bodies or all three, and combine it with filters for
  method, status, content type, size and duration
- Request/response inspector with cookies, form fields (including uploads) and
  decoded Authorization headers laid out separately
- Syntax-highlighted JSON and XML, as text or a collapsible tree, with search
  inside the body
- Previews of images, SVG, video, audio, fonts and HTML pages. Pages are drawn
  with scripts and network access off, so previewing never sends a request
- Animated previews of Rive (`.riv`) files with artboard and state machine
  switching
- GraphQL: requests are labeled by operation (`query GetUser`), with the
  document formatted and highlighted, variables, batches, persisted queries,
  and response `errors` called out. Filter by GraphQL or search by operation name
- gRPC: unary and streaming calls pass through live, with each message decoded
  (no `.proto` needed; fields are shown by number), trailers, and the call's
  real status (`NOT_FOUND`, not HTTP 200). gRPC-Web bodies are decoded too
- WebSocket monitor: messages live as they arrive, with direction, timestamps,
  sizes, direction and text filters, and each payload viewable as JSON, text
  or hex. GraphQL subscriptions over WebSocket are decoded
- Server-Sent Events: each event of a stream listed as it arrives, with its type,
  ID and data as text or JSON
- Write a request from scratch, or edit a captured one, and send it from the app.
  The response is inspected like any other, and a long stream can be stopped
- Save requests with their responses and organize them in folders. They stay on
  the device after traffic is cleared, until you delete them
- Pin requests to the top, highlight them in color and add searchable notes;
  everything marked is collected in one list
- Save a capture session to a file and open it later, notes included, while live
  capture carries on. Opens HAR files from browsers and other tools, and exports HAR
- Standalone on-device capture on iOS — no desktop, no jailbreak *(coming soon)*

## Requirements

- macOS 14 or later to run the app
- Xcode 16 / Swift 6 to build from source
- The iOS app is not released yet; it will require iOS 26 or later

## Build

```sh
cd apple
swift build
swift run Weaver
```

The iOS app is an Xcode project under `apple/apps/ios`, generated with
[XcodeGen](https://github.com/yonaskolb/XcodeGen). It captures traffic through
an on-device VPN (a Network Extension packet tunnel), so it has to be signed by
a team enrolled in the Apple Developer Program. A free Apple ID can't provision
the Network Extension or App Group capabilities.

Pick a bundle ID you own. The extension and App Group are derived from it:

```sh
export DEVELOPMENT_TEAM=YOURTEAMID
export WEAVER_BUNDLE_ID=com.yourname.weaver
cd apple/apps/ios
xcodegen generate
open Weaver.xcodeproj   # run the Weaver-iOS scheme on a device
```

On the device, open Weaver once so it can create its certificate, install and
trust the certificate (Settings ▸ Certificates in the app walks you through
it), then tap the capture button and allow the VPN configuration.

## How it works

Weaver runs a local proxy and generates a root certificate the first time it
starts. Once that certificate is trusted, TLS connections routed through the
proxy can be decrypted and displayed. The certificate is created on your device
and never leaves it.

Traffic from apps using certificate pinning cannot be decrypted. This is by
design on their part, and Weaver does not attempt to defeat it.

## License

Apache License 2.0 — see [LICENSE](./LICENSE).

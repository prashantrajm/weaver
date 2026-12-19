# Weaver

A native HTTPS debugging proxy for macOS, iOS and Android.

Weaver captures HTTP(S) traffic, decrypts it with a root certificate generated
on your own device, and lets you inspect, replay, edit and mock requests and
responses in a native interface. Nothing leaves your device: no account, no
server, no analytics.

**[Read the user guide →](guide/README.md)**

## Get Weaver

### macOS

**[Download Weaver for macOS →](https://github.com/prashantrajm/weaver/releases/latest)**

A signed and notarized DMG. Universal binary for Apple silicon and Intel.
Requires macOS 14 or later. [Install guide](guide/macos/install.md).

### Android

Weaver for Android isn't on Google Play: Play only accepts VPN-based apps from
organization accounts, and Weaver is published by an individual developer. You
build it from source and sign it with your own key, which takes about fifteen
minutes. Requires Android 10 or later on a 64-bit device.
[Build and install guide](guide/android/build-and-install.md).

### iOS

Captures on the iPhone or iPad itself through a local VPN. There's no prebuilt
download: you build it with Xcode and sign it with your own Apple Developer
Program team. Requires iOS 26 or later.
[Build and install guide](guide/ios/build-and-install.md).

## Features

### Capture

- **macOS:** captures the Mac it runs on automatically. The system HTTP/HTTPS
  proxy is set when capture starts and restored when it stops or the app quits.
  Phones and tablets on the same Wi-Fi can use the Mac as their proxy
- **iOS:** captures the iPhone or iPad itself through a local VPN, with no Mac
  and no jailbreak. Capture keeps running in the background, and paused
  breakpoints notify you
- **Android:** captures the phone itself through a local VPN, with no computer
  and no root. Start and stop from the app or a Quick Settings tile, and keep it
  running with always-on VPN
- HTTP/1.1, HTTP/2 and WebSocket everywhere; Server-Sent Events, gRPC and
  gRPC-Web on macOS and iOS
- HTTPS decryption via a per-install root CA generated on your device. Its
  private key never leaves it
- Guided certificate setup and a trust check on every platform
- Requests attributed to the app that made them, with its real icon on the Mac
- Skips Apple's own services on the Mac and iOS, and blocks HTTP/3 so apps stay on TCP,
  where traffic can be read

### Inspect

The macOS and iOS inspectors have everything below. The Android inspector covers
search and filters, headers, formatted, hex and image bodies, WebSocket
messages, and copying a request as cURL.

- Traffic grouped by app and by domain, with live filtering and search
- Search URLs, headers, bodies or all three, and filter by method, status,
  content type, size and duration
- Request/response inspector with cookies, form fields (including uploads) and
  decoded Authorization headers, including JWTs
- Syntax-highlighted JSON and XML, as text or a collapsible tree, with search
  inside the body
- Previews of images, SVG, video, audio, fonts and HTML pages. Pages are drawn
  with scripts and network access off, so previewing never sends a request
- Animated previews of Rive (`.riv`) files with artboard and state machine
  switching
- **GraphQL:** requests labelled by operation (`query GetUser`), with the
  document formatted, variables, batches, persisted queries and response
  `errors` called out
- **gRPC:** unary and streaming calls pass through live, each message decoded
  without a `.proto`, with trailers and the call's real status
- **WebSocket:** messages live as they arrive, with direction and text filters,
  and each payload viewable as JSON, text or hex. GraphQL subscriptions are
  decoded
- **Server-Sent Events:** each event listed as it arrives, with its type, ID
  and data
- Copy any request as cURL, JavaScript `fetch`, Python `requests`, Swift
  `URLSession` or Go `net/http`

### Change *(macOS and iOS)*

- Resend a request, edit and resend it, or write one from scratch
- **Map Local:** answer matching URLs with a local file, or with a captured
  response you edit
- **Breakpoints:** pause matching requests or responses, edit the method, URL,
  status, headers or body, then resume or drop them
- **Host rules:** bypass hosts that pin their certificates, block hosts, or
  capture only the hosts and apps you list

### Keep

- Save requests with their responses and organize them in folders *(macOS, iOS)*
- Pin requests, highlight them in colour and add searchable notes *(macOS, iOS)*
- Save a capture session to a file and open it later, while live capture
  carries on *(macOS, iOS)*
- Open HAR files from browsers and other tools *(macOS, iOS)*, and export HAR
  from every app
- Retention limits, scoped deletion and an optional biometric app lock
  *(Android)*

## Limits

Weaver doesn't attempt to defeat certificate pinning, and QUIC (HTTP/3) can't
be decrypted. On Android, most apps only trust system certificates, so their
HTTPS stays encrypted unless they opt in; browsers and debug builds of your own
apps decrypt. See
[What Weaver can't decrypt](guide/certificates-and-privacy.md#what-weaver-cant-decrypt).

## Build from source

### macOS

Requires Xcode 16 or later (Swift 6).

```sh
cd apple
swift build
swift run Weaver
```

### Android

See the [build and install guide](guide/android/build-and-install.md). In short,
with JDK 17+, the Android SDK, NDK 28.2.13676358 and Go 1.27.5 or later:

```sh
cd android
./gradlew :app:assembleRelease   # signs with android/keystore.properties if present
```

### iOS

See the [build and install guide](guide/ios/build-and-install.md). The iOS app is
an Xcode project under `apple/apps/ios`, generated with
[XcodeGen](https://github.com/yonaskolb/XcodeGen). It captures through a Network
Extension packet tunnel, so it has to be signed by a team enrolled in the Apple
Developer Program; a free Apple ID can't provision the Network Extension or App
Group capabilities. Pick a bundle ID you own; the extension and App Group are
derived from it:

```sh
export DEVELOPMENT_TEAM=YOURTEAMID
export WEAVER_BUNDLE_ID=com.yourname.weaver
cd apple/apps/ios
xcodegen generate
open Weaver.xcodeproj   # run the Weaver-iOS scheme on a device
```

## Feedback

Report bugs and request features in
[GitHub Issues](https://github.com/prashantrajm/weaver/issues).

## License

Apache License 2.0. See [LICENSE](./LICENSE).

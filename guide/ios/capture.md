# Set up and capture on iOS

Weaver for iOS captures traffic on the iPhone or iPad itself, with no Mac and no
jailbreak. It runs a local VPN inside a Network Extension: iOS routes the
device's traffic through Weaver, which records it and forwards it to the
internet. Nothing is sent to a remote server, and capture keeps running while
Weaver is in the background.

## Find your way around

Weaver has a dock at the bottom instead of a tab bar:

- **Traffic**, **Saved** and **Settings** sections
- The round **capture button** beside them. When capture is off, tapping it
  starts capture. While capture runs, it shows the live status: the request
  count on Traffic, and readiness or active tools on Settings.
- A **search** button for Traffic and Saved

Long-press the dock for a shortcut menu: **Traffic**, **Marked**, **Saved**,
**Certificates**, **Bypass List**, **Setup Guide** and **Settings**.
**Certificates** shows a dot until the certificate is trusted.

## The setup guide

Open **Settings › Tools › Setup Guide**. It has two parts, and a banner at the
top says **Ready to intercept** once both are done.

### 1. Install and trust the certificate

On first launch Weaver creates its own root certificate, the **Weaver Root
CA**. It's unique to your device, and its private key never leaves it.

1. Choose **Get Profile**, then **Save to Files** in the share sheet. Open the
   saved `Weaver-CA.mobileconfig` in the Files app. iOS says the profile was
   downloaded.
2. Open **Settings › General › VPN & Device Management**, choose **Weaver CA**
   and choose **Install**. Enter your passcode when asked.
3. Open **Settings › General › About › Certificate Trust Settings** and turn on
   **Weaver Root CA**. Without this step, iOS has the certificate but doesn't
   trust it for HTTPS.
4. Back in Weaver, choose **Re-check trust**.

The status card then says **Trusted & ready**. If it says **Almost there**, the
profile is installed but full trust is still off: repeat step 3. If the switch
in Certificate Trust Settings is missing, delete the profile, install it again
and reopen Settings.

You can return to this at any time from **Settings › Tools › Certificates**.

### 2. Turn on the VPN

Choose **Turn On Capture**. The first time, iOS asks you to allow Weaver to add
a VPN configuration, named **Weaver Capture**. Confirm with Face ID, Touch ID or
your passcode.

## Start and stop capture

Tap the capture button in the dock, or use the **Capture** switch in
**Settings**. iOS shows the VPN icon in the status bar while capture runs.

To stop, tap the stop button in the dock or turn off **Capture**.

### Pause recording

Turn off **Recording** (in the Traffic **More** menu or in Settings) to stop
listing new requests while the VPN stays connected. Starting capture always
turns recording back on.

### Other VPNs

iOS runs one VPN at a time. Starting Weaver disconnects another VPN, and starting
another VPN stops Weaver. If another VPN app turned off Weaver's configuration,
Weaver turns it back on when you start capture.

## What's captured

- **HTTPS** from apps that trust the certificate is decrypted: full requests and
  responses.
- **Plain HTTP** from apps that ignore the system proxy is listed under **Plain
  HTTP** with its first request line only.
- **Other connections**, such as DNS and QUIC, have no readable request. Turn on
  **Show Other Connections** in Settings to list them. They can explain why an
  app's traffic is missing.
- **IPv4** traffic is captured. IPv6 traffic goes around Weaver.

### Apple's own services

**Skip Apple Services** (on by default) lets Spotlight, iCloud, the App Store
and similar services go around Weaver. They mostly can't be decrypted and only
add noise. Apple's push and system connectivity services always go around it.

### Block HTTP/3

HTTP/3 runs over QUIC, which can't be decrypted. With **Block HTTP/3** on (the
default), Weaver removes servers' HTTP/3 offers so apps stay on TCP, where their
traffic can be read.

## Breakpoint notifications

When you add your first breakpoint, Weaver asks permission to send
notifications. A request or response that pauses at a breakpoint while Weaver is
in the background posts a notification with **Resume** and **Drop** actions.
Tap the notification to open the paused request and edit it. See
[Breakpoints](inspect-and-change.md#breakpoints).

## Wi-Fi proxy mode

As an alternative to the VPN, Weaver can run a proxy that apps use through the
Wi-Fi settings. It only captures while Weaver is open in the foreground, so the
VPN is the better choice for most uses.

1. Open **Settings › Tools › Wi-Fi Proxy** and turn on **Proxy**.
2. In iOS Settings, open **Wi-Fi**, tap **(i)** next to your network, then
   **Configure Proxy › Manual**.
3. Enter server `127.0.0.1` and port `9090`.
4. Install and trust the certificate, as above.

**Run self-test** checks that a request passes through. Set the Wi-Fi proxy back
to **Off** when you're done.

## Limits on device

The VPN extension has a small memory budget set by iOS. Weaver closes idle
connections when memory runs low, and keeps large bodies on disk rather than in
memory. On disk it keeps up to 10,000 requests or 1 GB, whichever comes first,
dropping the oldest.

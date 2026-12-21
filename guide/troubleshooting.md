# Troubleshooting

## macOS

### Nothing appears in the list

- Check that capture is running: the sidebar says **Capturing**.
- Check that **This Mac** is on, if you're capturing the Mac itself.
- Check **Pause Recording** in the toolbar isn't on.
- Check the **Allow** list in Host Rules is empty, or includes what you want.
- Clear the search field and filters. **Clear Search and Filters** appears when
  nothing matches.
- Some apps ignore the system proxy. See
  [What Weaver can't decrypt](certificates-and-privacy.md#what-weaver-cant-decrypt).

### Requests appear but HTTPS isn't decrypted

- Open **Settings › Certificate** and check it says **Trusted on this Mac**. If
  not, choose **Trust Certificate…**, then **Check Again**.
- Restart the app you're inspecting. Apps that were already running may keep
  existing connections open.
- If the request shows **PINNED** or "Couldn't decrypt", the app rejects
  Weaver's certificate. Add the host to the bypass list so the app keeps
  working.

### An app stops working while capturing

It probably pins its certificate. Right-click its request and choose
**Bypass**, or add the host under **Host Rules › Bypass**.

### The Mac has no internet after Weaver quit

Weaver restores your network settings when it stops or quits, and after an
unexpected exit the next time it opens. If the settings are still wrong, open
Weaver and quit it again, or open **System Settings › Network › (your network) ›
Details › Proxies** and turn off **Web proxy (HTTP)** and **Secure web proxy
(HTTPS)**.

### An AI assistant can't reach Weaver

- Open **Settings › AI Assistants** and check **Allow AI assistants** is on and
  **Status** says Listening.
- If Status says the port is in use, pick another port, then copy the setup
  again for clients that connect by URL.
- After **New Token…**, clients set up with the URL and token need the new
  setup. Ones that launch `weaver-mcp` pick it up by themselves.
- If the assistant says Weaver isn't running, open Weaver, or add `--headless`
  after `weaver-mcp` in the assistant's setup so it can start Weaver itself.
- A background start can wait on a macOS prompt, such as a keychain request.
  Answer it, then ask the assistant again.

### A phone can't connect through the proxy

- Check capture is running on the Mac and the phone is on the same Wi-Fi.
- Check the address and port match **Settings › Devices**. The Mac's IP can
  change when you reconnect.
- Some networks, such as guest or office Wi-Fi, block devices from reaching each
  other. Try another network or a personal hotspot.
- If the macOS firewall is on, allow incoming connections for Weaver.

### An iPhone shows HTTPS errors

Check you turned on full trust in **Settings › General › About › Certificate
Trust Settings**. Installing the profile alone isn't enough.

## iOS

### Signing fails in Xcode

- Check you ran `export DEVELOPMENT_TEAM=…` and `export WEAVER_BUNDLE_ID=…` in
  the same terminal before `xcodegen generate`. A literal `${WEAVER_BUNDLE_ID}`
  in the error means they weren't set.
- "Failed to register bundle identifier" means the bundle ID is taken. Pick a
  more specific one and generate again.
- Errors about Network Extensions or App Groups mean the team isn't enrolled in
  the Apple Developer Program. A free Apple ID can't sign them.
- Check you're running the **Weaver-iOS** scheme, not **Weaver**.

### Weaver stopped opening

The development profile has expired. Build and run it again from Xcode. Your
data is kept.

### HTTPS isn't decrypted

- Open **Settings › Tools › Certificates** in Weaver. If it says **Almost
  there**, turn on full trust in **Settings › General › About › Certificate
  Trust Settings**.
- If you reinstalled Weaver with a different bundle ID, it made a new
  certificate. Remove the old profile and install the new one.
- If a request says "Couldn't decrypt", the app pins its certificate. Add the
  host to the **Bypass List**.

### Capture turns itself off

- Another VPN app may have taken over. iOS runs one VPN at a time.
- iOS ends the VPN extension if it runs out of memory. Start capture again.
  Bypassing busy hosts you don't need helps.

### An app's traffic is missing

Turn on **Show Other Connections** in Settings to see QUIC and other traffic
without a readable request. IPv6 traffic isn't captured at all. See
[What Weaver can't decrypt](certificates-and-privacy.md#what-weaver-cant-decrypt).

## Android

### The build fails with "Install Go 1.27.5 to build the Android VPN library"

Install Go 1.27.5 or later from [go.dev/dl](https://go.dev/dl/) and check
`go version` works in the same terminal.

### The build can't find the NDK

Install NDK 28.2.13676358 (see
[Build and install](android/build-and-install.md#2-install-the-android-tools)),
or set `ANDROID_NDK_HOME` to your NDK folder.

### "App not installed" when updating

The new build is signed with a different key from the installed one. Build with
your original key. If you've lost it, uninstall Weaver first. This deletes its
certificate and history, so you'll need to create and install a new
certificate.

### Capture stops on its own

- Allow Weaver to run in the background. See
  [Keep capture running in the background](android/capture.md#keep-capture-running-in-the-background).
- Another VPN app may have taken over. Android allows one VPN at a time.
- If the status says **VPN stalled · Tap Start to retry**, press **Start**.

### The trust check fails

- Check the certificate is installed as a **CA certificate**, not a VPN or app
  user certificate.
- If you replaced the certificate in Weaver, remove the old one from Android's
  settings and install the new `Weaver-CA.crt`.

### An app's traffic is listed but not decrypted

Most apps only trust system certificates. This is expected. See
[Android and user certificates](certificates-and-privacy.md#android-and-user-certificates).

### An app stops working while capturing

Weaver learns to pass through apps that reject its certificate, so a retry
usually works. You can also add it under **Rules › Never decrypt**, or turn off
**Block QUIC during inspection** if the app doesn't fall back to TCP.

## Report a problem

Open an issue at
[github.com/prashantrajm/weaver/issues](https://github.com/prashantrajm/weaver/issues)
with your Weaver version, platform and OS version and the steps to reproduce. Don't attach
captures or HAR files that contain private data.

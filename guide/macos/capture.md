# Capture traffic on macOS

Weaver runs a proxy on port **9090** of your Mac. Anything that sends its
traffic through that proxy shows up in Weaver: apps on the Mac itself, and
phones or tablets on the same Wi-Fi network.

## Capture this Mac

1. Press **Start Capture** in the sidebar.
2. If the certificate isn't trusted yet, macOS asks you to confirm with Touch ID
   or your password. See [Trust the certificate](#trust-the-certificate).
3. Use any app or browser. Requests appear in the traffic list as they happen.
4. Press **Stop** when you're done.

While capture runs, Weaver sets your Mac's HTTP and HTTPS proxy to
`127.0.0.1:9090` for every network service, and puts your previous settings back
when you press **Stop** or quit. If Weaver ever quits unexpectedly, it restores
them the next time it opens and says "Restored this Mac's network settings from
the last session".

On an administrator account this needs no password. On a standard account macOS
asks for an administrator's password; cancelling turns **This Mac** off.

Requests from the Mac are attributed to the real app that made them, with its
icon: Safari, Chrome, `curl` and so on. Browser helper processes roll up to
their browser.

### Turn off This Mac

Switch off **This Mac** in the sidebar (or **Capture This Mac** in
**Settings › General**) when you only want to capture another device. The proxy
still runs, but your Mac's network settings are left alone.

### Pause recording

**Pause Recording** in the toolbar stops new requests from being listed while
the proxy keeps running, so apps stay connected. Requests you send from Weaver
are still listed. Press **Resume Recording** to continue.

### Apple's own services

By default, Weaver leaves Apple's services out: Spotlight, iCloud, the App Store
and similar (`apple.com`, `icloud.com`, `mzstatic.com` and a few related
domains). They mostly can't be decrypted and only add noise. Turn off **Skip
Apple services** in **Settings › General** to see them.

## Trust the certificate

HTTPS can only be decrypted once your Mac trusts Weaver's certificate. You can
trust it from any of these places:

- **The trust guide.** When the traffic list is empty and the certificate isn't
  trusted, the list shows **Trust Weaver's certificate**. Choose **Trust
  Certificate…** and confirm.
- **The sidebar.** Choose **Install Certificate…** or **Trust Certificate…** in
  the capture panel.
- **Settings › Certificate.** Choose **Trust Certificate…**.
- **Start Capture.** If This Mac is on and the certificate isn't trusted, Weaver
  asks before it starts.

Weaver adds the certificate to your login keychain and trusts it for SSL for
your user account only. Once trusted, the sidebar shows **Certificate trusted**.
Its menu has **Show Certificate in Finder**, **Certificate Settings…** and
**Remove Certificate…**.

Some apps still won't decrypt. See
[What Weaver can't decrypt](../certificates-and-privacy.md#what-weaver-cant-decrypt).

## Capture an iPhone, iPad or another computer

1. Press **Start Capture** on the Mac. Turn off **This Mac** if you don't want
   the Mac's own traffic mixed in.
2. Connect the device to the same Wi-Fi network as the Mac.
3. Find the proxy address. It's shown in the sidebar while capture runs, and in
   **Settings › Devices** with a copy button. It looks like `192.168.1.20:9090`.
4. On the device, open the Wi-Fi network's settings and set **HTTP Proxy** to
   **Manual**, with the Mac's IP as the server and `9090` as the port.
5. In **Settings › Devices**, choose **Share Certificate…** and send the
   certificate to the device, for example with AirDrop.
6. Install the certificate on the device.
   - **iPhone and iPad:** open **Settings › General › VPN & Device Management**
     to install the downloaded profile, then turn on full trust for **Weaver Root
     CA** in **Settings › General › About › Certificate Trust Settings**.
   - **Android:** see [Android and user certificates](../certificates-and-privacy.md#android-and-user-certificates).
     To decrypt Android apps, use [Weaver for Android](../android/capture.md)
     instead.
7. Use the device. Its requests appear in Weaver, grouped by app where the
   User-Agent says which app sent them.

When you're done, set the device's HTTP proxy back to **Off**. If the Mac's
proxy is stopped while the device still points at it, the device loses its
connection.

If the Mac's firewall is on, allow incoming connections for Weaver when macOS
asks.

## Block HTTP/3

HTTP/3 runs over QUIC, which Weaver can't decrypt. With **Block HTTP/3** on (in
**Settings › General**), Weaver removes servers' HTTP/3 offers so apps stay on
TCP, where their traffic can be read. Requests where the server offered HTTP/3
carry an **h3** badge. This setting turns back on each time Weaver opens.

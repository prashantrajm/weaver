# Set up and capture on Android

Weaver for Android captures traffic on the phone itself, with no computer and
no root. It starts a local VPN: Android sends every app's traffic through
Weaver, which records it and forwards it to the internet. Nothing is sent to a
remote server, and Weaver's own traffic isn't captured.

Weaver has four tabs: **Traffic**, **Rules**, **HTTPS** and **Settings**.

## Two levels of capture

| Mode | What you see | Needs |
|---|---|---|
| **Metadata only** | Every connection: the app, host, protocol, timing and size | The VPN permission |
| **HTTPS inspection** | Full requests and responses, for apps that accept Weaver's certificate | A certificate you install in Android's settings, and **Decrypt HTTPS** turned on |

You can start with metadata only and turn on HTTPS later.

## The setup guide

The first time you open the **Traffic** tab, choose **Set up your first
capture**. You can open the guide again at any time from **Traffic › More
options › Setup guide** or **HTTPS › Run setup guide** (while capture is off).

It walks through:

1. **Allow a local VPN.** Weaver explains what the VPN does, then Android asks
   for permission.
2. **Choose what to capture.** **Set up HTTPS** or **Use metadata only**.
3. **Install and verify.** Create the certificate, install it and run the trust
   check. Described below.
4. **Network coverage.** What a local VPN can and can't see.
5. **Background capture.** How to keep capture running when Weaver is in the
   background.
6. **Try a browser request.** Start capture and visit `https://example.com` to
   see your first request.

## Start and stop capture

Press **Start** at the top of the **Traffic** tab. The first time, Weaver asks
you to agree to start a local VPN, then Android asks you to allow the
connection. While capture runs, a notification shows whether HTTPS inspection is
on, with a **Stop** action.

Press **Stop** to end capture.

### Quick Settings tile

Add the **Weaver** tile to Quick Settings to start and stop capture without
opening the app. On Android 13 and later, use **HTTPS › Add Weaver tile**. On
older versions, open Quick Settings, tap **Edit** and drag **Weaver** in.

### Another VPN

Android allows one VPN at a time. Starting Weaver disconnects any other VPN
you're using, and starting the other VPN stops Weaver.

## Set up HTTPS inspection

All of this is on the **HTTPS** tab.

### 1. Create the certificate

Under **Certificate and decryption**, choose **Create certificate**. Weaver
generates a certificate unique to your phone. Its private key is created in the
Android Keystore and can't be exported or copied off the device.

### 2. Install it in Android's settings

Android 11 and later only accept CA certificates installed from Settings, so
this step is manual.

1. Choose **Save certificate to Downloads**. This saves `Weaver-CA.crt`.
2. Choose **Open security settings**, or open Settings yourself:
   - **Samsung (One UI):** Settings › Security and privacy › More security
     settings › Install from device storage › **CA certificate**
   - **Pixel and similar:** Settings › Security and privacy › More security and
     privacy › Encryption and credentials › Install a certificate › **CA
     certificate**
3. Android warns that a CA certificate lets the owner see your traffic. Choose
   **Install anyway** and confirm with your screen lock.
4. Choose `Weaver-CA.crt` in Downloads.

Menu names vary between manufacturers. If you can't find the option, search
Settings for "CA certificate".

### 3. Run the trust check

Back in Weaver, choose **Run trust check**. Weaver sends one request through its
own decryption path and reports whether Android trusts the certificate. Capture
doesn't need to be running.

A passing check means Android trusts the certificate. It can't tell you whether
a particular app does. See
[Android and user certificates](../certificates-and-privacy.md#android-and-user-certificates).

### 4. Turn on Decrypt HTTPS

Switch on **Decrypt HTTPS** and agree to the prompt. The change applies the next
time capture starts.

Weaver checks every server's certificate against Android's built-in trusted
certificates before it forwards anything, so turning on decryption doesn't
weaken the connection to the server.

## Decrypt your own app

Most Android apps only trust certificates that came with the system, so their
HTTPS stays encrypted even with Weaver's certificate installed. Apps you build
yourself can opt in for debug builds. **HTTPS › Your own apps › Developer
helper** shows the steps for native Android, React Native and Expo projects.

For a native app, add `res/xml/debug_trust.xml`:

```xml
<network-security-config>
    <debug-overrides>
        <trust-anchors>
            <certificates src="user" />
        </trust-anchors>
    </debug-overrides>
</network-security-config>
```

and reference it from the manifest:

```xml
<application android:networkSecurityConfig="@xml/debug_trust" />
```

`debug-overrides` only applies to debuggable builds, so release builds of your
app are unaffected. Apps with their own certificate checks or a separate network
stack may still stay encrypted.

## Keep capture running in the background

Some phones stop background apps to save battery, which ends capture.

- **Samsung:** Settings › Apps › Weaver › Battery › **Unrestricted**
- **Other phones:** look for the battery or background setting under Settings ›
  Apps › Weaver. The setup guide's **Open app settings** goes there.

### Always-on VPN

Android can keep Weaver's VPN running at all times, including after a restart.
Turn it on in Android's VPN settings (**Settings › System VPN settings** in
Weaver opens them). While always-on is active, Weaver's **Start** button reads
**VPN settings**, and capture is stopped from there.

Don't turn on **Block connections without VPN** unless you mean to: if Weaver
stops, the phone loses all network access.

## QUIC and HTTP/3

HTTP/3 runs over QUIC, which Weaver can't decrypt. With **Block QUIC during
inspection** on (the default, under **HTTPS › Capture**), Weaver blocks QUIC
while decryption is active, so apps fall back to TCP, where their traffic can be
read. Most apps retry automatically. Turn it off if an app stops working, but its
HTTP/3 traffic will stay encrypted.

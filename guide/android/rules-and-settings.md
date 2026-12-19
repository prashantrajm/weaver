# Rules and settings on Android

## Rules

### App scope

The **Rules** tab lists every app Weaver has seen, each with an **Include**
switch. Turn an app off to stop decrypting it: its connections are still
listed, but passed through without being read. Each app also
shows what Weaver has learned about it, for example "N TLS connections
decrypted", "App trusts only system certificates" or "Possible certificate
pinning".

When Android doesn't identify a single app behind the traffic, for example
because several packages share one user ID, Weaver shows "No unique package
identified. Scope unavailable." and the switch isn't offered.

### Learned passthrough

When an app rejects Weaver's certificate, Weaver remembers the app or host and
lets later connections through without decryption, so the app keeps working.
These appear under **Learned passthrough**. Choose **Reset learned passthrough**
on an app to try decrypting it again, for example after adding the debug trust
configuration to your own app.

### Never decrypt

Add hosts or apps whose traffic should never be decrypted. Enter a host
(`api.example.com`), a domain with its subdomains (`*.example.com`) or a package
name, then choose **Add host** or **Add app**. **Forget learned** clears what
Weaver has learned automatically.

## Settings

### Appearance

**System**, **Light** or **Dark**.

### Always-on VPN

Opens Android's VPN settings. See
[Always-on VPN](capture.md#always-on-vpn).

### History

| Setting | Options | Default |
|---|---|---|
| **Keep for** | 1 day, 7 days, 30 days | 7 days |
| **Size budget** | 250, 500, 1000 or 2000 MB | 2000 MB |

Older history is removed when either limit is reached.

- **Save HAR 1.2** exports your history.
- **Clear all history** deletes it. Turn on **Overwrite body and message files
  first** to overwrite stored bodies before deleting them. Flash storage may
  still keep older copies, so this can't guarantee physical erasure.

You can also clear history from **Traffic › More options › Clear history**, or
for one app or domain from its screen.

### App lock

Turn on **App lock** to require your fingerprint, face or screen lock to open
Weaver. Screenshots of Weaver are blocked while app lock is on. Your phone needs
a screen lock for this to work.

### Removing the certificate

To stop trusting Weaver's certificate, open Android's **Settings › Security ›
Encryption and credentials › User credentials** (the path varies by
manufacturer), choose **Weaver**, and remove it.

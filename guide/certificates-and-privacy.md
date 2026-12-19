# Certificates, HTTPS and privacy

## How decryption works

HTTPS encrypts traffic between an app and a server. To read it, Weaver sits in
the middle: it answers the app with a certificate for the server's name, signed
by Weaver's own root certificate, and opens a separate encrypted connection to
the real server. If your device trusts Weaver's root certificate, the app
accepts the connection and Weaver can show what passes through.

Weaver checks each server's real certificate against the system's trusted
certificates, so a server with an invalid certificate isn't accepted on your
behalf.

## Your certificate is yours

- Weaver creates a new root certificate on each install. No certificate or key
  is shipped with the app or shared between users.
- The private key never leaves the device. On macOS it's stored in your login
  keychain. On iOS it's kept in the app's keychain and shared only with
  Weaver's own VPN extension. On Android it's created in the Android Keystore
  and can't be exported.
- Only the public certificate is ever saved to a file, so you can install it on
  a device.

Anyone holding your certificate's private key could read traffic from devices
that trust it. Weaver keeps the key on the device, so only remove or reinstall
trust deliberately, and don't install a Weaver certificate someone else sends
you.

## Privacy

- **Everything stays on your device.** Weaver has no account, no server, no
  analytics and no crash reporting. Captured traffic is forwarded to its
  original destination and stored locally.
- **What's stored.** Captured requests, saved requests, sessions and settings
  live on your device until you clear or delete them. On Android, history is
  pruned by the limits in **Settings › History**.
- **Captures contain secrets.** Requests can include passwords, tokens, cookies
  and personal data. Be careful with exported HAR files, session files, saved
  requests and screenshots.
- **The macOS app only changes what it says.** It sets the system proxy while
  capture runs and restores your settings when it stops. It trusts its
  certificate only after you confirm.

## What Weaver can't decrypt

Weaver is honest about the limits of HTTPS inspection. These apply to every
proxy of this kind:

- **Certificate pinning.** Some apps only accept a specific certificate, not
  any trusted one. They refuse Weaver's certificate, and Weaver shows the
  connection as pinned or rejected. Weaver doesn't try to bypass pinning. Add
  the host to the bypass list (macOS) or the never-decrypt list (Android) so the
  app keeps working.
- **QUIC and HTTP/3.** QUIC runs over UDP and can't be decrypted. Weaver blocks
  HTTP/3 by default so apps fall back to TCP.
- **Apps that ignore the proxy (macOS).** The system proxy setting is a request,
  not a rule. Apps that open their own connections without consulting it don't
  appear. On iPhone and iPad, the Wi-Fi proxy applies to most traffic but not
  all.
- **IPv6 (iOS).** Weaver for iOS captures IPv4. IPv6 traffic goes around it.
- **Apple services (macOS and iOS).** Skipped by default because they mostly pin.

## Android and user certificates

Since Android 7, apps only trust certificates that came with the system, unless
the app's developer opts in to certificates the user installs. The certificate
you install for Weaver is a user certificate, so:

- **Browsers** and apps that opt in, such as debug builds of apps configured
  for it, decrypt.
- **Most other apps** keep working, but their HTTPS stays encrypted. Weaver
  still shows which app connected where, when and how much.

This applies whether you capture with Weaver for Android or point an Android
phone at Weaver for macOS. Rooted devices and emulators can install a system
certificate, but Weaver doesn't do that for you. To decrypt your own app, see
[Decrypt your own app](android/capture.md#decrypt-your-own-app).

## Removing the certificate

### macOS

Open **Settings › Certificate** and choose **Remove Certificate…**, or use the
sidebar's certificate menu. Weaver stops capturing this Mac, removes the trust
setting and deletes the certificate from your login keychain. macOS asks you to
confirm. If an older version of Weaver added the certificate to the System
keychain, Weaver removes that copy too, which asks for an administrator's
password.

To also delete the private key, open **Keychain Access** and delete the
password item named **Weaver CA** from the login keychain.

To trust the certificate again later, choose **Trust Certificate…**.

### iPhone and iPad

Open **Settings › General › VPN & Device Management**, choose the Weaver
profile (**Weaver CA**, or **Weaver Root CA** if you installed it from a Mac) and
choose **Remove Profile**. This removes the certificate whether you
installed it for Weaver for iOS or for capturing through a Mac. Deleting Weaver
for iOS deletes its private key.

### Android

Open **Settings › Security › Encryption and credentials › User credentials**
(the path varies by manufacturer), choose **Weaver**, and remove it.
Uninstalling Weaver deletes the private key, so a leftover certificate can't be
used to decrypt anything.

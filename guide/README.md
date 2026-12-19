# Weaver User Guide

Weaver is an HTTP(S) debugging proxy that runs on your own device. It captures
the requests your apps make, decrypts HTTPS with a certificate created on that
device, and lets you inspect, edit, replay and mock the traffic.

This guide covers Weaver 1.0 for macOS, iOS and Android.

## macOS

1. [Install Weaver for macOS](macos/install.md)
2. [Capture traffic](macos/capture.md): this Mac, phones and tablets
3. [Inspect requests](macos/inspect.md): the traffic list, filters, search and the inspector
4. [Change traffic](macos/change-traffic.md): resend, compose, Map Local, breakpoints and host rules
5. [Keep your work](macos/keep-your-work.md): marks, saved requests, sessions and HAR
6. [Settings reference](macos/settings.md)

## iOS

1. [Build and install Weaver for iOS](ios/build-and-install.md): you build it
   with Xcode and sign it with your own Apple Developer Program team
2. [Set up and capture](ios/capture.md)
3. [Inspect and change traffic](ios/inspect-and-change.md)

## Android

1. [Build and install Weaver for Android](android/build-and-install.md): Weaver for
   Android is not on Google Play, so you build and sign it yourself
2. [Set up and capture](android/capture.md)
3. [Inspect traffic](android/inspect.md)
4. [Rules and settings](android/rules-and-settings.md)

## Both platforms

- [Certificates, HTTPS and privacy](certificates-and-privacy.md): how decryption
  works, what it can't decrypt, and how to remove the certificate
- [Troubleshooting](troubleshooting.md)

## Which one do I need?

| You want to inspect | Use |
|---|---|
| Browsers, apps and command-line tools on a Mac | Weaver for macOS |
| An iPhone or iPad, on the device itself | Weaver for iOS |
| An iPhone or iPad from a Mac | Weaver for macOS, with the device's Wi-Fi proxy pointed at the Mac |
| An Android phone, on the phone itself | Weaver for Android |
| An Android phone from a Mac | Weaver for macOS works, but most Android apps won't decrypt this way. See [Android and user certificates](certificates-and-privacy.md#android-and-user-certificates) |

# Install Weaver for macOS

## Requirements

- macOS 14 Sonoma or later
- Apple silicon or Intel (the app is a universal binary)
- An administrator account is easiest. A standard account works, but macOS asks
  for an administrator's password when Weaver changes the network settings.

## Download

1. Open the [latest release](https://github.com/prashantrajm/weaver/releases/latest).
2. Download `Weaver-<version>.dmg`.
3. Open the disk image and drag **Weaver** to **Applications**.
4. Open Weaver from Applications.

The app is signed with a Developer ID certificate and notarized by Apple, so it
opens without a Gatekeeper warning.

To check the download, compare its checksum with the `.sha256` file attached to
the release:

```sh
shasum -a 256 ~/Downloads/Weaver-1.0.0.dmg
```

## First launch

On first launch Weaver creates its own root certificate, the **Weaver Root CA**.
The sidebar shows "Preparing certificate authority…" and then "Ready — press
Start". The certificate is unique to your Mac, and its private key stays in your
login keychain.

Nothing is captured until you press **Start Capture**. Continue with
[Capture traffic](capture.md).

## Updating

Weaver doesn't update itself. Download the new disk image from the releases page
and replace the app in Applications. Your certificate, saved requests and rules
are kept.

## Uninstalling

1. Open **Settings › Certificate** and choose **Remove Certificate…**. See
   [Removing the certificate](../certificates-and-privacy.md#removing-the-certificate).
2. Quit Weaver. Your network settings are restored when it quits.
3. Move Weaver from Applications to the Trash.
4. Optionally delete `~/Library/Application Support/Weaver`, which holds the
   public certificate, saved requests and Map Local files.
5. Optionally open **Keychain Access** and delete the password item named
   **Weaver CA** from the login keychain. It holds the certificate's private key.

## Build from source

You need Xcode 16 or later (Swift 6).

```sh
git clone https://github.com/prashantrajm/weaver.git
cd weaver/apple
swift build
swift run Weaver
```

`./scripts/package-app.sh` builds a `Weaver.app` bundle in `apple/build/`.

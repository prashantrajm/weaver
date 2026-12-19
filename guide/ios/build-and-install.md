# Build and install Weaver for iOS

There's no prebuilt download of Weaver for iOS. You build it from source with
Xcode and sign it with your own Apple Developer Program team, then install it on
your iPhone or iPad. This takes about fifteen minutes the first time.

## Requirements

**iPhone or iPad**

- iOS or iPadOS 26 or later
- A real device. The simulator can build the app, but it can't run the VPN that
  Weaver captures with.

**Mac**

- Xcode 26 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), which generates the Xcode
  project: `brew install xcodegen`
- Git

**Apple account**

- Membership in the [Apple Developer Program](https://developer.apple.com/programs/).
  Weaver captures through a Network Extension and shares data with it through an
  App Group. Only a team enrolled in the program can sign those capabilities. A
  free Apple ID can't.

## 1. Get the source

```sh
git clone https://github.com/prashantrajm/weaver.git
cd weaver/apple/apps/ios
```

To build the exact 1.0.0 release, check out its tag: `git checkout v1.0.0`.

## 2. Sign in to Xcode

Open **Xcode › Settings › Accounts** and add the Apple ID that belongs to your
developer team.

## 3. Choose your team and bundle ID

You need two values:

- **Your team ID.** Find it at
  [developer.apple.com/account](https://developer.apple.com/account) under
  **Membership details**. It's ten characters, like `A1B2C3D4E5`.
- **A bundle ID you own.** Use reverse-DNS form with something unique to you,
  for example `com.yourname.weaver`. Bundle IDs are unique across all of
  Apple's developers, so a generic one like `com.weaver.ios` is already taken.

Weaver derives the rest from the bundle ID: the VPN extension is
`<bundle ID>.tunnel`, and the App Group is `group.<bundle ID>`. Xcode registers
all three with your team automatically.

## 4. Generate the project

Set both values in the same terminal, then generate:

```sh
export DEVELOPMENT_TEAM=A1B2C3D4E5
export WEAVER_BUNDLE_ID=com.yourname.weaver
xcodegen generate
```

The values are written into the generated project, so run `xcodegen generate`
again with the same values whenever you pull new code. If you skip the
`export` lines, signing fails with a literal `${WEAVER_BUNDLE_ID}` in the error.

## 5. Prepare the device

1. Connect the iPhone or iPad to your Mac with a cable, unlock it and tap
   **Trust** when asked.
2. Turn on Developer Mode: **Settings › Privacy & Security › Developer Mode**,
   then restart the device when asked and confirm. The option appears after the
   device has been connected to Xcode once.

## 6. Build and run

```sh
open Weaver.xcodeproj
```

1. Pick the **Weaver-iOS** scheme. The scheme called **Weaver** is the macOS
   app and can't build for iOS.
2. Pick your device as the run destination.
3. Press **Run** (**⌘R**).

Xcode registers the device with your team, creates the signing profiles and
installs the app. Weaver opens on the device when it's done.

If the device says the developer is untrusted, open **Settings › General › VPN &
Device Management**, choose your developer certificate and trust it.

### From the command line

```sh
xcodebuild -project Weaver.xcodeproj -scheme Weaver-iOS \
  -destination 'generic/platform=iOS' -configuration Release \
  -allowProvisioningUpdates -derivedDataPath build build
xcrun devicectl list devices
xcrun devicectl device install app --device <device ID> \
  build/Build/Products/Release-iphoneos/Weaver.app
```

## How long the build lasts

Builds signed for development stop opening when their provisioning profile
expires, which is a year for Developer Program teams. Build and run again
before then. Your certificate, saved requests and settings are kept as long as
you use the same bundle ID and team.

## Updating

```sh
git pull
xcodegen generate   # with the same DEVELOPMENT_TEAM and WEAVER_BUNDLE_ID
```

Then run the **Weaver-iOS** scheme on your device again.

## Uninstalling

1. Remove the certificate profile. See
   [Removing the certificate](../certificates-and-privacy.md#iphone-and-ipad).
2. Delete the app from the Home Screen. Its VPN configuration is removed with
   it.

## Next

[Set up and capture](capture.md).

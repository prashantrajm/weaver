# Build and install Weaver for Android

Weaver for Android isn't available on Google Play. Google Play only accepts
apps that use Android's VPN service from developers with an organization
account, and Weaver is published by an individual developer. Instead, you build
the app from source and sign it with your own key. This takes about fifteen
minutes the first time.

## Requirements

**Phone**

- Android 10 or later
- A 64-bit device (arm64). 32-bit-only phones aren't supported. The x86_64
  build is for the Android emulator.

**Computer** (macOS, Linux or Windows with WSL)

| Tool | Version |
|---|---|
| JDK | 17 or later |
| Android SDK | Platform 37 (Android Studio installs it when you open the project) |
| Android NDK | 28.2.13676358 |
| Go | 1.27.5 or later |
| Git | Any recent version |

The build uses Go and `gomobile` to compile Weaver's capture engine. `gomobile`
is installed automatically on the first build.

## 1. Get the source

```sh
git clone https://github.com/prashantrajm/weaver.git
cd weaver/android
```

To build the exact 1.0.0 release, check out its tag: `git checkout v1.0.0`.

## 2. Install the Android tools

The easiest route is [Android Studio](https://developer.android.com/studio):
open the `android` folder and let it install the SDK components it asks for.
Then install the NDK from the command line:

```sh
sdkmanager --install "ndk;28.2.13676358"
```

or in Android Studio under **Settings › Languages & Frameworks › Android SDK ›
SDK Tools › NDK (Side by side)**, with **Show Package Details** checked.

Make sure Gradle can find the SDK. Android Studio writes `local.properties` for
you; on the command line, set `ANDROID_HOME`:

```sh
export ANDROID_HOME="$HOME/Library/Android/sdk"   # macOS
export ANDROID_HOME="$HOME/Android/Sdk"           # Linux
```

If your NDK lives elsewhere, set `ANDROID_NDK_HOME` to its folder.

Install Go from [go.dev/dl](https://go.dev/dl/) and check it's on your `PATH`:

```sh
go version
```

## 3. Create your signing key

Android only installs signed apps. Create a key once and keep it safe:

```sh
keytool -genkeypair -v \
  -keystore ~/weaver-release.jks \
  -alias weaver \
  -keyalg RSA -keysize 4096 -validity 10000
```

`keytool` comes with the JDK. It asks for a password and a name; the name can be
anything.

> **Keep this file and its password.** Android only installs an update over an
> existing app if both are signed with the same key. If you lose the key, you
> have to uninstall Weaver to install a new build, which also deletes its
> certificate and capture history.

## 4. Point the build at your key

Create `android/keystore.properties`:

```properties
storeFile=/Users/you/weaver-release.jks
storePassword=your-keystore-password
keyAlias=weaver
keyPassword=your-key-password
```

`storeFile` can be absolute or relative to the `android` folder. Git ignores
`keystore.properties`, so it won't be committed.

## 5. Build

From the `android` folder:

```sh
./gradlew :app:assembleRelease
```

The first build downloads Gradle and its dependencies and compiles the engine,
so it takes a few minutes. The signed app is written to:

```
android/app/build/outputs/apk/release/app-release.apk
```

Check the signature if you like (`apksigner` is in the SDK's `build-tools`
folder):

```sh
apksigner verify --print-certs app/build/outputs/apk/release/app-release.apk
```

Without `keystore.properties`, the build produces `app-release-unsigned.apk`,
which you can sign afterwards with `apksigner sign --ks ~/weaver-release.jks`.

## 6. Install on your phone

### With USB debugging (recommended)

1. On the phone, open **Settings › About phone** and tap **Build number** seven
   times to enable Developer options.
2. In **Settings › Developer options** (under **System** on some phones), turn
   on **USB debugging**.
3. Connect the phone, accept the prompt to allow debugging, then run:

```sh
adb install -r app/build/outputs/apk/release/app-release.apk
```

`adb` is in the SDK's `platform-tools` folder.

### By copying the file

1. Copy `app-release.apk` to the phone (USB, cloud storage or email to
   yourself).
2. Open it in the Files app.
3. When Android asks, allow that app to **Install unknown apps**, then go back
   and choose **Install**.

Google Play Protect may warn that it doesn't recognise the app, because it
wasn't installed from Play. Choose to install anyway. You built it from source
yourself.

## Updating

```sh
git pull
./gradlew :app:assembleRelease
adb install -r app/build/outputs/apk/release/app-release.apk
```

Use the same key as before. Your certificate, settings and history are kept.

## Next

[Set up and capture](capture.md).

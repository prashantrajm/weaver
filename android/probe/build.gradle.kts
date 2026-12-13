plugins {
    alias(libs.plugins.android.application)
}

// A tiny debuggable app that opts in to user CAs, the way a developer would,
// so device checks have one known app Weaver must decrypt.
android {
    namespace = "com.weaver.probe"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        applicationId = "com.weaver.probe"
        minSdk = 29
        targetSdk = 37
        versionCode = 1
        versionName = "0.1.0"
    }
}

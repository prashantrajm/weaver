plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.compose)
}

android {
    namespace = "com.weaver.android"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        applicationId = "com.weaver.android"
        minSdk = 29
        targetSdk = 37
        versionCode = 1
        versionName = "0.1.0"
    }

    testOptions.unitTests.isIncludeAndroidResources = true

    // BouncyCastle's three jars ship identical license and OSGi metadata.
    packaging.resources {
        pickFirsts += "META-INF/LICENSE.md"
        excludes += "META-INF/versions/9/OSGI-INF/MANIFEST.MF"
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }
}

val vpnAar = layout.buildDirectory.file("generated/vpn/weaver.aar")
val buildVpn = tasks.register<Exec>("buildVpn") {
    val source = rootProject.layout.projectDirectory.dir("engine/tun")
    inputs.dir(source)
    outputs.file(vpnAar)
    environment("ANDROID_HOME", androidComponents.sdkComponents.sdkDirectory.get().asFile.absolutePath)
    commandLine("bash", source.file("build.sh").asFile.absolutePath, vpnAar.get().asFile.absolutePath)
}

dependencies {
    implementation(libs.androidx.core)
    implementation(files(vpnAar).builtBy(buildVpn))
    implementation(project(":core:data"))
    testImplementation(libs.coroutines.test)
    implementation(project(":core:model"))
    implementation(project(":feature:traffic"))
    implementation(libs.lifecycle.viewmodel)
    implementation(libs.lifecycle.runtime.compose)
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.compose.test)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.material3)
    implementation("androidx.compose.material3.adaptive:adaptive-layout:1.2.0")
    implementation("androidx.compose.material3.adaptive:adaptive-navigation:1.2.0")
    implementation(libs.activity.compose)
}

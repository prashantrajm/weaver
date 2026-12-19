import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.compose)
    alias(libs.plugins.serialization)
}

val keystoreProperties = Properties().apply {
    rootProject.file("keystore.properties").takeIf { it.isFile }?.inputStream()?.use(::load)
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
        versionCode = 2
        versionName = "1.0.0"
    }

    signingConfigs {
        if (keystoreProperties.isNotEmpty()) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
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
    implementation(libs.adaptive.layout)
    implementation(libs.adaptive.navigation)
    implementation(libs.activity.compose)
    implementation(libs.compose.navigation.suite)
    implementation(libs.compose.icons)
    implementation(libs.navigation3.runtime)
    implementation(libs.navigation3.ui)
    implementation(libs.adaptive.navigation3)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.lifecycle.viewmodel.navigation3)
}

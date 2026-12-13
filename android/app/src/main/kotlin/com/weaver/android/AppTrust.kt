package com.weaver.android

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import java.util.concurrent.ConcurrentHashMap
import org.xmlpull.v1.XmlPullParser

/**
 * What an app's network security config says about user-installed CAs.
 * `null` anchors mean the element declared none and inherits.
 */
internal data class TrustConfig(
    val baseUser: Boolean? = null,
    val domains: List<DomainTrust> = emptyList(),
    val debugUser: Boolean = false,
) {
    data class DomainTrust(val domain: String, val subdomains: Boolean, val user: Boolean?)

    /**
     * Whether a connection to [host] would accept a user CA. [legacy] apps
     * (target SDK below 24) trust user CAs by default.
     */
    fun trustsUser(host: String, legacy: Boolean, debuggable: Boolean): Boolean {
        if (debuggable && debugUser) return true
        val base = baseUser ?: legacy
        val name = host.trimEnd('.').lowercase()
        // The most specific match wins: an exact domain, then the longest suffix.
        val match = domains
            .filter { name == it.domain || (it.subdomains && name.endsWith(".${it.domain}")) }
            .maxWithOrNull(compareBy({ it.domain == name }, { it.domain.length }))
        return match?.user ?: base
    }

    companion object {
        /** Reads a compiled or plain network-security-config document. */
        fun parse(parser: XmlPullParser): TrustConfig {
            var baseUser: Boolean? = null
            var debugUser = false
            val domains = mutableListOf<DomainTrust>()
            // One frame per open base-config, domain-config or debug-overrides.
            class Frame(val tag: String, val inherited: Boolean?) {
                val names = mutableListOf<Pair<String, Boolean>>()
                var anchors: Boolean? = null
                val user get() = anchors ?: inherited
            }
            val stack = ArrayDeque<Frame>()
            var event = parser.eventType
            while (event != XmlPullParser.END_DOCUMENT) {
                when (event) {
                    XmlPullParser.START_TAG -> when (parser.name) {
                        "base-config", "debug-overrides" -> stack.addLast(Frame(parser.name, null))
                        // Nested domain-configs inherit their parent's anchors; top-level ones the base.
                        "domain-config" -> stack.addLast(Frame(parser.name, stack.lastOrNull()?.user))
                        "domain" -> stack.lastOrNull()?.let { frame ->
                            val subdomains = parser.getAttributeValue(null, "includeSubdomains").toBoolean()
                            val text = parser.nextText().trim().trimEnd('.').lowercase()
                            if (text.isNotEmpty()) frame.names += text to subdomains
                        }
                        "trust-anchors" -> stack.lastOrNull()?.let { if (it.anchors == null) it.anchors = false }
                        "certificates" -> if (parser.getAttributeValue(null, "src") == "user") {
                            stack.lastOrNull()?.anchors = true
                        }
                    }
                    XmlPullParser.END_TAG -> when (parser.name) {
                        "base-config" -> baseUser = stack.removeLastOrNull()?.anchors
                        "debug-overrides" -> debugUser = stack.removeLastOrNull()?.anchors == true
                        "domain-config" -> stack.removeLastOrNull()?.let { frame ->
                            // Null still means "inherit the base", resolved at lookup time.
                            frame.names.forEach { (name, subs) -> domains += DomainTrust(name, subs, frame.user) }
                        }
                    }
                }
                event = parser.next()
            }
            return TrustConfig(baseUser, domains, debugUser)
        }
    }
}

/**
 * Predicts whether an installed app will accept Weaver's user-installed CA,
 * so apps that never will are passed through instead of breaking once per
 * host. Null means unknown, and the caller should try decryption.
 */
internal class InstalledAppTrust(private val context: Context) {
    private class App(val config: TrustConfig?, val legacy: Boolean, val debuggable: Boolean)

    private val cache = ConcurrentHashMap<String, Result<App>>()

    fun trustsUser(packageName: String, host: String): Boolean? {
        val app = cache.getOrPut(packageName) {
            runCatching { load(packageName) }.also { result ->
                // One line per package per capture: whether its config could be read.
                result.exceptionOrNull()?.let { Log.w(TAG, "trust config unreadable for $packageName: $it") }
                    ?: Log.i(TAG, "trust config read for $packageName")
            }
        }.getOrNull() ?: return null
        return (app.config ?: TrustConfig()).trustsUser(host, app.legacy, app.debuggable)
    }

    private fun load(packageName: String): App {
        val info = context.packageManager.getApplicationInfo(packageName, 0)
        val legacy = info.targetSdkVersion < Build.VERSION_CODES.N
        val debuggable = info.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        val app = context.createPackageContext(packageName, 0)
        val id = networkSecurityConfig(app, packageName)
        val config = if (id == 0) null else app.resources.getXml(id).use(TrustConfig::parse)
        return App(config, legacy, debuggable)
    }

    /** The `android:networkSecurityConfig` resource from the app's own manifest, or 0. */
    private fun networkSecurityConfig(app: Context, packageName: String): Int {
        // Cookie 1 is the framework, and OEMs add overlays before the app's own
        // APK, so search until the manifest that names this package turns up.
        for (cookie in 1..MAX_COOKIE) {
            val parser = try {
                app.assets.openXmlResourceParser(cookie, "AndroidManifest.xml")
            } catch (_: Exception) {
                continue
            }
            parser.use {
                var owner: String? = null
                while (it.next() != XmlPullParser.END_DOCUMENT) {
                    if (it.eventType != XmlPullParser.START_TAG) continue
                    when (it.name) {
                        "manifest" -> owner = it.getAttributeValue(null, "package")
                        "application" -> if (owner == packageName) {
                            return it.getAttributeResourceValue(ANDROID, "networkSecurityConfig", 0)
                        } else {
                            break
                        }
                    }
                }
            }
        }
        throw PackageManager.NameNotFoundException("manifest for $packageName")
    }

    private companion object {
        const val TAG = "WeaverTrust"
        const val ANDROID = "http://schemas.android.com/apk/res/android"
        const val MAX_COOKIE = 256
    }
}

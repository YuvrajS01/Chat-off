package io.github.yuvrajs01.tacitly

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.FileProvider
import java.io.File
import java.security.MessageDigest

/** A class of its own, so that it cannot clash with the one of a plugin. */
class UpdateProvider : FileProvider()

/** Checks a downloaded update and leaves it to Android's installer. */
class Update(private val context: Context) {
    /** Takes a moment, so not for the main thread. Deletes what is not right. */
    fun fine(path: String, sha256: String): Boolean {
        val file = File(path)
        val ok = try {
            // Nothing but what we downloaded ourselves.
            file.canonicalFile.parentFile == File(context.cacheDir, "update").canonicalFile && hash(file) == sha256 && ours(file)
        } catch (_: Exception) {
            false
        }
        if (!ok) file.delete()
        return ok
    }

    fun open(path: String): Boolean {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.update", File(path))
        return try {
            context.startActivity(
                Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
            )
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun hash(file: File): String {
        val d = MessageDigest.getInstance("SHA-256")
        file.inputStream().use {
            val b = ByteArray(1 shl 16)
            while (true) {
                val n = it.read(b)
                if (n < 0) break
                d.update(b, 0, n)
            }
        }
        return d.digest().joinToString("") { "%02x".format(it) }
    }

    /** The same app, newer, and signed with the same key. Android checks this too, but only says that it failed. */
    @Suppress("DEPRECATION")
    private fun ours(file: File): Boolean {
        val pm = context.packageManager
        val flag = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val new = pm.getPackageArchiveInfo(file.path, flag) ?: return false
        val now = pm.getPackageInfo(context.packageName, flag)
        if (new.packageName != context.packageName || code(new) <= code(now)) return false
        val theirs = signers(new)
        // Some versions of Android cannot read them from a file. The installer still does.
        return theirs.isEmpty() || theirs == signers(now)
    }

    @Suppress("DEPRECATION")
    private fun code(p: PackageInfo) = if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else p.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signers(p: PackageInfo) =
        (if (Build.VERSION.SDK_INT >= 28) p.signingInfo?.apkContentsSigners else p.signatures).orEmpty().map { it.toCharsString() }.toSet()
}

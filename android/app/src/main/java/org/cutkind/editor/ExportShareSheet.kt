// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri

internal enum class ShareDestination(val title: String, val url: String, vararg val packages: String) {
    TIKTOK("TikTok", "https://www.tiktok.com/upload", "com.zhiliaoapp.musically", "com.ss.android.ugc.trill"),
    YOUTUBE("YouTube", "https://www.youtube.com/upload", "com.google.android.youtube"),
    INSTAGRAM("Instagram", "https://www.instagram.com/", "com.instagram.android"),
    FACEBOOK("Facebook", "https://www.facebook.com/", "com.facebook.katana"),
    X("X", "https://x.com/compose/post", "com.twitter.android")
}

// https://developer.android.com/training/sharing/send#send-binary-content
internal fun shareMovieIntent(movie: Uri, receiver: String? = null) = Intent(Intent.ACTION_SEND).apply {
    type = "video/mp4"
    putExtra(Intent.EXTRA_STREAM, movie)
    clipData = ClipData.newRawUri("Cutkind movie", movie)
    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    setPackage(receiver)
}

@Composable
internal fun ExportShareSheet(movie: Uri, message: String, close: () -> Unit) {
    val context = LocalContext.current
    var error by rememberSaveable(movie) { mutableStateOf<String?>(null) }
    var unavailable by rememberSaveable(movie) { mutableStateOf<ShareDestination?>(null) }

    fun launch(intent: Intent): Boolean {
        error = null
        return try {
            context.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            error = "Can’t share this file directly. Select the saved video in the app."
            false
        }
    }

    Sheet("Your video is ready", close) {
        Text(message, color = Mint)
        Text("Choose an app, sign in if needed and review your post there.", color = Soft)
        ShareDestination.entries.chunked(2).forEach { pair ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                pair.forEach { destination ->
                    FilledTonalButton(onClick = {
                        unavailable = null
                        for (receiver in destination.packages) {
                            if (launch(shareMovieIntent(movie, receiver))) return@FilledTonalButton
                        }
                        unavailable = destination
                    }, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) {
                        Text(destination.title)
                    }
                }
                if (pair.size == 1) Spacer(Modifier.weight(1f))
            }
        }
        unavailable?.let { destination ->
            Text("Direct sharing is unavailable. Open the site and select the saved video.", color = Soft)
            TextButton(onClick = {
                if (!launch(Intent(Intent.ACTION_VIEW, destination.url.toUri()))) {
                    error = "Couldn’t open the site. Try another app."
                }
            }) { Text("Open ${destination.title}") }
        }
        error?.let { Text(it, color = Rose) }
        Action("Share with another app", Icons.Rounded.Share, true) {
            unavailable = null
            if (!launch(Intent.createChooser(shareMovieIntent(movie), null)) && error == null) {
                error = "No apps available. Select your saved video in the app you want to use."
            }
        }
        TextButton(close, Modifier.fillMaxWidth()) { Text("Done") }
    }
}

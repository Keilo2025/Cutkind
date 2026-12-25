// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import java.io.File
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow

data class ExportState(val running: Boolean = false, val progress: Int = -1, val message: String = "",
                       val savedMovie: Uri? = null)

@OptIn(UnstableApi::class)
class ExportService : Service() {
    companion object {
        private const val CANCEL = "org.cutkind.editor.CANCEL"
        private const val CHANNEL = "exports"
        private const val ID = 30
        val status = MutableStateFlow(ExportState())

        // Called on the main thread. The service owns the frozen edit, even after rotation.
        private var pending: Timeline? = null
        fun start(context: Context, timeline: Timeline, edge: Int, target: Uri?) {
            check(!status.value.running)
            pending = timeline
            status.value = ExportState(true)
            try {
                context.startForegroundService(Intent(context, ExportService::class.java)
                    .setData(target).putExtra("edge", edge))
            } catch (e: Exception) {
                pending = null
                status.value = ExportState()
                throw e
            }
        }
        fun cancel(context: Context) {
            context.startService(Intent(context, ExportService::class.java).setAction(CANCEL))
        }
    }

    private val scope = MainScope()
    private val output by lazy { File(cacheDir, "render.mp4") }
    private var transformer: Transformer? = null
    private var job: Job? = null
    private val manager by lazy { getSystemService(NotificationManager::class.java) }

    override fun onBind(intent: Intent?) = null

    private fun notification(progress: Int): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val cancel = PendingIntent.getService(this, 0,
            Intent(this, ExportService::class.java).setAction(CANCEL), flags)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_export).setContentTitle("Exporting Cutkind movie")
            .setProgress(100, progress.coerceAtLeast(0), progress < 0)
            .setOnlyAlertOnce(true).setOngoing(true)
            .setContentIntent(PendingIntent.getActivity(this, 1, Intent(this, MainActivity::class.java), flags))
            .addAction(Notification.Action.Builder(null, "Cancel", cancel).build()).build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == CANCEL) {
            finishExport("Export cancelled.")
            return START_NOT_STICKY
        }
        val timeline = pending
        pending = null
        if (timeline == null || intent == null) {
            finishExport("Export interrupted. Please try again.")
            return START_NOT_STICKY
        }
        try {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "Movie exports",
                NotificationManager.IMPORTANCE_LOW))
            val type = if (Build.VERSION.SDK_INT >= 35) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
                else ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            startForeground(ID, notification(-1), type)
            val edge = intent.getIntExtra("edge", 0)
            output.delete()
            val renderer = Movie.transformer(this, object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    transformer = null
                    job?.cancel()
                    job = scope.launch {
                        try {
                            val saved = withContext(Dispatchers.IO) { publish(intent.data) }
                            finishExport(if (intent.data == null) "Saved to Movies/Cutkind." else "Movie saved.", saved)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            failed(e)
                        }
                    }
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    failed(exportException)
                }
            })
            transformer = renderer
            job = scope.launch {
                try {
                    val media = ProjectStore(this@ExportService).media
                    val movie = withContext(Dispatchers.IO) { Movie.build(timeline, media, edge) }
                    renderer.start(movie, output.path)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    failed(e)
                    return@launch
                }
                val holder = ProgressHolder()
                while (isActive) {
                    delay(500)
                    if (renderer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) {
                        status.value = ExportState(true, holder.progress)
                        if (Build.VERSION.SDK_INT < 33 ||
                            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) ==
                                android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            manager.notify(ID, notification(holder.progress))
                        }
                    }
                }
            }
        } catch (e: Exception) {
            failed(e)
        }
        return START_NOT_STICKY
    }

    private suspend fun publish(target: Uri?): Uri {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, "Cutkind-${System.currentTimeMillis()}.mp4")
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, "Movies/Cutkind")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val uri = target ?: checkNotNull(contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values))
        try {
            checkNotNull(contentResolver.openOutputStream(uri, "wt")).use { destination ->
                output.inputStream().use { source ->
                    val buffer = ByteArray(128 * 1024)
                    while (true) {
                        currentCoroutineContext().ensureActive()
                        val count = source.read(buffer)
                        if (count < 0) break
                        destination.write(buffer, 0, count)
                    }
                }
            }
            if (target == null) {
                values.clear()
                values.put(MediaStore.Video.Media.IS_PENDING, 0)
                check(contentResolver.update(uri, values, null, null) == 1)
            }
            return uri
        } catch (e: Exception) {
            if (target == null) contentResolver.delete(uri, null, null)
            throw e
        }
    }

    private fun failed(e: Exception) {
        Log.e("Cutkind", "Movie export failed", e)
        finishExport("Export failed. ${e.localizedMessage ?: "Try a lower resolution."}")
    }

    private fun finishExport(message: String, savedMovie: Uri? = null) {
        job?.cancel()
        transformer?.cancel()
        transformer = null
        output.delete()
        status.value = ExportState(message = message, savedMovie = savedMovie)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onTimeout(startId: Int, fgsType: Int) = finishExport("Android stopped the long export.")

    override fun onDestroy() {
        scope.cancel()
        transformer?.cancel()
        if (status.value.running) status.value = ExportState(message = "Export interrupted.")
        super.onDestroy()
    }
}

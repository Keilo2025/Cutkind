// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.app.Application
import android.net.Uri
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.media3.common.Player
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class Editor(app: Application, val store: ProjectStore) : AndroidViewModel(app) {
    constructor(app: Application) : this(app, ProjectStore(app))
    var timeline by mutableStateOf(Timeline())
        private set
    var selected by mutableStateOf<String?>(null)
        private set
    val clip get() = timeline.clips.find { it.id == selected }
    var frame by mutableIntStateOf(0)
        private set
    var busy by mutableStateOf<String?>(null)
        private set
    var message by mutableStateOf<String?>(null)
    var recoveryFailed by mutableStateOf(false)
        private set
    var player by mutableStateOf<Player?>(null)
    var safeMargins by mutableStateOf(false)
    var playing by mutableStateOf(false)
    var exportEdge = 720
    var importTrack: Int? = null

    private data class Snapshot(val project: Timeline, val selected: String?, val frame: Int)
    private val past = mutableStateListOf<Snapshot>()
    private val future = mutableStateListOf<Snapshot>()
    val canUndo get() = past.isNotEmpty()
    val canRedo get() = future.isNotEmpty()
    private fun snapshot() = Snapshot(timeline, selected, frame)

    init {
        task("Opening draft") {
            recoveryFailed = true
            val project = withContext(Dispatchers.IO) {
                store.read().also {
                    if (!ExportService.status.value.running) store.collect(it.files.toSet())
                }
            }
            show(Snapshot(project, null, 0))
        }
    }

    private fun task(name: String, block: suspend () -> Unit) {
        if (busy != null) return
        player?.pause()
        busy = name
        viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                message = e.localizedMessage?.takeIf { it.isNotBlank() } ?: "Could not finish this action."
            } finally {
                busy = null
            }
        }
    }

    private fun show(next: Snapshot) {
        timeline = next.project
        recoveryFailed = false
        selected = next.selected?.takeIf { id -> timeline.clips.any { it.id == id } }
            ?: timeline.clips.minByOrNull { it.start }?.id
        frame = next.frame.coerceIn(0, (timeline.duration - 1).coerceAtLeast(0))
    }

    private suspend fun save(next: Snapshot) {
        withContext(Dispatchers.IO) { store.save(next.project) }
        show(next)
    }

    private suspend fun commit(next: Timeline, id: String?, at: Int) {
        if (next == timeline && !recoveryFailed) return
        val old = snapshot()
        save(Snapshot(next, id, at))
        past.add(old)
        if (past.size > 50) past.removeAt(0)
        future.clear()
    }

    fun edit(id: String? = selected, at: Int = frame, change: Timeline.() -> Timeline) = task("Saving") {
        commit(timeline.change().revised(), id, at)
    }

    fun apply(clip: Clip) = edit(clip.id, if (clip.contains(frame)) frame else clip.start) { replace(clip) }

    fun swap(clip: Clip, step: Int) = task("Saving") {
        val next = timeline.swap(clip, step)
        commit(next, clip.id, next.clips.first { it.id == clip.id }.start)
    }

    fun extractAudio(clip: Clip) = task("Saving") {
        val next = timeline.extractAudio(clip.id)
        commit(next, next.clips.last().id, frame)
    }

    fun split(at: Int = frame) = task("Saving") {
        val next = timeline.split(checkNotNull(selected), at)
        commit(next, next.clips.last().id, at)
    }

    fun history(redo: Boolean) = task("Saving") {
        val from = if (redo) future else past
        val to = if (redo) past else future
        val old = snapshot()
        if (from.isNotEmpty()) {
            save(from.last())
            to.add(old)
            from.removeAt(from.lastIndex)
        }
    }

    fun add(uris: List<Uri>? = null) = task("Adding media") {
        val items = withContext(Dispatchers.IO) { uris?.map(store::import) ?: store.sample() }
        val next = timeline.add(items, importTrack)
        val first = next.clips[timeline.clips.size]
        commit(next, first.id, first.start)
    }

    fun open(uri: Uri?) = task(if (uri == null) "New edit" else "Opening project") {
        val next = withContext(Dispatchers.IO) {
            if (uri == null) Timeline()
            else checkNotNull(getApplication<Application>().contentResolver.openInputStream(uri)).use(store::unpack)
        }
        save(Snapshot(next, null, 0))
        past.clear()
        future.clear()
    }

    fun pack(uri: Uri) = task("Saving project") {
        val project = timeline
        withContext(Dispatchers.IO) {
            checkNotNull(getApplication<Application>().contentResolver.openOutputStream(uri, "wt")).use {
                store.pack(project, it)
            }
        }
        message = "Project saved."
    }

    fun export(target: Uri?) {
        try {
            player?.pause()
            ExportService.start(getApplication(), timeline, exportEdge, target)
        } catch (e: Exception) {
            message = e.message ?: "Could not start export."
        }
    }

    fun seek(target: Int, id: String? = selected) {
        player?.pause()
        selected = id
        frame = target.coerceIn(0, (timeline.duration - 1).coerceAtLeast(0))
        player?.seekTo((us(frame) + 500) / 1000)
    }

    fun tick(positionMs: Long) {
        frame = (positionMs * FPS / 1000).toInt().coerceIn(0, (timeline.duration - 1).coerceAtLeast(0))
    }

    fun toggle() {
        val current = player ?: return
        if (current.playWhenReady) current.pause()
        else {
            if (current.playbackState == Player.STATE_ENDED) seek(0)
            current.play()
        }
    }
}

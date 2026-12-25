// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.os.Handler
import android.util.Log
import android.view.SurfaceView
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.*
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.ExperimentalApi
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.CompositionPlayer
import kotlinx.coroutines.*
import kotlinx.coroutines.android.asCoroutineDispatcher
import kotlin.math.roundToInt
import kotlin.math.abs

@Composable
fun Workspace(editor: Editor, onAdd: (Int?) -> Unit, onSave: () -> Unit, onPanel: (PanelType) -> Unit) {
    val project = editor.timeline
    BackHandler(enabled = editor.playing) { editor.player?.pause() }
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            var menu by remember { mutableStateOf(false) }
            Box {
                TextButton(onClick = { menu = true }) {
                    Text("Cutkind", fontSize = 19.sp, fontWeight = FontWeight.Bold, color = Color.White)
                    Icon(Icons.Rounded.ExpandMore, "Project menu")
                }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text("Save Project") }, { menu = false; onSave() })
                    DropdownMenuItem({ Text("Open Project") }, { menu = false; onPanel(PanelType.OPEN) })
                    DropdownMenuItem({ Text("New edit") }, { menu = false; onPanel(PanelType.NEW) })
                    DropdownMenuItem({ Text("Cutkind Help") }, { menu = false; onPanel(PanelType.HELP) })
                }
            }
            Spacer(Modifier.weight(1f))
            IconButton({ editor.history(false) }, enabled = editor.canUndo) { Icon(Icons.AutoMirrored.Rounded.Undo, "Undo") }
            IconButton({ editor.history(true) }, enabled = editor.canRedo) { Icon(Icons.AutoMirrored.Rounded.Redo, "Redo") }
            Button({ onPanel(PanelType.EXPORT) }, contentPadding = PaddingValues(horizontal = 15.dp)) {
                Icon(Icons.Rounded.FileUpload, null, Modifier.size(18.dp))
                Text("Export")
            }
        }
        BoxWithConstraints(Modifier.weight(1f)) {
            if (maxWidth > maxHeight && maxWidth >= 560.dp) {
                Row {
                    Column(Modifier.weight(1f)) { Monitor(editor) }
                    Column(Modifier.weight(1.15f)) { Controls(editor, onAdd, onPanel) }
                }
            } else {
                Column {
                    Column(Modifier.weight(1f)) { Monitor(editor) }
                    Column(Modifier.height(minOf(this@BoxWithConstraints.maxHeight * 0.50f, 365.dp))) { Controls(editor, onAdd, onPanel) }
                }
            }
        }
    }
    LaunchedEffect(project) {
        while (true) {
            val player = editor.player
            if (player?.isPlaying == true) editor.tick(player.currentPosition)
            delay(if (editor.playing) 33 else 170)
        }
    }
}

@androidx.annotation.OptIn(UnstableApi::class, ExperimentalApi::class)
@Composable
private fun ColumnScope.Monitor(editor: Editor) {
    val context = LocalContext.current
    val project = editor.timeline
    val surface = remember(context) { SurfaceView(context) }
    var problem by remember(project) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    LifecycleStartEffect(project, surface) {
        val player = CompositionPlayer.Builder(context).build()
        player.addListener(object : Player.Listener {
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                editor.playing = playWhenReady && player.playbackState != Player.STATE_ENDED
            }
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) {
                    editor.tick(us(project.duration) / 1000)
                    player.pause()
                }
            }
            override fun onPlayerError(error: PlaybackException) {
                Log.e("Cutkind", "Preview failed", error)
                problem = "Preview unavailable · ${error.errorCodeName.removePrefix("ERROR_CODE_")}"
                editor.playing = false
            }
        })
        // A quick edit can dispose this player while Movie.build is still running.
        // Media3 only accepts clearVideoSurfaceView for an attached surface.
        player.setVideoSurfaceView(surface)
        // Movie preparation can finish on a worker. Resume the player on its own looper,
        // even when the surrounding composition uses a test dispatcher.
        val playerDispatcher = Handler(player.applicationLooper).asCoroutineDispatcher()
        val preview = scope.launch(playerDispatcher) {
            try {
                val movie = withContext(Dispatchers.IO) { Movie.build(project, editor.store.media, 720) }
                player.setComposition(movie, (us(editor.frame) + 500) / 1000)
                player.prepare()
                editor.player = player
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.e("Cutkind", "Cannot prepare preview", e)
                problem = e.message ?: "Cannot preview this edit."
            }
        }
        onStopOrDispose {
            preview.cancel()
            player.clearVideoSurfaceView(surface)
            player.release()
            editor.player = null
            editor.playing = false
        }
    }
    Box(Modifier.fillMaxWidth().weight(1f).padding(horizontal = 12.dp, vertical = 4.dp),
        contentAlignment = Alignment.Center) {
        AndroidView(factory = { surface }, modifier = Modifier
            .aspectRatio(if (project.vertical) 9f / 16 else 16f / 9)
            .background(Color.Black).clickable(onClickLabel = "Play or pause", onClick = editor::toggle))
        if (editor.safeMargins) SafeGuides(Modifier.aspectRatio(if (project.vertical) 9f / 16 else 16f / 9))
        problem?.let { Text(it, Modifier.background(Panel).padding(10.dp), color = Rose) }
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp), horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically) {
        Text(timecode(editor.frame), color = Rose, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
        Spacer(Modifier.weight(1f))
        IconButton({ editor.seek(editor.frame - 1) }) { Icon(Icons.Rounded.SkipPrevious, "Previous frame") }
        FilledIconButton(editor::toggle) {
            if (editor.playing) Icon(Icons.Rounded.Pause, "Pause")
            else Icon(Icons.Rounded.PlayArrow, "Play")
        }
        IconButton({ editor.seek(editor.frame + 1) }) { Icon(Icons.Rounded.SkipNext, "Next frame") }
        Spacer(Modifier.weight(1f))
        Text(timecode(project.duration), color = Soft, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
    }
}

@Composable
private fun ColumnScope.Controls(editor: Editor, onAdd: (Int?) -> Unit, onPanel: (PanelType) -> Unit) {
    val project = editor.timeline
    val clip = editor.clip
    val tracks = project.tracks.sortedWith(compareBy<Track> { it.audio }.thenByDescending { it.id })
    Column(Modifier.weight(1f).background(Panel).fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton({ onAdd(clip?.track) }) { Icon(Icons.Rounded.AddCircle, "Add media", tint = Rose) }
            Text(clip?.source?.name.orEmpty(), Modifier.weight(1f), maxLines = 1,
                overflow = TextOverflow.Ellipsis, color = Soft, fontSize = 13.sp)
            TextButton({ editor.edit { copy(vertical = !vertical) } }) {
                Text(if (project.vertical) "9:16" else "16:9")
                Icon(Icons.Rounded.CropRotate, "Change aspect ratio", Modifier.size(17.dp))
            }
            var menu by remember { mutableStateOf(false) }
            Box {
                IconButton({ menu = true }) { Icon(Icons.AutoMirrored.Rounded.PlaylistAdd, "Add track", tint = Lilac) }
                DropdownMenu(menu, { menu = false }) {
                    for (audio in listOf(false, true)) DropdownMenuItem(
                        { Text(if (audio) "Add audio track" else "Add video track") },
                        { menu = false; editor.edit { addTrack(audio) } })
                }
            }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 8.dp)) {
            for (t in tracks) key(t.id) { Lane(editor, t, onAdd) }
        }
        Row(Modifier.padding(horizontal = 8.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text("Seek", color = Soft, fontSize = 12.sp, modifier = Modifier.width(46.dp))
            Slider(editor.frame.toFloat(), { editor.seek(it.roundToInt()) },
                valueRange = 0f..(project.duration - 1).coerceAtLeast(1).toFloat())
        }
    }
    if (clip != null) {
        Row(Modifier.fillMaxWidth().background(Raised).horizontalScroll(rememberScrollState())
            .padding(vertical = 4.dp, horizontal = 6.dp)) {
            Tool("Split", Icons.Rounded.ContentCut) { editor.split() }
            Tool("Trim", Icons.Rounded.Crop) { onPanel(PanelType.TRIM) }
            Tool("Graphics", Icons.Rounded.TextFields) { onPanel(PanelType.GRAPHICS) }
            Tool("Captions", Icons.Rounded.ClosedCaption) { onPanel(PanelType.CAPTIONS) }
            if (!clip.audioOnly && clip.source.kind == Kind.VIDEO) {
                Tool("Speed", Icons.Rounded.Speed) { onPanel(PanelType.SPEED) }
            }
            Tool("Markers", Icons.Rounded.Flag) { onPanel(PanelType.MARKERS) }
            Tool("Titles", Icons.Rounded.Title) { onPanel(PanelType.TITLES) }
            Tool("Layers", Icons.Rounded.Layers) { onPanel(PanelType.LAYERS) }
            Tool("Move", Icons.Rounded.OpenWith) { onPanel(PanelType.MOVE) }
            if (!clip.audioOnly) Tool("Color", Icons.Rounded.Palette) { onPanel(PanelType.COLOR) }
            if (!clip.audioOnly) Tool("Frame", Icons.Rounded.AspectRatio) { onPanel(PanelType.FRAME) }
            if (editor.timeline.clips.any { it.hasAudio }) {
                Tool("Mixer", Icons.Rounded.Tune) { onPanel(PanelType.MIXER) }
            }
            if (clip.hasAudio) Tool("Audio", Icons.AutoMirrored.Rounded.VolumeUp) { onPanel(PanelType.AUDIO) }
            Tool("Delete", Icons.Rounded.DeleteOutline) { editor.edit { delete(clip.id) } }
        }
    }
}

@Composable
private fun Tool(name: String, icon: ImageVector, onClick: () -> Unit) {
    Column(Modifier.width(66.dp).clickable(onClick = onClick).padding(vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, null, Modifier.size(22.dp))
        Text(name, fontSize = 12.sp, color = Color.White)
    }
}

private fun volumeY(level: Int) = 41.dp - 21.dp * (level.toFloat() / Sound.MAX_VOLUME)

@Composable
private fun Lane(editor: Editor, track: Track, add: (Int?) -> Unit) {
    val timeline = editor.timeline
    val name = timeline.label(track)
    val clips = remember(timeline, track) { timeline.onTrack(track.id) }
    var pressed by remember(timeline, track.id) { mutableStateOf<Clip?>(null) }
    var adjusting by remember(timeline, track.id) { mutableStateOf<Clip?>(null) }
    fun commitVolume(clip: Clip) {
        editor.edit(clip.id) { replace(clip) }
    }
    val inactive = if (track.audio) track.muted else track.hidden
    val color = if (inactive) Soft else if (track.audio) Mint else Lilac
    Row(Modifier.fillMaxWidth().height(50.dp), verticalAlignment = Alignment.CenterVertically) {
        var menu by remember { mutableStateOf(false) }
        Box(Modifier.width(46.dp)) {
            Column(Modifier.fillMaxSize().clickable { menu = true }, horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center) {
                Text(name, color = color, fontSize = 12.sp)
                Icon(when {
                    track.audio && track.muted -> Icons.AutoMirrored.Rounded.VolumeOff
                    track.audio -> Icons.AutoMirrored.Rounded.VolumeUp
                    track.hidden -> Icons.Rounded.VisibilityOff
                    else -> Icons.Rounded.Visibility
                }, "Options for $name", Modifier.size(15.dp), tint = color)
            }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem({ Text("Add media to $name") }, { menu = false; add(track.id) })
                if (!track.audio) DropdownMenuItem({ Text(if (track.hidden) "Show track" else "Hide picture") },
                    { menu = false; editor.edit { update(track.copy(hidden = !track.hidden)) } })
                DropdownMenuItem({ Text(if (track.muted) "Unmute track" else "Mute track") },
                    { menu = false; editor.edit { update(track.copy(muted = !track.muted)) } })
                for (c in clips) DropdownMenuItem({ Text("${timecode(c.start)}  ${c.source.name}") },
                    { menu = false; editor.seek(c.start, c.id) })
            }
        }
        BoxWithConstraints(Modifier.weight(1f).height(46.dp).background(Ink, RoundedCornerShape(7.dp))
            .pointerInput(timeline) {
                fun frameAt(x: Float) = (x / size.width * timeline.duration).toInt()
                    .coerceIn(0, maxOf(0, timeline.duration - 1))
                detectTapGestures(onLongPress = {
                    val frame = frameAt(it.x)
                    clips.lastOrNull { c -> c.contains(frame) }?.let { hit ->
                        editor.seek(frame, hit.id)
                        pressed = hit
                    }
                }) {
                    val frame = frameAt(it.x)
                    val hit = clips.lastOrNull { c -> c.contains(frame) }
                    if (clips.isEmpty()) add(track.id) else editor.seek(frame, hit?.id ?: editor.selected)
                }
            }.pointerInput(timeline) {
                var origin = Offset.Zero
                var target: Clip? = null
                detectDragGestures(
                    orientationLock = null,
                    shouldAwaitTouchSlop = { true },
                    onDragStart = { down, trigger, _ ->
                        origin = down.position
                        val delta = trigger.position - origin
                        val frame = (origin.x / size.width * timeline.duration).toInt()
                        target = if (track.audio && abs(delta.y) > abs(delta.x)) {
                            clips.lastOrNull { it.contains(frame) }?.takeIf {
                                abs(origin.y - volumeY(it.sound.volume).toPx()) <= 14.dp.toPx()
                            }
                        } else null
                    },
                    onDragCancel = { adjusting = null },
                    onDragEnd = {
                        adjusting?.let { commitVolume(it) }
                        adjusting = null
                    }
                ) { change, _ ->
                    change.consume()
                    val clip = target
                    if (clip != null) {
                        val level = clip.sound.draggedVolume((change.position.y - origin.y) / density)
                        adjusting = clip.copy(sound = clip.sound.copy(volume = level))
                    } else editor.seek((change.position.x / size.width * timeline.duration).toInt())
                }
            }) {
            val unit = maxWidth / timeline.duration
            if (clips.isEmpty()) Text("+  $name", Modifier.align(Alignment.Center), color = Soft, fontSize = 12.sp)
            for (c in clips) {
                val selected = c.id == editor.selected
                val shape = RoundedCornerShape(6.dp)
                Box(Modifier.offset(x = unit * c.start).width(maxOf(1.dp, unit * c.frames))
                    .fillMaxHeight().padding(horizontal = 1.dp).clip(shape)
                    .background(color.copy(alpha = if (inactive) .20f else .68f))
                    .then(if (selected) Modifier.border(2.dp, Rose, shape) else Modifier)) {
                    if (unit * c.frames > 25.dp) Text(c.source.name,
                        Modifier.align(if (track.audio) Alignment.TopStart else Alignment.CenterStart)
                        .padding(horizontal = 7.dp), maxLines = 1, overflow = TextOverflow.Ellipsis,
                        color = if (inactive) Soft else Ink, fontSize = 12.sp, fontWeight = FontWeight.Bold,
                        lineHeight = if (track.audio) 19.sp else androidx.compose.ui.unit.TextUnit.Unspecified)
                    if (track.audio) {
                        val active = adjusting?.takeIf { it.id == c.id }
                        val level = (active ?: c).sound.volume
                        Box(Modifier.fillMaxSize().semantics {
                            contentDescription = "Volume of ${c.source.name}"
                            stateDescription = "$level%"
                            progressBarRangeInfo = ProgressBarRangeInfo(
                                level.toFloat(), 0f..Sound.MAX_VOLUME.toFloat(), Sound.MAX_VOLUME - 1
                            )
                            setProgress { value ->
                                val volume = value.roundToInt().coerceIn(0, Sound.MAX_VOLUME)
                                commitVolume(c.copy(sound = c.sound.copy(volume = volume)))
                                true
                            }
                        }) {
                            Box(Modifier.offset(y = volumeY(level) - 1.dp).fillMaxWidth().height(2.dp)
                                .padding(horizontal = 4.dp)
                                .background(if (active != null || inactive) Color.White else Ink, RoundedCornerShape(1.dp)))
                        }
                    }
                }
            }
            adjusting?.let {
                Text("${it.sound.volume}%", Modifier.align(Alignment.TopCenter).background(Ink, RoundedCornerShape(6.dp))
                    .padding(horizontal = 7.dp), color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
            if (timeline.markers.isNotEmpty()) Canvas(Modifier.matchParentSize()) {
                for (frame in timeline.markers) {
                    if (frame >= timeline.duration) break
                    val x = frame.toFloat() * size.width / timeline.duration
                    drawLine(Rose, androidx.compose.ui.geometry.Offset(x, 0f),
                        androidx.compose.ui.geometry.Offset(x, size.height), 1.dp.toPx())
                    drawCircle(Rose, 3.dp.toPx(), androidx.compose.ui.geometry.Offset(x, 3.dp.toPx()))
                }
            }
            Box(Modifier.offset(x = unit * editor.frame).width(2.dp).fillMaxHeight().background(Color.White)) {
                pressed?.let { clip -> ClipMenu(editor, clip, clips) { pressed = null } }
            }
        }
    }
}

@Composable
private fun ClipMenu(editor: Editor, clip: Clip, lane: List<Clip>, dismiss: () -> Unit) {
    val timeline = editor.timeline
    var transitions by remember { mutableStateOf(false) }
    val target = clip.takeIf { timeline.joinLimit(it) >= 2 }
        ?: lane.getOrNull(lane.indexOf(clip) + 1)?.takeIf { timeline.joinLimit(it) >= 2 }
    DropdownMenu(true, dismiss) {
        if (transitions && target != null) {
            val frames = target.incoming?.frames ?: minOf(15, timeline.joinLimit(target))
            val styles = if (clip.audioOnly) Join.audio else Join.picture
            for ((style, name) in styles) {
                DropdownMenuItem({ Text(name) }, {
                    dismiss()
                    editor.edit(target.id, target.start + target.overlap - frames + frames / 2) {
                        transition(target, Join(style, frames))
                    }
                })
            }
            if (target.incoming != null) DropdownMenuItem({ Text("Remove transition") }, {
                dismiss()
                editor.edit(target.id, target.start + target.overlap) { transition(target, null) }
            })
        } else {
            if (timeline.canSplit(clip, editor.frame)) DropdownMenuItem({ Text("Split track here") },
                { dismiss(); editor.split() }, leadingIcon = { Icon(Icons.Rounded.ContentCut, null) })
            if (!clip.audioOnly && clip.hasAudio) DropdownMenuItem({ Text("Extract audio to audio track") },
                { dismiss(); editor.extractAudio(clip) }, leadingIcon = { Icon(Icons.Rounded.GraphicEq, null) })
            if (target != null) DropdownMenuItem({
                Text(when {
                    target.incoming != null -> "Change transition"
                    target != clip -> "Transition to next clip"
                    else -> "Add transition"
                })
            }, { transitions = true }, leadingIcon = { Icon(Icons.Rounded.FilterFrames, null) },
                trailingIcon = { Icon(Icons.Rounded.ChevronRight, null) })
            DropdownMenuItem({ Text("Delete clip") }, { dismiss(); editor.edit { delete(clip.id) } },
                leadingIcon = { Icon(Icons.Rounded.DeleteOutline, null) })
        }
    }
}

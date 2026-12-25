// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.os.Bundle
import androidx.compose.ui.draw.rotate
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.HelpOutline
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.delay

val Ink = Color(0xff131019)
val Panel = Color(0xff221c2b)
val Lilac = Color(0xffbaa8ed)
val Mint = Color(0xff82cfb3)
val Rose = Color(0xfffabbd2)
val Soft = Color(0xffc2b8cf)
val Raised = Color(0xff362e44)

internal val CutkindColors = darkColorScheme(
    primary = Rose, onPrimary = Ink, secondary = Mint, surface = Panel,
    surfaceContainerHigh = Panel, background = Ink, onSurface = Color.White,
    onSurfaceVariant = Soft, outline = Raised
)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = androidx.activity.SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = androidx.activity.SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        )
        setContent {
            MaterialTheme(colorScheme = CutkindColors) {
                Surface(Modifier.fillMaxSize(), color = Ink) {
                    Cutkind(viewModel())
                }
            }
        }
    }
}

enum class PanelType { MIXER, COLOR, GRAPHICS, SPEED, MARKERS, TITLES, LAYERS, CAPTIONS, ADD, NEW, OPEN, EXPORT, TRIM, MOVE, FRAME, AUDIO, HELP }

@Composable
fun Action(label: String, icon: ImageVector, primary: Boolean = false, onClick: () -> Unit) {
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 52.dp),
        colors = ButtonDefaults.buttonColors(containerColor = if (primary) Rose else Raised,
            contentColor = if (primary) Ink else Color.White)) {
        Icon(icon, null, Modifier.size(21.dp))
        Spacer(Modifier.width(10.dp))
        Text(label, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
internal fun Cutkind(editor: Editor) {
    var sheet by rememberSaveable { mutableStateOf<PanelType?>(null) }
    val export by ExportService.status.collectAsStateWithLifecycle()
    val photos = rememberLauncherForActivityResult(PickMultipleVisualMedia()) {
        if (it.isNotEmpty()) editor.add(it)
    }
    val files = rememberLauncherForActivityResult(OpenMultipleDocuments()) {
        if (it.isNotEmpty()) editor.add(it)
    }
    val open = rememberLauncherForActivityResult(OpenDocument()) { it?.let(editor::open) }
    val save = rememberLauncherForActivityResult(CreateDocument("application/octet-stream")) { it?.let(editor::pack) }
    val movie = rememberLauncherForActivityResult(CreateDocument("video/mp4")) { it?.let(editor::export) }
    val choosePhotos = {
        sheet = null
        photos.launch(PickVisualMediaRequest(PickVisualMedia.ImageAndVideo))
    }
    val browse = {
        sheet = null
        files.launch(arrayOf("video/*", "audio/*", "image/*"))
    }
    val openProject = {
        sheet = null
        open.launch(arrayOf("*/*"))
    }
    fun present(type: PanelType) {
        editor.player?.pause()
        sheet = type
    }
    val host = remember { SnackbarHostState() }
    LaunchedEffect(export) {
        if (export.savedMovie == null && export.message.isNotEmpty()) {
            editor.message = export.message
            ExportService.status.compareAndSet(export, ExportState())
        }
    }
    LaunchedEffect(editor.message) {
        editor.message?.let {
            host.showSnackbar(it)
            editor.message = null
        }
    }

    Box(Modifier.fillMaxSize().safeDrawingPadding()) {
        val empty = editor.timeline.clips.isEmpty()
        when {
            editor.busy != null && empty -> Unit
            editor.recoveryFailed -> Column(Modifier.align(Alignment.Center).padding(28.dp)) {
                Text("Can’t open your draft", fontSize = 24.sp, fontWeight = FontWeight.Bold)
                Text("Your draft is unchanged. Reopen Cutkind to retry.", color = Soft)
                Spacer(Modifier.height(24.dp))
                Action("Start a new edit", Icons.Rounded.Add) { present(PanelType.NEW) }
                TextButton({ present(PanelType.HELP) }) { Text("Cutkind Help") }
            }
            empty -> Welcome(choosePhotos, browse, openProject, { editor.importTrack = null; editor.add() },
                { present(PanelType.HELP) },
                if (editor.canUndo) ({ editor.history(false) }) else null,
                if (editor.canRedo) ({ editor.history(true) }) else null)
            else -> Workspace(editor,
                onAdd = { editor.importTrack = it; present(PanelType.ADD) },
                onSave = { editor.player?.pause(); save.launch("Edit.cutkindandroid") },
                onPanel = ::present)
        }
        sheet?.let { active ->
            val close = { sheet = null }
            when (active) {
                PanelType.HELP -> HelpGuide(close)
                PanelType.SPEED -> editor.clip?.let { SpeedPanel(editor, it, close) }
                PanelType.MARKERS -> MarkerPanel(editor, close)
                PanelType.TITLES -> TitlePanel(editor, close)
                PanelType.LAYERS -> LayerPanel(editor, close)
                PanelType.GRAPHICS -> GraphicsPanel(editor.timeline, editor.frame, editor.safeMargins,
                    { editor.safeMargins = it }, close) { graphics, at ->
                    editor.edit(at = at) { copy(graphics = graphics) }
                    close()
                }
                PanelType.MIXER -> MixerPanel(editor, close)
                PanelType.CAPTIONS -> CaptionPanel(editor.timeline, editor.frame, close) { track, at ->
                    editor.edit(at = at) { copy(captions = track) }
                    close()
                }
                PanelType.ADD -> Sheet("Add media", close) {
                    Action("Add from Photos", Icons.Rounded.PhotoLibrary, true, choosePhotos)
                    Action("Browse Files", Icons.Rounded.FolderOpen, onClick = browse)
                }
                PanelType.NEW, PanelType.OPEN -> {
                    val new = active == PanelType.NEW
                    Sheet(if (new) "Start a new edit?" else "Open a project?", close) {
                        Text("This replaces your local draft. Save a project first to keep a copy.", color = Soft)
                        Action("Save current project", Icons.Rounded.Save, true) {
                            close()
                            save.launch("Edit.cutkindandroid")
                        }
                        TextButton(onClick = { if (new) { close(); editor.open(null) } else openProject() }) {
                            Text(if (new) "Discard draft and start over" else "Choose project to open")
                        }
                    }
                }
                PanelType.EXPORT -> ExportPanel(editor.timeline, close) { edge, library ->
                    close()
                    editor.exportEdge = edge
                    if (library) editor.export(null) else movie.launch("Cutkind.mp4")
                }
                PanelType.COLOR -> editor.clip?.let { GradePanel(editor, it, close) }
                else -> editor.clip?.let { Inspector(editor, it, active, close) }
            }
        }
        SnackbarHost(host, Modifier.align(Alignment.BottomCenter))
        export.savedMovie?.let { movieUri ->
            ExportShareSheet(movieUri, export.message) {
                ExportService.status.compareAndSet(export, ExportState())
            }
        }
        if (export.running) {
            val context = androidx.compose.ui.platform.LocalContext.current
            AlertDialog(onDismissRequest = {}, title = { Text("Exporting MP4") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (export.progress < 0) LinearProgressIndicator()
                        else LinearProgressIndicator(progress = { export.progress / 100f })
                        Text(if (export.progress < 0) "Preparing movie…" else "${export.progress}%")
                        Text("You can switch apps while this runs.", color = Soft)
                    }
                },
                confirmButton = { TextButton(onClick = { ExportService.cancel(context) }) { Text("Cancel export") } })
        }
        if (editor.busy != null) {
            Box(Modifier.fillMaxSize().clickable(interactionSource = null, indication = null) {})
            var show by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) { delay(160); show = true }
            if (show) Box(Modifier.fillMaxSize().background(Ink.copy(alpha = 0.85f)), Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    CircularProgressIndicator()
                    Spacer(Modifier.height(14.dp))
                    Text(editor.busy.orEmpty())
                }
            }
        }
    }
}

@Composable
fun Brand() {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Image(painterResource(R.drawable.cutkind), null, Modifier.size(36.dp).clip(RoundedCornerShape(10.dp)))
        Text("Cutkind", fontWeight = FontWeight.Bold, fontSize = 21.sp, letterSpacing = (-0.6).sp)
    }
}

@Composable
private fun Welcome(photos: () -> Unit, files: () -> Unit, open: () -> Unit, sample: () -> Unit,
                    help: () -> Unit, undo: (() -> Unit)?, redo: (() -> Unit)?) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val tall = maxHeight >= 600.dp
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).heightIn(min = maxHeight)
            .padding(horizontal = 24.dp, vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center) {
            Brand()
            Spacer(Modifier.height(if (tall) 40.dp else 18.dp))
            if (tall) WelcomeArt()
            Spacer(Modifier.height(18.dp))
            Text("Start an edit", fontSize = 34.sp, fontWeight = FontWeight.Bold, letterSpacing = (-1).sp)
            Spacer(Modifier.height(6.dp))
            Text("Choose videos, photos or audio.", color = Soft)
            Spacer(Modifier.height(28.dp))
            Column(Modifier.widthIn(max = 368.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Action("Add from Photos", Icons.Rounded.PhotoLibrary, true, photos)
                Action("Browse Files", Icons.Rounded.FolderOpen, onClick = files)
                Action("Open Project", Icons.Rounded.Folder, onClick = open)
            }
            Spacer(Modifier.height(10.dp))
            TextButton(onClick = sample) {
                Icon(Icons.Rounded.PlayCircle, null)
                Spacer(Modifier.width(8.dp))
                Text("Try a sample edit")
            }
            TextButton(onClick = help) {
                Icon(Icons.AutoMirrored.Rounded.HelpOutline, null)
                Spacer(Modifier.width(8.dp))
                Text("Cutkind Help")
            }
            Row {
                undo?.let { TextButton(it) { Text("Undo") } }
                redo?.let { TextButton(it) { Text("Redo") } }
            }
            Spacer(Modifier.height(20.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Lock, null, Modifier.size(15.dp), tint = Mint)
                Spacer(Modifier.width(6.dp))
                Text("Draft autosaves on this device", color = Soft, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun WelcomeArt() {
    Box(Modifier.size(232.dp, 162.dp), contentAlignment = Alignment.Center) {
        for (i in 0..1) {
            Canvas(Modifier.offset(if (i == 0) (-37).dp else 37.dp)
                .rotate(if (i == 0) -11f else 10f)
                .size(106.dp, 144.dp).clip(RoundedCornerShape(16.dp))) {
                val w = size.width
                val h = size.height
                val dusk = i == 1
                drawRect(androidx.compose.ui.graphics.Brush.verticalGradient(
                    if (dusk) listOf(Color(0xff8062aa), Rose, Color(0xfff99362))
                    else listOf(Color(0xff36417a), Mint)))
                drawCircle(if (dusk) Color(0xffffedc9) else Color.White, w * 0.17f,
                    androidx.compose.ui.geometry.Offset(w * 0.53f, h * 0.36f))
                for (j in 0..3) {
                    drawCircle(if (dusk) Color(0xff562d59) else Color(0xff142544), w * 1.12f,
                        androidx.compose.ui.geometry.Offset(if ((j + i) % 2 == 0) 0f else w, h * (1.28f + j * .08f)),
                        alpha = 0.45f + 0.15f * j)
                }
            }
        }
    }
}

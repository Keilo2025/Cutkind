// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.content.res.AssetManager
import android.graphics.BitmapFactory
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
internal data class HelpTopic(
    val id: String, val title: String, val caption: String,
    private val image: Map<String, String>, private val steps: List<Map<String, String>>
) {
    private fun local(value: Map<String, String>) = value["android"] ?: value["mobile"] ?: value["all"]
    val screenshot get() = local(image) + ".png"
    val instructions get() = steps.mapNotNull(::local)
    fun matches(query: String) = (listOf(title, caption) + instructions).any { it.contains(query.trim(), true) }

    companion object {
        private val format = Json { ignoreUnknownKeys = true }
        fun read(assets: AssetManager): List<HelpTopic> =
            assets.open("guide.json").bufferedReader().use {
                format.decodeFromString(it.readText())
            }
    }
}

@Composable
internal fun HelpGuide(close: () -> Unit) {
    val assets = LocalContext.current.assets
    val topics = remember(assets) { runCatching { HelpTopic.read(assets) }.getOrDefault(emptyList()) }
    var query by rememberSaveable { mutableStateOf("") }
    var selection by rememberSaveable { mutableStateOf<String?>(null) }
    var enlarged by rememberSaveable { mutableStateOf(false) }
    val topic = topics.find { it.id == selection }
    val list = rememberLazyListState()
    LaunchedEffect(query) { list.scrollToItem(0) }
    fun back() {
        when {
            enlarged -> enlarged = false
            selection != null -> selection = null
            else -> close()
        }
    }
    Dialog(onDismissRequest = ::back, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.widthIn(max = 720.dp).fillMaxSize(), color = Ink) {
            Column(Modifier.safeDrawingPadding().imePadding().padding(horizontal = 16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (topic != null) IconButton(::back) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, if (enlarged) "Back to steps" else "All topics")
                    }
                    Text(if (enlarged) "Screenshot" else "Cutkind Help", Modifier.weight(1f),
                        style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    TextButton(close) { Text("Done") }
                }
                if (topic == null) {
                    OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), singleLine = true,
                        label = { Text("Search topics and steps") },
                        leadingIcon = { Icon(Icons.Rounded.Search, null) },
                        trailingIcon = {
                            if (query.isNotEmpty()) IconButton({ query = "" }) { Icon(Icons.Rounded.Close, "Clear") }
                        })
                    val results = topics.filter { it.matches(query) }
                    if (results.isEmpty()) Text(if (topics.isEmpty()) "Guide unavailable" else "No matching topics",
                        Modifier.padding(vertical = 24.dp), color = Soft)
                    LazyColumn(state = list, contentPadding = PaddingValues(vertical = 12.dp)) {
                        items(results, key = { it.id }) { item ->
                            ListItem(headlineContent = { Text(item.title) },
                                modifier = Modifier.clickable { selection = item.id },
                                trailingContent = { Icon(Icons.Rounded.ChevronRight, null, tint = Rose) })
                            HorizontalDivider(color = Ink)
                        }
                    }
                } else {
                    val shot by produceState<ImageBitmap?>(null, topic) {
                        value = withContext(Dispatchers.IO) {
                            try {
                                assets.open(topic.screenshot).use { BitmapFactory.decodeStream(it)?.asImageBitmap() }
                            } catch (_: java.io.IOException) {
                                null // The instructions remain available if an asset is unreadable.
                            }
                        }
                    }
                    val scroll = rememberScrollState()
                    if (enlarged) {
                        BoxWithConstraints(Modifier.fillMaxSize()) {
                            val width = maxWidth
                            Box(Modifier.horizontalScroll(rememberScrollState()).verticalScroll(rememberScrollState())) {
                                shot?.let { Image(it, topic.caption, Modifier.width(width * 2)) }
                            }
                        }
                    } else {
                        Column(Modifier.verticalScroll(scroll).padding(vertical = 16.dp),
                            verticalArrangement = Arrangement.spacedBy(18.dp)) {
                            Text(topic.title, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall,
                                fontWeight = FontWeight.Bold)
                            topic.instructions.forEachIndexed { index, step ->
                                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    Text((index + 1).toString(), color = Rose, fontWeight = FontWeight.Bold)
                                    Text(step)
                                }
                            }
                            HorizontalDivider()
                            Text(topic.caption, color = Soft)
                            shot?.let {
                                Column(Modifier.fillMaxWidth().clickable { enlarged = true },
                                    horizontalAlignment = Alignment.CenterHorizontally) {
                                    Image(it, null, Modifier.heightIn(max = 350.dp))
                                    Text("Enlarge screenshot", Modifier.padding(16.dp), color = Rose)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

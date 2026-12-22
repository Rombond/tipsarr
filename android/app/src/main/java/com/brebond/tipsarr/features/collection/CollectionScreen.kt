package com.brebond.tipsarr.features.collection

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.R
import com.brebond.tipsarr.core.api.ApiError
import com.brebond.tipsarr.core.api.CollectionDetail
import com.brebond.tipsarr.core.api.MediaItem
import com.brebond.tipsarr.core.api.available
import com.brebond.tipsarr.core.api.missing
import com.brebond.tipsarr.core.api.requested
import com.brebond.tipsarr.core.images.RemoteImage
import com.brebond.tipsarr.core.images.TmdbSize
import com.brebond.tipsarr.core.live.LocalLive
import com.brebond.tipsarr.core.support.plural
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.ui.MediaPoster
import com.brebond.tipsarr.ui.OfflineState
import com.brebond.tipsarr.ui.StateView
import com.brebond.tipsarr.ui.TopBarScaffold
import com.brebond.tipsarr.ui.TipsarrButton
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** A movie collection (saga): its backdrop, the films it holds and what can still be requested. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CollectionScreen(model: CollectionModel, onBack: () -> Unit, onOpenItem: (MediaItem) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    var sheetOpen by remember { mutableStateOf(false) }
    LaunchedEffect(model) { model.load() }
    // A whole saga fires a burst of live events (one per part requested or approved): reload once, after they settle.
    val tick = LocalLive.current?.requestsTick ?: 0
    var seen by remember { mutableStateOf(tick) }
    LaunchedEffect(tick) {
        if (tick == seen) return@LaunchedEffect
        seen = tick
        delay(400)
        model.load()
    }

    TopBarScaffold(model.collection?.name ?: model.route.name.ifEmpty { stringResource(R.string.collection_fallback) }, onBack) {
        val collection = model.collection
        val error = model.error
        when {
            collection != null -> PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = { scope.launch { refreshing = true; model.load(); refreshing = false } },
                modifier = Modifier.fillMaxSize(),
            ) {
                Column(
                    Modifier.fillMaxSize().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(Tokens.Spacing.lg),
                    verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.xl),
                ) {
                    CollectionBackdrop(collection.backdropPath)
                    collection.overview?.takeIf { it.isNotEmpty() }?.let {
                        Text(it, fontSize = Tokens.FontSize.callout, lineHeight = Tokens.FontSize.callout * 1.4f, color = Tokens.palette.fg)
                    }
                    MoviesSection(model, collection, onOpenItem) { sheetOpen = true }
                }
            }
            error != null -> if (error == ApiError.Unreachable) OfflineState({ scope.launch { model.load() } })
            else StateView(Icons.Outlined.WarningAmber, error.message(context), actionTitle = stringResource(R.string.common_retry), onAction = { scope.launch { model.load() } })
            else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        }
    }

    if (sheetOpen) model.collection?.let { collection ->
        CollectionRequestSheet(model, collection.name, collection.missing(), onDismiss = { sheetOpen = false })
    }
}

@Composable
private fun CollectionBackdrop(path: String?) {
    Box(Modifier.fillMaxWidth().height(180.dp).clip(RoundedCornerShape(Tokens.Radius.lg)).background(Tokens.palette.muted)) {
        RemoteImage(path, TmdbSize.W780, Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.55f to Color.Transparent, 1f to Tokens.palette.bg)))
    }
}

@Composable
private fun MoviesSection(model: CollectionModel, collection: CollectionDetail, onOpenItem: (MediaItem) -> Unit, onRequestMissing: () -> Unit) {
    val context = LocalContext.current
    val missing = collection.missing()
    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.lg)) {
        Row(horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.collection_movies), fontSize = Tokens.FontSize.title3, fontWeight = FontWeight.Bold, color = Tokens.palette.fg, modifier = Modifier.semantics { heading() })
                Text(
                    listOf(
                        context.plural("collection_count_available", collection.available().size),
                        context.plural("collection_count_requested", collection.requested().size),
                        context.plural("collection_count_missing", missing.size),
                    ).joinToString(" · "),
                    fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg,
                )
            }
            if (model.mayRequest && missing.isNotEmpty()) {
                TipsarrButton(stringResource(R.string.collection_request_missing, missing.size), onRequestMissing, compact = true) {
                    Icon(Icons.Outlined.Add, null, Modifier.size(18.dp))
                }
            }
        }
        PosterGrid(collection.parts, onOpenItem)
    }
}

/** A non-lazy adaptive grid (the screen scrolls as a whole): as many 104 dp+ columns as fit. */
@Composable
private fun PosterGrid(items: List<MediaItem>, onOpenItem: (MediaItem) -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val gap = Tokens.Spacing.md
        val columns = maxOf(1, ((maxWidth + gap) / (104.dp + gap)).toInt())
        Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.lg)) {
            items.chunked(columns).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
                    // The weight must sit on the Row's direct child: MediaPoster's own root is a Box.
                    row.forEach { item -> Box(Modifier.weight(1f)) { MediaPoster(item, { onOpenItem(item) }) } }
                    repeat(columns - row.size) { Box(Modifier.weight(1f)) }
                }
            }
        }
    }
}
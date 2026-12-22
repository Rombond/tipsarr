package com.brebond.tipsarr.features.discover

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.outlined.Info
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.sp
import com.brebond.tipsarr.core.api.MediaType
import com.brebond.tipsarr.core.images.RemoteImage
import com.brebond.tipsarr.core.images.TmdbSize
import com.brebond.tipsarr.ui.StatusBadge
import com.brebond.tipsarr.ui.TipsarrButton
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.HourglassTop
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.R
import com.brebond.tipsarr.core.api.ApiError
import com.brebond.tipsarr.core.api.BoxOfficeChart
import com.brebond.tipsarr.core.api.MediaItem
import com.brebond.tipsarr.core.api.SuggestionRow
import com.brebond.tipsarr.core.live.LocalLive
import com.brebond.tipsarr.core.live.OnTick
import com.brebond.tipsarr.core.navigation.LocalDetailPane
import com.brebond.tipsarr.core.navigation.PaneScrollEffect
import com.brebond.tipsarr.core.navigation.PaneScrollMemory
import com.brebond.tipsarr.core.navigation.revealItem
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.features.detail.MediaRoute
import com.brebond.tipsarr.ui.Chip
import com.brebond.tipsarr.ui.MediaPoster
import com.brebond.tipsarr.ui.OfflineState
import com.brebond.tipsarr.ui.PosterSkeleton
import com.brebond.tipsarr.ui.SkeletonBlock
import com.brebond.tipsarr.ui.StateView
import kotlinx.coroutines.launch

private val GUTTER = Tokens.Spacing.lg

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DiscoverScreen(
    model: DiscoverModel, boxOffice: BoxOfficeModel, onOpenChart: (BoxOfficeChart) -> Unit, onOpenItem: (MediaItem) -> Unit,
    onOpenProfile: () -> Unit, onOpenSettings: () -> Unit, modifier: Modifier = Modifier,
) {
    var refreshing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val source = model.source(model.chip)
    val live = LocalLive.current
    OnTick(live?.suggestionsTick ?: 0) { if (model.chip == DiscoverChip.ForYou) model.home.refresh() }
    OnTick(live?.requestsTick ?: 0) { model.refreshCurrent() }
    PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = { scope.launch { refreshing = true; model.refreshCurrent(); if (model.chip == DiscoverChip.ForYou) boxOffice.refresh(); refreshing = false } },
        modifier = modifier.fillMaxSize(),
    ) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            // Landscape tablet: a hero over the "For you" rails. Tablets get bigger posters in the grids (more columns all the same).
            val wide = maxWidth >= 900.dp
            val poster = if (maxWidth >= 600.dp) 120.dp else 96.dp
            if (source == null) ForYou(model, boxOffice, onOpenChart, onOpenItem, onOpenProfile, onOpenSettings, wide)
            else Grid(model, model.list(source), onOpenItem, onOpenProfile, onOpenSettings, poster)
        }
    }
}

@Composable
private fun Header(model: DiscoverModel, onOpenProfile: () -> Unit, onOpenSettings: () -> Unit, gutter: Dp = GUTTER, hero: (@Composable () -> Unit)? = null) {
    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.md)) {
        Row(Modifier.fillMaxWidth().padding(start = gutter, end = gutter, top = Tokens.Spacing.sm), verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(R.string.m_tab_discover), fontSize = Tokens.FontSize.largeTitle, fontWeight = FontWeight.Bold,
                color = Tokens.palette.fg, modifier = Modifier.weight(1f).semantics { heading() },
            )
            // The buttons' own padding sits in the gutter, so the icons line up with the chips below. While a title
            // is open in the hybrid pane the list column is narrower, so they step aside.
            if (LocalDetailPane.current?.content == null) Row(Modifier.offset(x = Tokens.Spacing.sm)) {
                IconButton(onOpenProfile) { Icon(Icons.Outlined.AccountCircle, stringResource(R.string.m_tab_profile), tint = Tokens.palette.fg) }
                IconButton(onOpenSettings) { Icon(Icons.Outlined.Settings, stringResource(R.string.nav_settings), tint = Tokens.palette.fg) }
            }
        }
        hero?.invoke()
        LazyRow(horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm), contentPadding = PaddingValues(horizontal = gutter)) {
            items(DiscoverChip.entries) { item ->
                Chip(stringResource(item.title()), selected = model.chip == item, onClick = { model.chip = item })
            }
        }
    }
}

private fun DiscoverChip.title(): Int = when (this) {
    DiscoverChip.ForYou -> R.string.m_discover_chip_for_you
    DiscoverChip.Trending -> R.string.discover_trending
    DiscoverChip.Upcoming -> R.string.m_discover_chip_upcoming
    DiscoverChip.Movies -> R.string.m_discover_chip_movies
    DiscoverChip.Tv -> R.string.m_discover_chip_tv
}

/** "For you" chip: the suggestion rows (the server decides which rows, e.g. trending, because you watched). */
@Composable
private fun ForYou(
    model: DiscoverModel, boxOffice: BoxOfficeModel, onOpenChart: (BoxOfficeChart) -> Unit, onOpenItem: (MediaItem) -> Unit,
    onOpenProfile: () -> Unit, onOpenSettings: () -> Unit, wide: Boolean,
) {
    val home = model.home
    LaunchedEffect(home) { home.loadIfNeeded() }
    // The hero is the top trending title; the Trending rail is not repeated, it is a chip of its own.
    val trending = if (wide) model.list(MediaListModel.Source.Trending) else null
    if (trending != null) LaunchedEffect(trending) { trending.loadIfNeeded() }
    val pageState = rememberLazyListState()
    val pageMemory = remember { PaneScrollMemory() }
    val pane = LocalDetailPane.current
    // The hero is the page's own pick: it records the page, so no rail claims a reveal for it.
    val heroRoute = trending?.items?.firstOrNull()?.let { first -> MediaRoute(first.type, first.tmdbId, first.title) }
    // The page scrolls the least that shows the whole rail picked in: a rail reports the page item it sits at.
    pageMemory.showNested = { nested -> revealItem(pageState, nested.itemIndex) }
    PaneScrollEffect(pageState, { route -> if (route == heroRoute) 0 else null }, pageMemory)
    LazyColumn(Modifier.fillMaxSize(), state = pageState, contentPadding = PaddingValues(bottom = Tokens.Spacing.lg), verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.lg)) {
        item { Header(model, onOpenProfile, onOpenSettings, hero = trending?.items?.firstOrNull()?.let { first -> { Hero(first) { pane?.tapIn(pageMemory); onOpenItem(first) } } }) }
        when (val phase = home.phase) {
            // The box office does not wait for the suggestions (a new account has none yet).
            Phase.Idle, Phase.Loading -> {
                item { BoxOfficeRail(boxOffice, onOpenItem, onOpenChart, pageItem = 1, outer = pageMemory) }
                item { RailSkeleton() }
            }
            is Phase.Failed -> {
                item { BoxOfficeRail(boxOffice, onOpenItem, onOpenChart, pageItem = 1, outer = pageMemory) }
                item { ErrorBlock(phase.error) { home.refresh() } }
            }
            Phase.Loaded -> if (home.rows.isEmpty()) {
                item { BoxOfficeRail(boxOffice, onOpenItem, onOpenChart, pageItem = 1, outer = pageMemory) }
                item {
                    StateView(
                        if (home.generating) Icons.Outlined.HourglassTop else Icons.Outlined.AutoAwesome,
                        stringResource(if (home.generating) R.string.suggest_preparing else R.string.common_no_results),
                        Modifier.heightIn(min = 360.dp),
                    )
                }
            } else {
                // The box office sits right under the first suggestion row ("Recommended for you").
                itemsIndexed(home.rows, key = { _, row -> row.id }) { index, row ->
                    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.lg)) {
                        Rail(rowTitle(row), row.items, onOpenItem, pageItem = 1 + index, outer = pageMemory)
                        if (index == 0) BoxOfficeRail(boxOffice, onOpenItem, onOpenChart, pageItem = 1, outer = pageMemory)
                    }
                }
            }
        }
    }
}

/** Big banner of one title (landscape tablet "For you"): backdrop, title, short facts, overview and a button to its page. */
@Composable
private fun Hero(item: MediaItem, onOpen: () -> Unit) {
    Box(
        // At least 380 dp; large text makes it taller instead of cutting the title.
        Modifier.padding(horizontal = GUTTER).fillMaxWidth().heightIn(min = 380.dp).clip(RoundedCornerShape(Tokens.Radius.xl))
            .background(Tokens.palette.muted).clickable(onClick = onOpen),
    ) {
        RemoteImage(item.backdropPath ?: item.posterPath, TmdbSize.W1280, Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.1f), Color.Black.copy(alpha = 0.75f)))))
        Column(Modifier.align(Alignment.BottomStart).padding(Tokens.Spacing.x3xl), verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.md)) {
            Text(
                item.title, fontSize = 40.sp, lineHeight = 44.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.semantics { heading() },
            )
            Text(
                listOfNotNull(item.releaseYear, stringResource(if (item.type == MediaType.Tv) R.string.type_tv else R.string.type_movie)).joinToString(" · "),
                fontSize = Tokens.FontSize.subhead, fontWeight = FontWeight.Medium, color = Color.White.copy(alpha = 0.85f),
            )
            item.overview?.takeIf { it.isNotBlank() }?.let {
                Text(it, fontSize = Tokens.FontSize.body, color = Color.White.copy(alpha = 0.9f), maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 560.dp))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), verticalAlignment = Alignment.CenterVertically) {
                TipsarrButton(stringResource(R.string.media_view_details), onOpen) {
                    Icon(Icons.Outlined.Info, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(Tokens.Spacing.sm))
                }
                item.state?.let { StatusBadge(it) }
            }
        }
    }
}

/** The row's title in the app's language: the server sends English plus what the row is based on. */
@Composable
private fun rowTitle(row: SuggestionRow): String = when (row.variant) {
    "personal" -> stringResource(R.string.suggest_personal)
    "server" -> stringResource(R.string.suggest_server)
    "trending" -> stringResource(R.string.suggest_trending)
    "because" -> row.seed?.title?.let { stringResource(R.string.suggest_because, it) } ?: row.title
    else -> row.title
}

@Composable
private fun Rail(title: String, items: List<MediaItem>, onOpenItem: (MediaItem) -> Unit, pageItem: Int, outer: PaneScrollMemory?) {
    val railState = rememberLazyListState()
    val memory = remember { PaneScrollMemory() }
    // The page item this rail sits at: the page scrolls the least that shows the whole rail when a poster inside is
    // picked.
    memory.itemIndex = pageItem
    val pane = LocalDetailPane.current
    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.md)) {
        Text(
            title, fontSize = Tokens.FontSize.title3, fontWeight = FontWeight.SemiBold, color = Tokens.palette.fg,
            modifier = Modifier.padding(horizontal = GUTTER).semantics { heading() },
        )
        // The rail reveals the poster picked in it once the pane has narrowed the list beside it, and asks the page
        // around it to show the whole rail.
        PaneScrollEffect(railState, { route -> items.indexOfFirst { MediaRoute(it.type, it.tmdbId, it.title) == route }.takeIf { it >= 0 } }, memory, outer)
        LazyRow(state = railState, horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), contentPadding = PaddingValues(horizontal = GUTTER)) {
            items(items, key = { it.id }) { item -> MediaPoster(item, { pane?.tapIn(memory); onOpenItem(item) }, Modifier.width(120.dp)) }
        }
    }
}

@Composable
private fun RailSkeleton() {
    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.x2xl)) {
        repeat(2) {
            Column(Modifier.padding(horizontal = GUTTER), verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.md)) {
                SkeletonBlock(Modifier.width(180.dp), height = 22.dp)
                Row(horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md)) { repeat(3) { PosterSkeleton(Modifier.width(120.dp)) } }
            }
        }
    }
}

/** Grid chips (Trending, Upcoming, Movies, TV): adaptive grid with infinite scroll. */
@Composable
private fun Grid(model: DiscoverModel, list: MediaListModel, onOpenItem: (MediaItem) -> Unit, onOpenProfile: () -> Unit, onOpenSettings: () -> Unit, poster: Dp) {
    LaunchedEffect(list) { list.loadIfNeeded() }
    val gridState = rememberLazyGridState()
    val memory = remember { PaneScrollMemory() }
    val pane = LocalDetailPane.current
    // The grid reveals the poster picked in it once the pane has narrowed the list beside it. The header item comes
    // before the posters, so an item's index in the list is its index in the grid plus one.
    PaneScrollEffect(gridState, { route -> list.items.indexOfFirst { MediaRoute(it.type, it.tmdbId, it.title) == route }.takeIf { it >= 0 }?.plus(1) }, memory)
    LazyVerticalGrid(
        state = gridState,
        columns = GridCells.Adaptive(poster),
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = GUTTER, end = GUTTER, bottom = Tokens.Spacing.lg),
        verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.lg),
        horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) { Header(model, onOpenProfile, onOpenSettings, gutter = 0.dp) }
        when (val phase = list.phase) {
            Phase.Idle, Phase.Loading -> items(9) { PosterSkeleton() }
            is Phase.Failed -> item(span = { GridItemSpan(maxLineSpan) }) { ErrorBlock(phase.error) { list.refresh() } }
            Phase.Loaded -> {
                itemsIndexed(list.items, key = { _, item -> item.id }) { index, item ->
                    LaunchedEffect(index, list.items.size) { list.loadMore(index) }
                    MediaPoster(item, { pane?.tapIn(memory); onOpenItem(item) })
                }
                if (list.loadingMore) item(span = { GridItemSpan(maxLineSpan) }) {
                    Box(Modifier.fillMaxWidth().padding(Tokens.Spacing.lg), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                }
            }
        }
    }
}

/** Error view for a failed list: offline gets the offline wording, others the server message. */
@Composable
private fun ErrorBlock(error: ApiError, retry: suspend () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    Box(Modifier.fillMaxWidth().heightIn(min = 360.dp)) {
        if (error == ApiError.Unreachable) {
            OfflineState({ scope.launch { retry() } })
        } else {
            StateView(
                Icons.Outlined.WarningAmber, error.message(context),
                actionTitle = stringResource(R.string.common_retry), onAction = { scope.launch { retry() } },
            )
        }
    }
}

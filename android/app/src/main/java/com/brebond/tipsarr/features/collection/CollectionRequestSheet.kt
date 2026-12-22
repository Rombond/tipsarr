package com.brebond.tipsarr.features.collection

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.R
import com.brebond.tipsarr.core.api.ApiError
import com.brebond.tipsarr.core.api.CollectionSkip
import com.brebond.tipsarr.core.api.MediaItem
import com.brebond.tipsarr.core.api.MediaType
import com.brebond.tipsarr.core.api.isReleased
import com.brebond.tipsarr.core.images.RemoteImage
import com.brebond.tipsarr.core.images.TmdbSize
import com.brebond.tipsarr.core.support.LocalToast
import com.brebond.tipsarr.core.support.ToastKind
import com.brebond.tipsarr.core.support.plural
import com.brebond.tipsarr.core.support.quotaText
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.features.detail.OptionRow
import com.brebond.tipsarr.features.detail.formatBytes
import com.brebond.tipsarr.features.detail.profileLabel
import com.brebond.tipsarr.ui.Banner
import com.brebond.tipsarr.ui.BannerKind
import com.brebond.tipsarr.ui.ButtonKind
import com.brebond.tipsarr.ui.TipsarrButton
import com.brebond.tipsarr.ui.TipsarrSheet
import kotlinx.coroutines.launch
import java.time.LocalDate

/** "Request the missing movies" of a collection: tick the parts, pick a profile and a folder, then one request each. */
@Composable
fun CollectionRequestSheet(model: CollectionModel, name: String, parts: List<MediaItem>, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val toast = LocalToast.current
    val nothingText = stringResource(R.string.collection_toast_none)
    // The parts are snapshotted when the sheet opens: the collection reloads behind it and must not reset the form.
    val snapshot = remember { parts }
    val today = remember { LocalDate.now().toString() }
    // Released parts start ticked; the unreleased ones are asked for only when ticked.
    var picked by remember { mutableStateOf(snapshot.filter { isReleased(it.releaseDate, today) }.map { it.tmdbId }.toSet()) }
    var profileId by remember { mutableStateOf<Int?>(null) }
    var folder by remember { mutableStateOf<String?>(null) }
    var errorText by remember { mutableStateOf<String?>(null) }
    var skipped by remember { mutableStateOf<List<CollectionSkip>?>(null) }
    val busy = model.busy
    LaunchedEffect(Unit) { model.prepareRequest() }
    LaunchedEffect(model.options) {
        val options = model.options ?: return@LaunchedEffect
        if (profileId == null) profileId = options.qualityProfileId
        if (folder == null) folder = options.rootFolder.ifEmpty { options.rootFolders.firstOrNull()?.path }
    }

    fun submit() {
        // Never send an empty list: the server reads it as "every missing part".
        if (picked.isEmpty()) return
        errorText = null
        scope.launch {
            try {
                val options = model.options
                val result = model.submitRequest(
                    picked.sorted(),
                    options?.let { o -> profileId?.takeIf { p -> p != o.qualityProfileId } },
                    options?.let { o -> folder?.takeIf { f -> f != o.rootFolder && o.rootFolders.isNotEmpty() } },
                )
                if (result.requested.isNotEmpty()) toast?.show(context.plural("collection_toast_requested", result.requested.size))
                else toast?.show(nothingText, ToastKind.Error)
                // Best effort and off the result's path: the limit text above the skipped list must not be the pre-request one.
                scope.launch { model.refreshQuota() }
                model.load()
                if (result.skipped.isEmpty()) onDismiss() else skipped = result.skipped
            } catch (e: ApiError) {
                errorText = e.message(context)
            }
        }
    }

    TipsarrSheet(onDismiss, fullHeight = true) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = Tokens.Spacing.xl).padding(bottom = Tokens.Spacing.xl),
            verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.xl),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
                Text(stringResource(R.string.collection_dialog_title, name), fontSize = Tokens.FontSize.title3, fontWeight = FontWeight.Bold, color = Tokens.palette.fg)
                Text(stringResource(R.string.collection_dialog_desc), fontSize = Tokens.FontSize.subhead, color = Tokens.palette.mutedFg)
                model.quota?.of(MediaType.Movie)?.let { window ->
                    val text = quotaText(context, MediaType.Movie, window)
                    if (text.isNotEmpty()) Text(text, fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg)
                }
            }
            val skippedList = skipped
            if (skippedList == null) {
                val allSelected = snapshot.isNotEmpty() && picked.size == snapshot.size
                Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.md)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.collection_movies), fontSize = Tokens.FontSize.body, fontWeight = FontWeight.SemiBold, color = Tokens.palette.fg, modifier = Modifier.weight(1f))
                        TextButton({ picked = if (allSelected) emptySet() else snapshot.map { it.tmdbId }.toSet() }) {
                            Text(stringResource(if (allSelected) R.string.req_select_none else R.string.req_select_all))
                        }
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
                        snapshot.forEach { part ->
                            val isSelected = part.tmdbId in picked
                            val released = isReleased(part.releaseDate, today)
                            Row(
                                Modifier.fillMaxWidth().defaultMinSize(minHeight = Tokens.Size.touchTarget)
                                    .clip(RoundedCornerShape(Tokens.Radius.md)).background(Tokens.palette.muted)
                                    .clickable { picked = if (isSelected) picked - part.tmdbId else picked + part.tmdbId }
                                    .semantics { this.selected = isSelected }.padding(horizontal = Tokens.Spacing.md, vertical = Tokens.Spacing.sm),
                                horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(if (isSelected) Icons.Filled.CheckCircle else Icons.Outlined.Circle, null, tint = Tokens.palette.fg)
                                Box(Modifier.size(24.dp, 36.dp).clip(RoundedCornerShape(Tokens.Radius.sm)).background(Tokens.palette.border)) {
                                    RemoteImage(part.posterPath, TmdbSize.W92, Modifier.fillMaxSize())
                                }
                                Text(part.title, fontSize = Tokens.FontSize.body, fontWeight = FontWeight.Medium, color = Tokens.palette.fg, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                Text(
                                    if (released) part.releaseYear.orEmpty() else stringResource(R.string.collection_unreleased),
                                    fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg,
                                )
                            }
                        }
                    }
                }
                model.options?.let { options ->
                    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
                        OptionRow(Icons.Outlined.Tune, stringResource(R.string.req_quality_profile), options.profiles.firstOrNull { it.id == profileId }?.let { profileLabel(it) }.orEmpty(),
                            options.profiles.map { profileLabel(it) to { profileId = it.id } })
                        if (options.rootFolders.isNotEmpty()) {
                            OptionRow(Icons.Outlined.Storage, stringResource(R.string.req_root_folder), folder.orEmpty(),
                                options.rootFolders.map { "${it.path} · ${formatBytes(it.freeSpace)}" to { folder = it.path } })
                        }
                    }
                }
                errorText?.let { Banner(it, kind = BannerKind.Error) }
                Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
                    TipsarrButton(
                        if (busy) stringResource(R.string.media_requesting) else context.plural("collection_request_n", picked.size),
                        { submit() }, fullWidth = true, enabled = !busy && picked.isNotEmpty(),
                    )
                    TipsarrButton(stringResource(R.string.common_cancel), onDismiss, kind = ButtonKind.Ghost, fullWidth = true)
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.md)) {
                    Text(stringResource(R.string.collection_skipped_title), fontSize = Tokens.FontSize.title3, fontWeight = FontWeight.SemiBold, color = Tokens.palette.fg)
                    skippedList.forEach { skip ->
                        Column(
                            Modifier.fillMaxWidth().clip(RoundedCornerShape(Tokens.Radius.md)).background(Tokens.palette.muted).padding(Tokens.Spacing.md),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(skip.title.ifEmpty { skip.tmdbId.toString() }, fontSize = Tokens.FontSize.body, fontWeight = FontWeight.Medium, color = Tokens.palette.fg)
                            // The skip code goes through the app's error mapping; its message is the fallback.
                            Text(ApiError.Http(0, skip.code, skip.message).message(context), fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg)
                        }
                    }
                    TipsarrButton(stringResource(R.string.collection_close), onDismiss, fullWidth = true)
                }
            }
        }
    }
}
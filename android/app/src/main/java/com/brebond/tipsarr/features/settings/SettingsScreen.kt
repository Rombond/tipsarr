package com.brebond.tipsarr.features.settings

import com.brebond.tipsarr.core.push.LiveFollow
import androidx.compose.material.icons.outlined.Timelapse
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material.icons.outlined.Devices
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.brebond.tipsarr.core.api.Permission
import com.brebond.tipsarr.core.push.PushManager
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.R
import com.brebond.tipsarr.Screen
import com.brebond.tipsarr.core.api.ApiError
import com.brebond.tipsarr.core.api.Profile
import com.brebond.tipsarr.core.api.RatingSource
import com.brebond.tipsarr.core.api.TipsarrApi
import com.brebond.tipsarr.core.api.sessions
import com.brebond.tipsarr.core.api.updatePreferences
import com.brebond.tipsarr.core.auth.Account
import com.brebond.tipsarr.core.support.AppSettings
import com.brebond.tipsarr.core.support.AppTheme
import com.brebond.tipsarr.core.support.ColumnTier
import com.brebond.tipsarr.core.support.LocalToast
import com.brebond.tipsarr.core.support.ToastKind
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.ui.ProviderMark
import com.brebond.tipsarr.ui.TopBarScaffold
import kotlinx.coroutines.launch
import java.util.Locale

/** The country's flag as two regional-indicator symbols. */
internal fun flag(code: String): String = code.uppercase().map { String(Character.toChars(0x1F1E6 + (it - 'A'))) }.joinToString("")

/** Settings: account, language, region, score on posters, hidden titles, theme, devices, server, sign out. */
@Composable
fun SettingsScreen(
    account: Account,
    profile: Profile,
    api: TipsarrApi,
    settings: AppSettings,
    accountCount: Int,
    serverVersion: String?,
    pushAvailable: Boolean,
    onBack: () -> Unit,
    onProfileChanged: (Profile) -> Unit,
    onLanguageChanged: () -> Unit,
    onOpenAccounts: () -> Unit,
    onOpenDevices: () -> Unit,
    onOpenHidden: () -> Unit,
    onOpenRegion: () -> Unit,
    onOpenRatingSource: () -> Unit,
    onOpenAppIcon: () -> Unit,
    onChangePicture: () -> Unit,
    onSignOut: () -> Unit,
    transparent: Boolean = false,
    /** The page open beside the list in the split: its row is highlighted. */
    selected: Screen? = null,
) {
    val context = LocalContext.current
    val toast = LocalToast.current
    val scope = rememberCoroutineScope()
    var confirmSignOut by remember { mutableStateOf(false) }
    var deviceCount by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(Unit) { deviceCount = runCatching { api.sessions().size }.getOrNull() }

    val regionName = remember(settings.language) { regionChoices().firstOrNull { it.first == profile.region.uppercase() }?.second ?: "" }
    // The split's left column paints its tier colour behind this transparent list: the highlighted row takes
    // the tier above it, which reads against both the column and the white card (muted matches the column and
    // looks like a hole in it). The phone's full screen keeps the muted highlight on the app background.
    val highlightColor = if (transparent) ColumnTier.Tertiary.color() else Tokens.palette.muted

    TopBarScaffold(stringResource(R.string.m_settings_title), onBack, transparent = transparent) {
        Box(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding(), contentAlignment = Alignment.TopCenter) {
            Column(Modifier.widthIn(max = 720.dp).fillMaxWidth().padding(Tokens.Spacing.lg), verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.xl)) {
                Group(stringResource(R.string.m_settings_account)) {
                    NavRow(Icons.Outlined.People, stringResource(if (accountCount == 1) R.string.m_accounts_title_one else R.string.m_accounts_title), value = accountCount.toString(), highlighted = selected == Screen.Accounts, highlightColor = highlightColor, onClick = onOpenAccounts)
                    NavRow(Icons.Outlined.Person, stringResource(R.string.profile_change_picture), onClick = onChangePicture)
                    MenuRow(
                        Icons.Outlined.Language, stringResource(R.string.lang_title),
                        value = AppSettings.supported.firstOrNull { it.first == settings.language }?.second ?: stringResource(R.string.m_settings_language_default),
                        choices = listOf(stringResource(R.string.m_settings_language_default) to null) + AppSettings.supported.map { it.second to it.first },
                    ) { code ->
                        settings.updateLanguage(code)
                        scope.launch {
                            try { onProfileChanged(api.updatePreferences(language = code ?: "")); toast?.show(context.getString(R.string.profile_saved_titles)) } catch (e: ApiError) { toast?.show(e.message(context), ToastKind.Error) }
                            onLanguageChanged()
                        }
                    }
                    NavRow(Icons.Outlined.Public, stringResource(R.string.m_settings_region), value = regionName, highlighted = selected == Screen.Region, highlightColor = highlightColor, onClick = onOpenRegion)
                    NavRow(
                        Icons.Outlined.Star, stringResource(R.string.profile_rating_source), highlighted = selected == Screen.RatingSourcePicker, highlightColor = highlightColor, onClick = onOpenRatingSource,
                        trailing = {
                            val source = RatingSource.from(profile.ratingSource)
                            ProviderMark(source, value = 80.0, height = 14.dp)
                            Text(ratingSourceTitle(source), fontSize = Tokens.FontSize.body, color = Tokens.palette.mutedFg, maxLines = 1)
                        },
                    )
                    NavRow(Icons.Outlined.VisibilityOff, stringResource(R.string.m_settings_hidden), highlighted = selected == Screen.Hidden, highlightColor = highlightColor, onClick = onOpenHidden)
                }
                Group(stringResource(R.string.m_settings_appearance)) {
                    val themes = listOf(AppTheme.System to R.string.theme_system, AppTheme.Light to R.string.theme_light, AppTheme.Dark to R.string.theme_dark)
                    MenuRow(
                        Icons.Outlined.Palette, stringResource(R.string.theme_title),
                        value = stringResource(themes.first { it.first == settings.theme }.second),
                        choices = themes.map { stringResource(it.second) to it.first.name },
                    ) { name -> AppTheme.entries.firstOrNull { it.name == name }?.let(settings::updateTheme) }
                    NavRow(Icons.Outlined.Apps, stringResource(R.string.m_settings_app_icon), highlighted = selected == Screen.AppIcon || selected == Screen.AppIconEvents || selected is Screen.AppIconEvent, highlightColor = highlightColor, onClick = onOpenAppIcon)
                }
                if (pushAvailable) NotificationsSection(profile)
                Group(stringResource(R.string.m_settings_security)) {
                    NavRow(Icons.Outlined.Devices, stringResource(R.string.profile_devices_title), value = deviceCount?.toString(), highlighted = selected == Screen.Devices, highlightColor = highlightColor, onClick = onOpenDevices)
                }
                Group(stringResource(R.string.m_settings_server)) {
                    Row(Modifier.fillMaxWidth().padding(Tokens.Spacing.md), horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.Dns, null, tint = Tokens.palette.mutedFg)
                        Column {
                            Text(account.host, fontSize = Tokens.FontSize.body, color = Tokens.palette.fg)
                            serverVersion?.let { Text(stringResource(R.string.m_settings_server_version, it), fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg) }
                        }
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
                    Row(
                        Modifier.fillMaxWidth().defaultMinSize(minHeight = Tokens.Size.touchTarget + Tokens.Spacing.md).clip(RoundedCornerShape(Tokens.Radius.md))
                            .background(Tokens.palette.card).clickable { confirmSignOut = true },
                        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.AutoMirrored.Outlined.Logout, null, tint = Tokens.palette.destructive)
                        Spacer(Modifier.width(Tokens.Spacing.sm))
                        Text(stringResource(R.string.m_settings_sign_out), fontSize = Tokens.FontSize.body, fontWeight = FontWeight.Medium, color = Tokens.palette.destructive)
                    }
                    Text(stringResource(R.string.m_accounts_footer_signout), fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
                }
            }
        }
    }
    if (confirmSignOut) {
        AlertDialog(
            onDismissRequest = { confirmSignOut = false },
            title = { Text(stringResource(R.string.m_settings_sign_out_confirm)) },
            confirmButton = { TextButton({ confirmSignOut = false; onSignOut() }) { Text(stringResource(R.string.m_settings_sign_out), color = Tokens.palette.destructive) } },
            dismissButton = { TextButton({ confirmSignOut = false }) { Text(stringResource(R.string.common_cancel)) } },
            containerColor = Tokens.palette.card,
        )
    }
}

@Composable
internal fun Group(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
        Text(title, fontSize = Tokens.FontSize.footnote, fontWeight = FontWeight.SemiBold, color = Tokens.palette.mutedFg, modifier = Modifier.padding(horizontal = Tokens.Spacing.xs))
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(Tokens.Radius.md)).background(Tokens.palette.card)) { content() }
    }
}

@Composable
internal fun NavRow(icon: ImageVector, title: String, value: String? = null, highlighted: Boolean = false, highlightColor: Color = Tokens.palette.muted, onClick: () -> Unit, trailing: (@Composable RowScope.() -> Unit)? = null) {
    Row(
        Modifier.fillMaxWidth().defaultMinSize(minHeight = Tokens.Size.touchTarget + Tokens.Spacing.md).then(if (highlighted) Modifier.background(highlightColor) else Modifier).clickable(onClick = onClick).padding(horizontal = Tokens.Spacing.md),
        horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Tokens.palette.fg)
        Text(title, fontSize = Tokens.FontSize.body, color = Tokens.palette.fg, modifier = Modifier.weight(1f))
        if (value != null) Text(value, fontSize = Tokens.FontSize.body, color = Tokens.palette.mutedFg, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 180.dp))
        trailing?.invoke(this)
        Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = Tokens.palette.mutedFg)
    }
}

/** A row that opens a menu of choices; the chosen value (or null for the "default" entry) goes to `onPick`. */
@Composable
internal fun MenuRow(icon: ImageVector, title: String, value: String, choices: List<Pair<String, String?>>, onPick: (String?) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().defaultMinSize(minHeight = Tokens.Size.touchTarget + Tokens.Spacing.md).clickable { open = true }.padding(horizontal = Tokens.Spacing.md),
            horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(icon, null, tint = Tokens.palette.fg)
            Text(title, fontSize = Tokens.FontSize.body, color = Tokens.palette.fg, modifier = Modifier.weight(1f))
            Text(value, fontSize = Tokens.FontSize.body, color = Tokens.palette.mutedFg, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 180.dp))
        }
        DropdownMenu(open, { open = false }, containerColor = Tokens.palette.card, modifier = Modifier.heightIn(max = 420.dp)) {
            choices.forEach { (label, key) -> DropdownMenuItem(text = { Text(label, color = Tokens.palette.fg) }, onClick = { open = false; onPick(key) }) }
        }
    }
}

/** Push switch and the category toggles (the iOS notifications section). */
@Composable
private fun NotificationsSection(profile: Profile) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // Coming back from the system settings: the permission may have changed.
    LifecycleResumeEffect(Unit) { PushManager.refresh(); onPauseOrDispose {} }
    Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
        Group(stringResource(R.string.m_settings_notifications)) {
            if (LiveFollow.available) {
                SwitchRow(Icons.Outlined.Timelapse, stringResource(R.string.m_settings_live_follow), LiveFollow.enabled) { LiveFollow.updateEnabled(it) }
            }
            SwitchRow(
                Icons.Outlined.NotificationsActive, stringResource(R.string.m_settings_notifications_toggle),
                checked = PushManager.isOn, enabled = !PushManager.isDenied,
            ) { on -> scope.launch { if (on) PushManager.turnOn() else PushManager.turnOff() } }
            if (PushManager.isDenied) {
                NavRow(Icons.Outlined.Settings, stringResource(R.string.m_settings_notifications_open_settings), onClick = { PushManager.openSystemSettings(context) })
            }
            if (PushManager.isOn) {
                SwitchRow(Icons.Outlined.Movie, stringResource(R.string.m_settings_notifications_requests), PushManager.categories and PushManager.REQUESTS != 0) { on ->
                    scope.launch { PushManager.set(PushManager.REQUESTS, on) }
                }
                if (profile.can(Permission.MANAGE_REQUESTS)) {
                    SwitchRow(Icons.Outlined.TaskAlt, stringResource(R.string.m_settings_notifications_admin), PushManager.categories and PushManager.ADMIN != 0) { on ->
                        scope.launch { PushManager.set(PushManager.ADMIN, on) }
                    }
                }
                SwitchRow(Icons.Outlined.ChatBubbleOutline, stringResource(R.string.m_settings_notifications_issues), PushManager.categories and PushManager.ISSUES != 0) { on ->
                    scope.launch { PushManager.set(PushManager.ISSUES, on) }
                }
            }
        }
        Text(
            stringResource(if (PushManager.isDenied) R.string.m_settings_notifications_denied else R.string.m_settings_notifications_footer),
            fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg, modifier = Modifier.padding(horizontal = Tokens.Spacing.xs),
        )
        if (LiveFollow.available) {
            Text(
                stringResource(R.string.m_settings_live_follow_footer),
                fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg, modifier = Modifier.padding(horizontal = Tokens.Spacing.xs),
            )
        }
    }
}

@Composable
internal fun SwitchRow(icon: ImageVector, title: String, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().defaultMinSize(minHeight = Tokens.Size.touchTarget + Tokens.Spacing.md).padding(horizontal = Tokens.Spacing.md),
        horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md), verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Tokens.palette.fg)
        Text(title, fontSize = Tokens.FontSize.body, color = Tokens.palette.fg, modifier = Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange, enabled = enabled)
    }
}

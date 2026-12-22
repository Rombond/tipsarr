package com.brebond.tipsarr

import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.WideNavigationRail
import androidx.compose.material3.WideNavigationRailDefaults
import androidx.compose.material3.WideNavigationRailItem
import androidx.compose.material3.WideNavigationRailItemDefaults
import androidx.compose.material3.WideNavigationRailValue
import androidx.compose.material3.rememberWideNavigationRailState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.features.profile.AvatarView
import com.brebond.tipsarr.features.settings.AppIconChoice

// The expanded rail's content width: the component's expanded minimum is 220 dp and its maximum 360 dp, and
// the header and footer rows fill the content, so without a cap the rail takes the maximum.
private val RailExpandedWidth = 240.dp

// Where the items' icons start from the rail's edge: Material 3 pads each item by 20 dp and wraps the 24 dp
// icon in a 16 dp indicator. The header and footer line up with it.
private val RailIconStart = 36.dp

// The collapsed rail's width: Material 3's collapsed wide navigation rail is 96 dp.
internal val CollapsedRailWidth = 96.dp

// The window width above which an expanded rail can sit beside a split without squeezing the page.
internal val RailSqueezeWidth = 1200.dp

/** Below 1200 dp of window width, while one of the splits is on screen (the Settings split, the Requests split,
 * or the hybrid with a title open), the rail is drawn collapsed and its menu button hidden: an expanded rail
 * there squeezes the page to a column of single letters and the button could do nothing useful. The choice is
 * not modified — when the split goes away the rail returns to it — and from 1200 dp up, or with no split on
 * screen, the choice rules as before. */
internal fun railSqueezed(windowWidth: Dp, settingsSplit: Boolean, requestsSplit: Boolean, hybridOpen: Boolean): Boolean =
    windowWidth < RailSqueezeWidth && (settingsSplit || requestsSplit || hybridOpen)

/** The width the Requests split is decided on: below 1200 dp the window minus the collapsed rail, so the rail
 * and the split cannot flip each other (while a split is on screen the rail is collapsed there); from 1200 dp
 * up the measured content width, as before. */
internal fun splitWidthFor(windowWidth: Dp, contentWidth: Dp): Dp = if (windowWidth < RailSqueezeWidth) windowWidth - CollapsedRailWidth else contentWidth

/**
 * The leading navigation bar for wide windows (>= 600 dp), the Material 3 wide navigation rail.
 *
 * Collapsed it shows only icons; expanded (the default at >= 1200 dp, toggled from the header menu
 * button — the choice is saved in [MainTabs], so it survives the rail leaving the composition) it also shows
 * labels, the app name and the account row. Below 480 dp tall it is forced collapsed and drops the header and
 * footer so the items still fit (scrolling if they do not). [squeezed] — a split on screen below
 * [RailSqueezeWidth] — draws it collapsed and hides its menu button without touching the choice. The bottom
 * [NavigationBar] in [MainTabs] handles the narrow phone case instead.
 *
 * The rail is built from a single full-height column as its content: the built-in header slot
 * cannot pin a footer, so the header row, the tab items and the account footer are laid out here
 * (items on top, `Spacer(weight(1f))`, footer pinned to the bottom).
 */
@Composable
internal fun WideNavRail(
    tabs: List<AppTab>,
    current: AppTab,
    onTab: (AppTab) -> Unit,
    pendingCount: Int,
    profileId: String,
    profileName: String,
    avatarVersion: Int,
    serverHost: String,
    onAccount: () -> Unit,
    expandedByDefault: Boolean,
    userChoice: Boolean?,
    onUserChoice: (Boolean) -> Unit,
    shortHeight: Boolean,
    squeezed: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val state =
        rememberWideNavigationRailState(
            initialValue =
                if (!shortHeight && !squeezed && (userChoice ?: expandedByDefault)) {
                    WideNavigationRailValue.Expanded
                } else {
                    WideNavigationRailValue.Collapsed
                },
        )
    // The user's expanded/collapsed choice lives in MainTabs (saved), so it survives the rail leaving the
    // composition (Teasers hides the interface, a narrow window drops the rail); null means no choice yet and
    // the default rules. A window too short for the expanded rail forces it collapsed without forgetting the
    // choice: when there is room again, the choice comes back. A split squeezing the rail below
    // [RailSqueezeWidth] ([squeezed]) does the same. The toggle records the new choice; the effect
    // animates the rail to it, snapping only when the height or the squeeze forces it.
    LaunchedEffect(shortHeight, squeezed, userChoice, expandedByDefault) {
        if (shortHeight || squeezed) {
            state.snapTo(WideNavigationRailValue.Collapsed)
        } else {
            val wanted = if (userChoice ?: expandedByDefault) WideNavigationRailValue.Expanded else WideNavigationRailValue.Collapsed
            if (state.targetValue != wanted) {
                if (wanted == WideNavigationRailValue.Expanded) state.expand() else state.collapse()
            }
        }
    }
    // The rail animates its width from `targetValue`, so items follow the same value (it flips
    // immediately on toggle, unlike `currentValue` which only settles at the end of the animation).
    val expanded = !shortHeight && !squeezed && state.targetValue == WideNavigationRailValue.Expanded
    val itemColors =
        WideNavigationRailItemDefaults.colors(
            selectedIconColor = Tokens.palette.primaryFg,
            selectedTextColorTopIconPosition = Tokens.palette.fg,
            // With the start icon position the label sits inside the indicator pill (primary), so it takes
            // the colour that reads on it, not the plain foreground.
            selectedTextColorStartIconPosition = Tokens.palette.primaryFg,
            selectedIndicatorColor = Tokens.palette.primary,
            unselectedIconColor = Tokens.palette.mutedFg,
            unselectedTextColor = Tokens.palette.mutedFg,
        )

    val items: @Composable () -> Unit = {
        tabs.forEachIndexed { index, item ->
            // Collapsed, consecutive items touch - one's badge sits under the previous icon - so give them
            // room. Expanded, the items carry their own spacing.
            if (index > 0 && !expanded) Spacer(Modifier.height(Tokens.Spacing.md))
            WideNavigationRailItem(
                selected = current == item,
                onClick = { onTab(item) },
                icon = { TabIcon(item, pendingCount) },
                label = { Text(stringResource(item.title), maxLines = 1, overflow = TextOverflow.Ellipsis) },
                railExpanded = expanded,
                colors = itemColors,
            )
        }
    }

    WideNavigationRail(
        modifier = modifier,
        state = state,
        colors = WideNavigationRailDefaults.colors(containerColor = Tokens.palette.card, contentColor = Tokens.palette.fg),
        contentPadding = PaddingValues(0.dp),
    ) {
        Column(Modifier.fillMaxHeight().then(if (expanded) Modifier.widthIn(max = RailExpandedWidth) else Modifier)) {
            if (shortHeight) {
                // No header or footer; let the items scroll if they cannot fit.
                Column(Modifier.verticalScroll(rememberScrollState())) { items() }
            } else {
                RailHeader(
                    expanded = expanded,
                    showMenu = !squeezed,
                    onMenu = {
                        // Record the toggle; the effect above animates the rail to the new choice.
                        onUserChoice(state.targetValue != WideNavigationRailValue.Expanded)
                    },
                )
                items()
                Spacer(Modifier.weight(1f))
                RailFooter(
                    expanded = expanded,
                    profileId = profileId,
                    profileName = profileName,
                    avatarVersion = avatarVersion,
                    serverHost = serverHost,
                    onAccount = onAccount,
                )
            }
        }
    }
}

@Composable
private fun RailHeader(expanded: Boolean, showMenu: Boolean, onMenu: () -> Unit) {
    val context = LocalContext.current
    val menu: @Composable () -> Unit = {
        IconButton(onClick = onMenu) {
            Icon(Icons.Outlined.Menu, stringResource(R.string.nav_menu), tint = Tokens.palette.fg)
        }
    }
    if (expanded) {
        Row(
            // IconButton centres its 24 dp icon in a 48 dp target: 24 + 12 = 36 dp, the items' icon start.
            Modifier.fillMaxWidth().padding(start = RailIconStart - 12.dp, end = Tokens.Spacing.sm, top = Tokens.Spacing.sm, bottom = Tokens.Spacing.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            menu()
            Spacer(Modifier.width(Tokens.Spacing.sm))
            Image(
                painter = painterResource(AppIconChoice.current(context).preview),
                contentDescription = null,
                modifier = Modifier.size(36.dp).clip(RoundedCornerShape(Tokens.Radius.sm)),
            )
            Spacer(Modifier.width(Tokens.Spacing.sm))
            Text("Tipsarr", fontWeight = FontWeight.Bold, fontSize = 18.sp, color = Tokens.palette.fg, maxLines = 1)
        }
    } else {
        Box(Modifier.fillMaxWidth().padding(vertical = Tokens.Spacing.sm), contentAlignment = Alignment.Center) {
            // The button's slot stays when it is hidden by the squeeze, so the items below keep their place.
            if (showMenu) menu() else Spacer(Modifier.size(48.dp))
        }
    }
}

@Composable
private fun RailFooter(
    expanded: Boolean,
    profileId: String,
    profileName: String,
    avatarVersion: Int,
    serverHost: String,
    onAccount: () -> Unit,
) {
    if (expanded) {
        Row(
            // The avatar's left edge on the items' icon start.
            Modifier.fillMaxWidth().clickable(onClick = onAccount).padding(start = RailIconStart, end = Tokens.Spacing.sm, top = Tokens.Spacing.sm, bottom = Tokens.Spacing.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            AvatarView(profileId, profileName, 36.dp, avatarVersion)
            Spacer(Modifier.width(Tokens.Spacing.sm))
            Column(Modifier.widthIn(max = 180.dp)) {
                Text(profileName, fontWeight = FontWeight.SemiBold, color = Tokens.palette.fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(serverHost, fontSize = 12.sp, color = Tokens.palette.mutedFg, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    } else {
        // Collapsed, the avatar has no text of its own: the tab-profile string names it for accessibility.
        val profileLabel = stringResource(R.string.m_tab_profile)
        Box(
            Modifier.fillMaxWidth().semantics { contentDescription = profileLabel }.clickable(onClickLabel = profileLabel, onClick = onAccount).padding(vertical = Tokens.Spacing.sm),
            contentAlignment = Alignment.Center,
        ) {
            AvatarView(profileId, profileName, 36.dp, avatarVersion)
        }
    }
}

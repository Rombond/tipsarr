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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.features.profile.AvatarView
import com.brebond.tipsarr.features.settings.AppIconChoice

/**
 * The leading navigation bar for wide windows (>= 600 dp), the Material 3 wide navigation rail.
 *
 * Collapsed it shows only icons; expanded (the default at >= 1200 dp, toggled from the header menu
 * button — the choice is saved in [MainTabs], so it survives the rail leaving the composition) it also shows
 * labels, the app name and the account row. Below 480 dp tall it is forced collapsed and drops the header and
 * footer so the items still fit (scrolling if they do not). The bottom [NavigationBar] in [MainTabs] handles the
 * narrow phone case instead.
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
    modifier: Modifier = Modifier,
) {
    val state =
        rememberWideNavigationRailState(
            initialValue =
                if (!shortHeight && (userChoice ?: expandedByDefault)) {
                    WideNavigationRailValue.Expanded
                } else {
                    WideNavigationRailValue.Collapsed
                },
        )
    // The user's expanded/collapsed choice lives in MainTabs (saved), so it survives the rail leaving the
    // composition (Teasers hides the interface, a narrow window drops the rail); null means no choice yet and
    // the default rules. A window too short for the expanded rail forces it collapsed without forgetting the
    // choice: when there is room again, the choice comes back. The toggle records the new choice; the effect
    // animates the rail to it, snapping only when the height forces it.
    LaunchedEffect(shortHeight, userChoice, expandedByDefault) {
        if (shortHeight) {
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
    val expanded = !shortHeight && state.targetValue == WideNavigationRailValue.Expanded
    val itemColors =
        WideNavigationRailItemDefaults.colors(
            selectedIconColor = Tokens.palette.primaryFg,
            selectedTextColorTopIconPosition = Tokens.palette.fg,
            selectedTextColorStartIconPosition = Tokens.palette.fg,
            selectedIndicatorColor = Tokens.palette.primary,
            unselectedIconColor = Tokens.palette.mutedFg,
            unselectedTextColor = Tokens.palette.mutedFg,
        )

    val items: @Composable () -> Unit = {
        tabs.forEach { item ->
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
        Column(Modifier.fillMaxHeight()) {
            if (shortHeight) {
                // No header or footer; let the items scroll if they cannot fit.
                Column(Modifier.verticalScroll(rememberScrollState())) { items() }
            } else {
                RailHeader(
                    expanded = expanded,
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
private fun RailHeader(expanded: Boolean, onMenu: () -> Unit) {
    val context = LocalContext.current
    val menu: @Composable () -> Unit = {
        IconButton(onClick = onMenu) {
            Icon(Icons.Outlined.Menu, stringResource(R.string.nav_menu), tint = Tokens.palette.fg)
        }
    }
    if (expanded) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = Tokens.Spacing.sm, vertical = Tokens.Spacing.sm),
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
            menu()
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
            Modifier.fillMaxWidth().clickable(onClick = onAccount).padding(horizontal = Tokens.Spacing.sm, vertical = Tokens.Spacing.sm),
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

package com.brebond.tipsarr

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.outlined.ViewSidebar
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.NavigationRailItemDefaults
import androidx.compose.material3.VerticalDivider
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.core.api.Permission
import com.brebond.tipsarr.core.support.rememberVerticalHinge
import com.brebond.tipsarr.features.discover.TrendingPane
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Explore
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import com.brebond.tipsarr.core.api.request
import com.brebond.tipsarr.core.api.updatePreferences
import com.brebond.tipsarr.core.api.ApiError
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.style.TextOverflow
import com.brebond.tipsarr.core.live.LocalLive
import com.brebond.tipsarr.core.live.OnTick
import com.brebond.tipsarr.core.navigation.DeepLinkTarget
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.activity.compose.BackHandler
import com.brebond.tipsarr.core.api.MediaItem
import com.brebond.tipsarr.core.support.LocalTitleMenu
import com.brebond.tipsarr.core.support.LocalToast
import com.brebond.tipsarr.core.support.TitleMenu
import com.brebond.tipsarr.core.support.ToastCenter
import com.brebond.tipsarr.core.support.ToastKind
import com.brebond.tipsarr.core.support.ToastHost
import com.brebond.tipsarr.features.collection.CollectionScreen
import com.brebond.tipsarr.features.detail.MediaDetailScreen
import com.brebond.tipsarr.features.admin.IssueDetailScreen
import com.brebond.tipsarr.features.admin.IssuesScreen
import com.brebond.tipsarr.features.admin.PosterListScreen
import com.brebond.tipsarr.features.admin.StatsScreen
import com.brebond.tipsarr.features.admin.SyncScreen
import com.brebond.tipsarr.features.admin.UserDetailScreen
import com.brebond.tipsarr.features.admin.UsersScreen
import com.brebond.tipsarr.features.library.LibraryScreen
import com.brebond.tipsarr.features.person.PersonScreen
import com.brebond.tipsarr.features.requests.RequestDetailScreen
import com.brebond.tipsarr.features.requests.RequestsScreen
import com.brebond.tipsarr.features.search.GenreScreen
import com.brebond.tipsarr.features.search.SearchScreen
import com.brebond.tipsarr.features.teasers.TeasersHistoryOwner
import com.brebond.tipsarr.features.teasers.TeasersHistoryScreen
import com.brebond.tipsarr.features.teasers.TeasersScreen
import com.brebond.tipsarr.features.detail.MediaRoute
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.brebond.tipsarr.core.api.Profile
import com.brebond.tipsarr.core.api.RatingSource
import com.brebond.tipsarr.core.auth.SessionManager
import com.brebond.tipsarr.core.push.PushManager
import com.brebond.tipsarr.core.push.RequestAlerts
import com.brebond.tipsarr.core.support.AppSettings
import com.brebond.tipsarr.core.support.LocalRatings
import com.brebond.tipsarr.features.profile.PictureSheet
import com.brebond.tipsarr.features.profile.ProfileScreen
import com.brebond.tipsarr.features.settings.AccountsScreen
import com.brebond.tipsarr.features.settings.AppIconScreen
import com.brebond.tipsarr.features.settings.RatingSourceScreen
import com.brebond.tipsarr.features.settings.RegionScreen
import com.brebond.tipsarr.features.settings.DevicesScreen
import com.brebond.tipsarr.features.settings.HiddenScreen
import com.brebond.tipsarr.features.settings.SettingsScreen
import com.brebond.tipsarr.features.settings.WatchlistScreen
import kotlinx.coroutines.launch
import com.brebond.tipsarr.core.api.TipsarrApi
import com.brebond.tipsarr.core.auth.Account
import com.brebond.tipsarr.core.images.ImageSource
import com.brebond.tipsarr.core.images.LocalAppImageLoader
import com.brebond.tipsarr.core.images.LocalImageSource
import com.brebond.tipsarr.core.images.createImageLoader
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.features.discover.DiscoverScreen
import com.brebond.tipsarr.ui.StateView

/** Bottom tabs: Teasers, Discover (the start tab), Requests, Library, Search. Profile and Settings open from the top right of Discover. */
enum class AppTab(val title: Int, val icon: ImageVector) {
    Teasers(R.string.m_tab_teasers, Icons.Outlined.PlayCircle),
    Discover(R.string.m_tab_discover, Icons.Outlined.Explore),
    Requests(R.string.m_tab_requests, Icons.Outlined.Checklist),
    Library(R.string.m_tab_library, Icons.Outlined.VideoLibrary),
    Search(R.string.m_tab_search, Icons.Outlined.Search),
}

/** The signed-in app: five tabs in a bottom bar (a rail on wide windows). */
@Composable
fun MainTabs(account: Account, profile: Profile, serverVersion: String?, session: SessionManager, settings: AppSettings, onLanguageChanged: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val model: MainViewModel = viewModel(key = account.id, factory = viewModelFactory {
        initializer { MainViewModel(TipsarrApi(account.serverUrl, account.token), context.applicationContext, profile, RatingSource.from(profile.ratingSource), session.serverStatus?.features?.teasers == true) }
    })
    val source = remember(account.id) { ImageSource(account.serverUrl, account.token) }
    val loader = remember(account.id) { createImageLoader(context, source) }
    var tab by rememberSaveable { mutableStateOf(AppTab.Discover) }
    val tabNow = rememberUpdatedState(tab)
    val toasts = remember { ToastCenter(scope) }
    val openTitle: (MediaItem) -> Unit = { model.openTitle(tab, MediaRoute(it.type, it.tmdbId, it.title)) }
    LaunchedEffect(profile) {
        model.me = profile
        model.search.canSearchAdult = profile.can(Permission.SEARCH_ADULT)
    }
    LaunchedEffect(tab, model.me.effectivePermissions) { model.refreshPending() }
    // No region yet: the phone's one, which the person can change in Settings.
    LaunchedEffect(account.id, profile.region) {
        val code = java.util.Locale.getDefault().country
        if (profile.region.isEmpty() && code.length == 2) runCatching { session.update(model.api.updatePreferences(region = code.uppercase())) }
    }
    // Alerts: register this device for the account (managers are asked for the permission at once, like on iOS).
    LaunchedEffect(account.id) {
        PushManager.attach(account, session.serverStatus?.features?.push == true, askNow = profile.can(Permission.MANAGE_REQUESTS))
        com.brebond.tipsarr.core.push.LiveFollow.attach(account, session.serverStatus?.features?.liveFollow == true)
    }
    LaunchedEffect(profile.ratingSource) { model.ratings.changeSource(RatingSource.from(profile.ratingSource)) }
    var showPicture by remember { mutableStateOf(false) }

    // The event stream runs only while the app is in the foreground.
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, account.id) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            when (event) {
                androidx.lifecycle.Lifecycle.Event.ON_START -> model.live.start(account.serverUrl, account.token)
                androidx.lifecycle.Lifecycle.Event.ON_STOP -> model.live.stop()
                else -> {}
            }
        }
        lifecycle.addObserver(observer)
        if (lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) model.live.start(account.serverUrl, account.token)
        onDispose { lifecycle.removeObserver(observer); model.live.stop() }
    }
    // "New request" alerts of requests handled elsewhere go away when the app comes back, and while it is open.
    val clearHandledAlerts: suspend () -> Unit = {
        if (model.me.can(Permission.MANAGE_REQUESTS)) RequestAlerts.cleanUp(context.applicationContext, account)
    }
    LifecycleResumeEffect(account.id) {
        val job = scope.launch { clearHandledAlerts() }
        onPauseOrDispose { job.cancel() }
    }
    OnTick(model.live.requestsTick) { model.refreshPending(); clearHandledAlerts() }

    // The Teasers tab only exists while the server has trailer files on: read it at launch and whenever the app comes back.
    LaunchedEffect(account.id) { model.refreshFeatures() }
    DisposableEffect(lifecycle, account.id) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            when (event) {
                androidx.lifecycle.Lifecycle.Event.ON_RESUME -> scope.launch {
                    model.refreshFeatures()
                    if (model.teasersOn && tabNow.value != AppTab.Teasers) model.teasers.prefetch()
                }
                // Nothing buffers or holds a decoder while the app is out of sight.
                androidx.lifecycle.Lifecycle.Event.ON_STOP -> model.teasers.releasePrepared()
                else -> {}
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(model.teasersOn) { if (!model.teasersOn && tab == AppTab.Teasers) tab = AppTab.Discover }
    // Feature on and signed in: the first feed batch loads in the background and the first two trailers are prepared,
    // so the tab opens on a ready picture. Off: nothing is held.
    LaunchedEffect(model.teasersOn, tab) {
        if (!model.teasersOn) model.teasers.releasePrepared()
        else if (tab != AppTab.Teasers && lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) model.teasers.prefetch()
    }
    val tabs = AppTab.entries.filter { it != AppTab.Teasers || model.teasersOn }

    // A link for this account's server opens its screen; links for another server wait for that account.
    val link by session.pendingLink.collectAsState()
    LaunchedEffect(link) {
        val pending = link ?: return@LaunchedEffect
        if (pending.host != account.host) return@LaunchedEffect
        session.clearPendingLink()
        when (val target = pending.target) {
            is DeepLinkTarget.Media -> { model.reset(AppTab.Discover); model.openTitle(AppTab.Discover, MediaRoute(target.type, target.tmdbId, "")); tab = AppTab.Discover }
            is DeepLinkTarget.Request -> {
                val record = runCatching { model.api.request(target.id) }.getOrNull()
                model.reset(AppTab.Requests)
                if (record != null) model.openRequest(AppTab.Requests, record)
                tab = AppTab.Requests
            }
            is DeepLinkTarget.Issue -> { model.reset(AppTab.Discover); model.open(AppTab.Discover, Screen.Issue(target.id)); tab = AppTab.Discover }
            DeepLinkTarget.Discover -> { model.reset(AppTab.Discover); tab = AppTab.Discover }
            DeepLinkTarget.Library -> { model.reset(AppTab.Library); tab = AppTab.Library }
            DeepLinkTarget.Requests -> { model.reset(AppTab.Requests); tab = AppTab.Requests }
        }
    }
    val signOut: () -> Unit = { scope.launch { session.signOut(account) } }
    val appContext = LocalContext.current
    /** Region and score source pickers: save, confirm, and go back to Settings. */
    val savePreferences: (Int, suspend () -> Profile) -> Unit = { message, work ->
        scope.launch {
            try {
                session.update(work())
                toasts.show(appContext.getString(message))
                model.back(tab)
            } catch (e: ApiError) { toasts.show(e.message(appContext), ToastKind.Error) }
        }
    }
    BackHandler(enabled = model.top(tab) != null) { model.back(tab) }

    val hinge = rememberVerticalHinge()

    // How the tabs are shown: a bottom bar on a phone, a rail on a wide window, and on a folded-open screen two panes
    // either side of the hinge (a list on the left, what was opened on the right).
    val renderScreen: @Composable (Screen) -> Unit = { top ->
        key(top) {
            when (top) {
                            is Screen.Title -> MediaDetailScreen(
                                top.model, account.serverUrl,
                                onBack = { model.back(tab) },
                                onOpen = { model.openTitle(tab, it) },
                                onOpenPerson = { model.openPerson(tab, it) },
                                onOpenCollection = { model.openCollection(tab, it) },
                            )
                            is Screen.Person -> PersonScreen(top.model, onBack = { model.back(tab) }, onOpenItem = openTitle)
                            is Screen.Collection -> CollectionScreen(top.model, onBack = { model.back(tab) }, onOpenItem = openTitle)
                            is Screen.Genre -> GenreScreen(top.route, top.movies, top.shows, onBack = { model.back(tab) }, onOpenItem = openTitle)
                            is Screen.Request -> RequestDetailScreen(
                                top.record, model.requests, profile.name,
                                onBack = { model.back(tab) },
                                onOpenTitle = { model.openTitle(tab, it) },
                            )
                            Screen.Profile -> Box(Modifier.fillMaxSize().statusBarsPadding()) {
                                ProfileScreen(
                                    model.profile, profile, model.avatarVersion,
                                    onOpenRequests = { tab = AppTab.Requests },
                                    onOpenWatchlist = { model.open(tab, Screen.Watchlist) },
                                    onOpenTitle = { model.openTitle(tab, it) },
                                    onOpenRequest = { model.openRequest(tab, it) },
                                    onOpenStats = { model.open(tab, Screen.Stats) },
                                    onOpenIssues = { model.open(tab, Screen.Issues) },
                                    onOpenUsers = { model.open(tab, Screen.Users) },
                                    onOpenSync = { model.open(tab, Screen.Sync) },
                                    teasersOn = model.teasersOn,
                                    onOpenTeasersHistory = { model.open(tab, Screen.TeasersHistory) },
                                    onBack = { model.back(tab) },
                                    server = account.host,
                                    serverVersion = serverVersion,
                                    onOpenSettings = { model.open(tab, Screen.Settings) },
                                )
                            }
                            Screen.Settings -> SettingsScreen(
                                account, profile, model.api, settings, session.accounts.accounts.size, serverVersion, session.serverStatus?.features?.push == true,
                                onBack = { model.close(tab, Screen.Settings) },
                                onProfileChanged = { session.update(it) },
                                onLanguageChanged = onLanguageChanged,
                                onOpenAccounts = { model.open(tab, Screen.Accounts) },
                                onOpenDevices = { model.open(tab, Screen.Devices) },
                                onOpenHidden = { model.open(tab, Screen.Hidden) },
                                onOpenRegion = { model.open(tab, Screen.Region) },
                                onOpenRatingSource = { model.open(tab, Screen.RatingSourcePicker) },
                                onOpenAppIcon = { model.open(tab, Screen.AppIcon) },
                                onChangePicture = { showPicture = true },
                                onSignOut = signOut,
                            )
                            Screen.Accounts -> AccountsScreen(
                                session.accounts.accounts, session.accounts.activeId, model.avatarVersion,
                                onBack = { model.back(tab) },
                                onSwitch = { scope.launch { session.switchTo(it) } },
                                onAdd = { session.beginAddAccount() },
                                onSignOut = { scope.launch { session.signOut(it) } },
                            )
                            Screen.Region -> RegionScreen(profile.region.uppercase(), onBack = { model.back(tab) }, onPick = { code ->
                                savePreferences(R.string.profile_saved) { model.api.updatePreferences(region = code) }
                            })
                            Screen.RatingSourcePicker -> RatingSourceScreen(RatingSource.from(profile.ratingSource), onBack = { model.back(tab) }, onPick = { source ->
                                savePreferences(R.string.profile_saved) { model.api.updatePreferences(ratingSource = source) }
                            })
                            Screen.AppIcon -> AppIconScreen(onBack = { model.back(tab) })
                            Screen.Devices -> DevicesScreen(model.api, onBack = { model.back(tab) })
                            Screen.Watchlist -> WatchlistScreen(model.api, onBack = { model.back(tab) }, onOpen = openTitle)
                            Screen.Hidden -> HiddenScreen(model.api, onBack = { model.back(tab) }, onOpen = openTitle)
                            Screen.TeasersHistory -> TeasersHistoryScreen(model.api, onBack = { model.back(tab) }, onOpen = openTitle)
                            Screen.Issues -> IssuesScreen(model.api, onBack = { model.back(tab) }, onOpen = { model.open(tab, Screen.Issue(it)) })
                            is Screen.Issue -> IssueDetailScreen(model.api, top.id, profile.can(Permission.MANAGE_ISSUES), profile.id, onBack = { model.back(tab) }, onOpenTitle = { model.openTitle(tab, it) })
                            Screen.Users -> UsersScreen(model.api, profile, onBack = { model.back(tab) }, onOpen = { model.open(tab, Screen.User(it)) })
                            is Screen.User -> UserDetailScreen(model.api, top.id, profile, onBack = { model.back(tab) }, onOpenTeasersHistory = { name -> model.open(tab, Screen.UserTeasersHistory(top.id, name)) })
                            is Screen.UserTeasersHistory -> TeasersHistoryScreen(model.api, onBack = { model.back(tab) }, onOpen = openTitle, owner = TeasersHistoryOwner(top.id, top.name))
                            Screen.Sync -> SyncScreen(model.api, onBack = { model.back(tab) })
                            Screen.Stats -> StatsScreen(model.api, profile.can(Permission.MANAGE_USERS), profile.can(Permission.MANAGE_SETTINGS), profile, onBack = { model.back(tab) }, onOpenTitle = { model.openTitle(tab, it) }, onSeeAll = { model.open(tab, Screen.PosterList(it)) })
                            is Screen.BoxOffice -> com.brebond.tipsarr.features.discover.BoxOfficeScreen(model.api, top.chart, onBack = { model.back(tab) }, onOpenItem = openTitle)
                            is Screen.PosterList -> PosterListScreen(top.route, onBack = { model.back(tab) }, onOpen = { model.openTitle(tab, it) })
            }
        }
    }
    val renderRoot: @Composable (AppTab) -> Unit = { current ->
        when (current) {

                    AppTab.Discover -> DiscoverScreen(
                        model.discover, model.boxOffice, onOpenChart = { model.open(tab, Screen.BoxOffice(it)) }, onOpenItem = openTitle,
                        onOpenProfile = { model.open(tab, Screen.Profile) }, onOpenSettings = { model.open(tab, Screen.Settings) },
                    )
                    AppTab.Teasers -> if (model.teasersOn) {
                        val context = LocalContext.current
                        TeasersScreen(
                            model.teasers, model.api, { model.me }, settings, onOpenItem = openTitle,
                            onDisabled = {
                                model.teasersGone()
                                tab = AppTab.Discover
                                toasts.show(context.getString(R.string.m_teasers_error), ToastKind.Error)
                            },
                        )
                    }
                    AppTab.Library -> LibraryScreen(model.library, onOpen = { model.openTitle(tab, it) })
                    AppTab.Requests -> RequestsScreen(model.requests, onOpen = { model.openRequest(tab, it) }, onOpenDiscover = { tab = AppTab.Discover })
                    AppTab.Search -> SearchScreen(
                        model.search,
                        onOpenItem = openTitle,
                        onOpenPerson = { model.openPerson(tab, it) },
                        onOpenGenre = { model.openGenre(tab, it) },
                    )
            else -> StateView(current.icon, stringResource(current.title))
        }
    }
    /** What the right pane shows while nothing is opened. */
    val renderEmpty: @Composable (AppTab) -> Unit = { current ->
        when (current) {
            AppTab.Search -> TrendingPane(model.trending, openTitle)
            else -> StateView(Icons.Outlined.ViewSidebar, stringResource(R.string.m_pane_select))
        }
    }
    // Teasers: the bottom bar gives way in landscape and while a pinch left the interface hidden (as on iOS).
    val onTeasers = tab == AppTab.Teasers && model.teasersOn && model.top(tab) == null
    val teasersLandscape = onTeasers && LocalConfiguration.current.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE
    val hideBar = onTeasers && (teasersLandscape || (model.teasers.uiHidden && !model.teasers.pinching))
    val navigationBar: @Composable () -> Unit = {
        if (!hideBar) NavigationBar(containerColor = Tokens.palette.card) {
            tabs.forEach { item ->
                NavigationBarItem(
                    selected = tab == item,
                    onClick = { tab = item },
                    icon = { TabIcon(item, model.pendingCount) },
                    label = { Text(stringResource(item.title), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis, fontSize = 11.sp) },
                    colors = NavigationBarItemDefaults.colors(
                        selectedIconColor = Tokens.palette.primaryFg, selectedTextColor = Tokens.palette.fg, indicatorColor = Tokens.palette.primary,
                        unselectedIconColor = Tokens.palette.mutedFg, unselectedTextColor = Tokens.palette.mutedFg,
                    ),
                )
            }
        }
    }

    CompositionLocalProvider(LocalImageSource provides source, LocalAppImageLoader provides loader, LocalToast provides toasts, LocalRatings provides model.ratings, LocalLive provides model.live, LocalTitleMenu provides remember(model.api) { TitleMenu(model.api) { model.me } }) {
        Box(Modifier.fillMaxSize().background(Tokens.palette.bg)) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val rail = hinge == null && maxWidth >= 840.dp && !teasersLandscape
                val top = model.top(tab)
                // Requests and Search split into list and detail on a wide window; every tab does next to a hinge.
                val split = hinge != null || (maxWidth >= 700.dp && (tab == AppTab.Requests || tab == AppTab.Search))
                // Settings on an expanded window or next to a hinge: its sections in the left pane, the page opened from it on the right.
                val settingsSplit = Screen.Settings in model.stack(tab) && (hinge != null || maxWidth >= 840.dp)
                val settingsDetail: @Composable () -> Unit = {
                    if (top != null && top != Screen.Settings) renderScreen(top)
                    else Box(Modifier.fillMaxSize().statusBarsPadding()) { StateView(Icons.Outlined.Settings, stringResource(R.string.m_settings_title)) }
                }
                val single: @Composable () -> Unit = {
                    if (top != null) renderScreen(top) else Box(Modifier.fillMaxSize().rootInsets(tab)) { renderRoot(tab) }
                }
                val body: @Composable () -> Unit = {
                    if (settingsSplit) {
                        Row(Modifier.fillMaxSize()) {
                            Box(Modifier.width(400.dp).fillMaxHeight()) { renderScreen(Screen.Settings) }
                            VerticalDivider(color = Tokens.palette.border)
                            Box(Modifier.weight(1f).fillMaxHeight()) { settingsDetail() }
                        }
                    } else if (!split) {
                        single()
                    } else {
                        Row(Modifier.fillMaxSize()) {
                            Box(Modifier.width(400.dp).fillMaxHeight().rootInsets(tab)) { renderRoot(tab) }
                            VerticalDivider(color = Tokens.palette.border)
                            Box(Modifier.weight(1f).fillMaxHeight()) {
                                if (top != null) renderScreen(top) else Box(Modifier.fillMaxSize().statusBarsPadding()) { renderEmpty(tab) }
                            }
                        }
                    }
                }
                when {
                    hinge != null -> Row(Modifier.fillMaxSize()) {
                        Scaffold(
                            modifier = Modifier.width(hinge.left),
                            containerColor = Tokens.palette.bg,
                            contentWindowInsets = WindowInsets.systemBars.only(WindowInsetsSides.Start),
                            bottomBar = navigationBar,
                        ) { padding ->
                            if (settingsSplit) Box(Modifier.fillMaxSize().padding(padding)) { renderScreen(Screen.Settings) }
                            else Box(Modifier.fillMaxSize().padding(padding).rootInsets(tab)) { renderRoot(tab) }
                        }
                        Spacer(Modifier.width(hinge.right - hinge.left).fillMaxHeight())
                        Box(Modifier.weight(1f).fillMaxHeight()) {
                            if (settingsSplit) settingsDetail()
                            else if (top != null) renderScreen(top) else Box(Modifier.fillMaxSize().statusBarsPadding()) { renderEmpty(tab) }
                        }
                    }
                    rail -> Row(Modifier.fillMaxSize()) {
                        NavigationRail(containerColor = Tokens.palette.card, modifier = Modifier.statusBarsPadding()) {
                            Spacer(Modifier.weight(1f))
                            tabs.forEach { item ->
                                NavigationRailItem(
                                    selected = tab == item,
                                    onClick = { tab = item },
                                    icon = { TabIcon(item, model.pendingCount) },
                                    label = { Text(stringResource(item.title)) },
                                    colors = NavigationRailItemDefaults.colors(
                                        selectedIconColor = Tokens.palette.primaryFg, selectedTextColor = Tokens.palette.fg, indicatorColor = Tokens.palette.primary,
                                        unselectedIconColor = Tokens.palette.mutedFg, unselectedTextColor = Tokens.palette.mutedFg,
                                    ),
                                )
                            }
                            Spacer(Modifier.weight(1f))
                        }
                        Box(Modifier.weight(1f).fillMaxHeight()) { body() }
                    }
                    else -> Scaffold(
                        containerColor = Tokens.palette.bg,
                        // Top insets belong to each screen: tab roots pad for the status bar, pushed screens draw under it.
                        // Teasers in landscape fills the whole screen and handles the cutout itself.
                        contentWindowInsets = if (teasersLandscape) WindowInsets(0.dp, 0.dp, 0.dp, 0.dp) else WindowInsets.systemBars.only(WindowInsetsSides.Horizontal),
                        bottomBar = navigationBar,
                    ) { padding -> Box(Modifier.fillMaxSize().padding(padding)) { body() } }
                }
            }
            ToastHost(toasts)
            if (showPicture) PictureSheet(model.api, onDismiss = { showPicture = false }, onChanged = model::avatarChanged)
        }
    }
}

/** Tab roots pad for the status bar; the Teasers video runs edge to edge. */
private fun Modifier.rootInsets(tab: AppTab): Modifier = if (tab == AppTab.Teasers) this else statusBarsPadding()

@Composable
private fun TabIcon(item: AppTab, pending: Int) {
    BadgedBox(badge = { if (item == AppTab.Requests && pending > 0) Badge { Text(pending.toString()) } }) {
        Icon(item.icon, contentDescription = null)
    }
}

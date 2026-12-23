package com.brebond.tipsarr.features.settings

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import android.text.format.DateFormat
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.material.icons.outlined.Celebration
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import com.brebond.tipsarr.core.support.stringByName
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import com.brebond.tipsarr.R
import com.brebond.tipsarr.core.api.RatingSource
import com.brebond.tipsarr.design.Tokens
import com.brebond.tipsarr.design.palette
import com.brebond.tipsarr.ui.ProviderMark
import com.brebond.tipsarr.ui.TopBarScaffold
import java.util.Locale

/** Countries sorted by their name in the current language: code and "flag name". */
internal fun regionChoices(): List<Pair<String, String>> {
    val locale = Locale.getDefault()
    // Sorted on the name alone: with the flag in front the order followed the country code (Andorra before Afghanistan).
    val collator = java.text.Collator.getInstance(locale)
    return Locale.getISOCountries().map { it to Locale("", it).getDisplayCountry(locale) }
        .filter { it.second.isNotEmpty() }.sortedWith(compareBy(collator) { it.second })
        .map { (code, name) -> code to flag(code) + " " + name }
}

@Composable
private fun CheckMark() = Icon(Icons.Outlined.Check, null, tint = Tokens.palette.fg)

/** Region: a searchable list of countries, a check on the current one. */
@Composable
fun RegionScreen(selection: String, onPick: (String) -> Unit, onBack: () -> Unit) {
    val regions = remember { regionChoices() }
    var query by remember { mutableStateOf("") }
    val shown = remember(query) {
        if (query.isBlank()) regions else regions.filter { it.second.contains(query, ignoreCase = true) || it.first.contains(query, ignoreCase = true) }
    }
    TopBarScaffold(stringResource(R.string.m_settings_region), onBack) {
        Column(Modifier.fillMaxSize()) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = Tokens.Spacing.lg, vertical = Tokens.Spacing.sm).clip(RoundedCornerShape(Tokens.Radius.md))
                    .background(Tokens.palette.muted).defaultMinSize(minHeight = Tokens.Size.touchTarget).padding(horizontal = Tokens.Spacing.md),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm),
            ) {
                Icon(Icons.Outlined.Search, null, tint = Tokens.palette.mutedFg)
                Box(Modifier.weight(1f)) {
                    if (query.isEmpty()) Text(stringResource(R.string.m_settings_region), fontSize = Tokens.FontSize.body, color = Tokens.palette.mutedFg)
                    BasicTextField(
                        query, { query = it }, singleLine = true, modifier = Modifier.fillMaxWidth(),
                        textStyle = TextStyle(color = Tokens.palette.fg, fontSize = Tokens.FontSize.body),
                        cursorBrush = SolidColor(Tokens.palette.fg), keyboardOptions = KeyboardOptions.Default,
                    )
                }
            }
            LazyColumn(Modifier.fillMaxSize()) {
                items(shown, key = { it.first }) { (code, label) ->
                    Row(
                        Modifier.fillMaxWidth().defaultMinSize(minHeight = Tokens.Size.touchTarget + Tokens.Spacing.md).clickable { onPick(code) }.padding(horizontal = Tokens.Spacing.lg),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md),
                    ) {
                        Text(label, fontSize = Tokens.FontSize.body, color = Tokens.palette.fg, modifier = Modifier.weight(1f))
                        if (code == selection) CheckMark()
                    }
                }
            }
        }
    }
}

@Composable
internal fun ratingSourceTitle(source: RatingSource): String = stringResource(
    when (source) {
        RatingSource.Tmdb -> R.string.m_settings_rating_tmdb
        RatingSource.Imdb -> R.string.m_settings_rating_imdb
        RatingSource.Metacritic -> R.string.m_settings_rating_metacritic
        RatingSource.RottenTomatoes -> R.string.m_settings_rating_rt
    },
)

/** The score shown on posters: each choice with its logo. */
@Composable
fun RatingSourceScreen(selection: RatingSource, onPick: (RatingSource) -> Unit, onBack: () -> Unit) {
    TopBarScaffold(stringResource(R.string.profile_rating_source), onBack) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            RatingSource.entries.forEach { source ->
                Row(
                    Modifier.fillMaxWidth().defaultMinSize(minHeight = Tokens.Size.touchTarget + Tokens.Spacing.md).clickable { onPick(source) }.padding(horizontal = Tokens.Spacing.lg),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md),
                ) {
                    Box(Modifier.width(56.dp), contentAlignment = Alignment.CenterStart) { ProviderMark(source, value = 80.0, height = 18.dp) }
                    Text(ratingSourceTitle(source), fontSize = Tokens.FontSize.body, color = Tokens.palette.fg, modifier = Modifier.weight(1f))
                    if (source == selection) CheckMark()
                }
            }
        }
    }
}

/** Groups of the icon picker, in display order. */
enum class AppIconCategory(val title: Int) {
    Classic(R.string.m_icon_category_classic),
    Winter(R.string.m_icon_category_winter),
    Spring(R.string.m_icon_category_spring),
    Halloween(R.string.m_icon_category_halloween),
    Moments(R.string.m_icon_category_moments),
    Seasons(R.string.m_icon_category_seasons),
    Styles(R.string.m_icon_category_styles),
    Cinema(R.string.m_icon_category_cinema),
}

/**
 * App icons the person can choose from: one launcher alias of the manifest each.
 * The themed ones are built from `design/icon/themes` by `design/icon/build-themes.py`.
 * Never remove an alias once shipped: a phone using it would lose the app from its launcher.
 */
enum class AppIconChoice(val alias: String, val preview: Int, val title: Int, val category: AppIconCategory) {
    Light("IconLight", R.drawable.ic_icon_light, R.string.m_icon_light, AppIconCategory.Classic),
    Dark("IconDark", R.drawable.ic_icon_dark, R.string.m_icon_dark, AppIconCategory.Classic),
    Mono("IconMono", R.drawable.ic_icon_mono, R.string.m_icon_mono, AppIconCategory.Classic),
    Christmas("IconChristmas", R.drawable.ic_iconpreview_christmas, R.string.m_icon_theme_christmas, AppIconCategory.Winter),
    ChristmasTree("IconChristmasTree", R.drawable.ic_iconpreview_christmas_tree, R.string.m_icon_theme_christmas_tree, AppIconCategory.Winter),
    Gift("IconGift", R.drawable.ic_iconpreview_gift, R.string.m_icon_theme_gift, AppIconCategory.Winter),
    Gingerbread("IconGingerbread", R.drawable.ic_iconpreview_gingerbread, R.string.m_icon_theme_gingerbread, AppIconCategory.Winter),
    CandyCane("IconCandyCane", R.drawable.ic_iconpreview_candy_cane, R.string.m_icon_theme_candy_cane, AppIconCategory.Winter),
    UglySweater("IconUglySweater", R.drawable.ic_iconpreview_ugly_sweater, R.string.m_icon_theme_ugly_sweater, AppIconCategory.Winter),
    SnowGlobe("IconSnowGlobe", R.drawable.ic_iconpreview_snow_globe, R.string.m_icon_theme_snow_globe, AppIconCategory.Winter),
    NewYear("IconNewYear", R.drawable.ic_iconpreview_new_year, R.string.m_icon_theme_new_year, AppIconCategory.Winter),
    LunarNewYear("IconLunarNewYear", R.drawable.ic_iconpreview_lunar_new_year, R.string.m_icon_theme_lunar_new_year, AppIconCategory.Winter),
    Epiphany("IconEpiphany", R.drawable.ic_iconpreview_epiphany, R.string.m_icon_theme_epiphany, AppIconCategory.Winter),
    Valentine("IconValentine", R.drawable.ic_iconpreview_valentine, R.string.m_icon_theme_valentine, AppIconCategory.Spring),
    LoveLetter("IconLoveLetter", R.drawable.ic_iconpreview_love_letter, R.string.m_icon_theme_love_letter, AppIconCategory.Spring),
    Carnival("IconCarnival", R.drawable.ic_iconpreview_carnival, R.string.m_icon_theme_carnival, AppIconCategory.Spring),
    StPatrick("IconStPatrick", R.drawable.ic_iconpreview_st_patrick, R.string.m_icon_theme_st_patrick, AppIconCategory.Spring),
    EasterBunny("IconEasterBunny", R.drawable.ic_iconpreview_easter_bunny, R.string.m_icon_theme_easter_bunny, AppIconCategory.Spring),
    EasterEgg("IconEasterEgg", R.drawable.ic_iconpreview_easter_egg, R.string.m_icon_theme_easter_egg, AppIconCategory.Spring),
    AprilFools("IconAprilFools", R.drawable.ic_iconpreview_april_fools, R.string.m_icon_theme_april_fools, AppIconCategory.Spring),
    CherryBlossom("IconCherryBlossom", R.drawable.ic_iconpreview_cherry_blossom, R.string.m_icon_theme_cherry_blossom, AppIconCategory.Spring),
    BastilleDay("IconBastilleDay", R.drawable.ic_iconpreview_bastille_day, R.string.m_icon_theme_bastille_day, AppIconCategory.Spring),
    Pride("IconPride", R.drawable.ic_iconpreview_pride, R.string.m_icon_theme_pride, AppIconCategory.Spring),
    Pumpkin("IconPumpkin", R.drawable.ic_iconpreview_pumpkin, R.string.m_icon_theme_pumpkin, AppIconCategory.Halloween),
    Ghost("IconGhost", R.drawable.ic_iconpreview_ghost, R.string.m_icon_theme_ghost, AppIconCategory.Halloween),
    FullMoon("IconFullMoon", R.drawable.ic_iconpreview_full_moon, R.string.m_icon_theme_full_moon, AppIconCategory.Halloween),
    Slime("IconSlime", R.drawable.ic_iconpreview_slime, R.string.m_icon_theme_slime, AppIconCategory.Halloween),
    DiaDeMuertos("IconDiaDeMuertos", R.drawable.ic_iconpreview_dia_de_muertos, R.string.m_icon_theme_dia_de_muertos, AppIconCategory.Halloween),
    Vampire("IconVampire", R.drawable.ic_iconpreview_vampire, R.string.m_icon_theme_vampire, AppIconCategory.Halloween),
    SpiderWeb("IconSpiderWeb", R.drawable.ic_iconpreview_spider_web, R.string.m_icon_theme_spider_web, AppIconCategory.Halloween),
    Hanukkah("IconHanukkah", R.drawable.ic_iconpreview_hanukkah, R.string.m_icon_theme_hanukkah, AppIconCategory.Moments),
    Ramadan("IconRamadan", R.drawable.ic_iconpreview_ramadan, R.string.m_icon_theme_ramadan, AppIconCategory.Moments),
    Diwali("IconDiwali", R.drawable.ic_iconpreview_diwali, R.string.m_icon_theme_diwali, AppIconCategory.Moments),
    Birthday("IconBirthday", R.drawable.ic_iconpreview_birthday, R.string.m_icon_theme_birthday, AppIconCategory.Moments),
    MusicDay("IconMusicDay", R.drawable.ic_iconpreview_music_day, R.string.m_icon_theme_music_day, AppIconCategory.Moments),
    BackToSchool("IconBackToSchool", R.drawable.ic_iconpreview_back_to_school, R.string.m_icon_theme_back_to_school, AppIconCategory.Moments),
    Spring("IconSpring", R.drawable.ic_iconpreview_spring, R.string.m_icon_theme_spring, AppIconCategory.Seasons),
    Summer("IconSummer", R.drawable.ic_iconpreview_summer, R.string.m_icon_theme_summer, AppIconCategory.Seasons),
    IceCream("IconIceCream", R.drawable.ic_iconpreview_ice_cream, R.string.m_icon_theme_ice_cream, AppIconCategory.Seasons),
    Autumn("IconAutumn", R.drawable.ic_iconpreview_autumn, R.string.m_icon_theme_autumn, AppIconCategory.Seasons),
    Winter("IconWinter", R.drawable.ic_iconpreview_winter, R.string.m_icon_theme_winter, AppIconCategory.Seasons),
    Forest("IconForest", R.drawable.ic_iconpreview_forest, R.string.m_icon_theme_forest, AppIconCategory.Seasons),
    Ocean("IconOcean", R.drawable.ic_iconpreview_ocean, R.string.m_icon_theme_ocean, AppIconCategory.Seasons),
    Desert("IconDesert", R.drawable.ic_iconpreview_desert, R.string.m_icon_theme_desert, AppIconCategory.Seasons),
    NorthernLights("IconNorthernLights", R.drawable.ic_iconpreview_northern_lights, R.string.m_icon_theme_northern_lights, AppIconCategory.Seasons),
    Tropical("IconTropical", R.drawable.ic_iconpreview_tropical, R.string.m_icon_theme_tropical, AppIconCategory.Seasons),
    RainyDay("IconRainyDay", R.drawable.ic_iconpreview_rainy_day, R.string.m_icon_theme_rainy_day, AppIconCategory.Seasons),
    Neon("IconNeon", R.drawable.ic_iconpreview_neon, R.string.m_icon_theme_neon, AppIconCategory.Styles),
    AcidNeon("IconAcidNeon", R.drawable.ic_iconpreview_acid_neon, R.string.m_icon_theme_acid_neon, AppIconCategory.Styles),
    NeonSign("IconNeonSign", R.drawable.ic_iconpreview_neon_sign, R.string.m_icon_theme_neon_sign, AppIconCategory.Styles),
    Synthwave("IconSynthwave", R.drawable.ic_iconpreview_synthwave, R.string.m_icon_theme_synthwave, AppIconCategory.Styles),
    Cyberpunk("IconCyberpunk", R.drawable.ic_iconpreview_cyberpunk, R.string.m_icon_theme_cyberpunk, AppIconCategory.Styles),
    Glitch("IconGlitch", R.drawable.ic_iconpreview_glitch, R.string.m_icon_theme_glitch, AppIconCategory.Styles),
    Pixel("IconPixel", R.drawable.ic_iconpreview_pixel, R.string.m_icon_theme_pixel, AppIconCategory.Styles),
    Terminal("IconTerminal", R.drawable.ic_iconpreview_terminal, R.string.m_icon_theme_terminal, AppIconCategory.Styles),
    Gold("IconGold", R.drawable.ic_iconpreview_gold, R.string.m_icon_theme_gold, AppIconCategory.Styles),
    Holographic("IconHolographic", R.drawable.ic_iconpreview_holographic, R.string.m_icon_theme_holographic, AppIconCategory.Styles),
    Galaxy("IconGalaxy", R.drawable.ic_iconpreview_galaxy, R.string.m_icon_theme_galaxy, AppIconCategory.Styles),
    Blueprint("IconBlueprint", R.drawable.ic_iconpreview_blueprint, R.string.m_icon_theme_blueprint, AppIconCategory.Styles),
    PopArt("IconPopArt", R.drawable.ic_iconpreview_pop_art, R.string.m_icon_theme_pop_art, AppIconCategory.Styles),
    Bauhaus("IconBauhaus", R.drawable.ic_iconpreview_bauhaus, R.string.m_icon_theme_bauhaus, AppIconCategory.Styles),
    ArtDeco("IconArtDeco", R.drawable.ic_iconpreview_art_deco, R.string.m_icon_theme_art_deco, AppIconCategory.Styles),
    PaperCut("IconPaperCut", R.drawable.ic_iconpreview_paper_cut, R.string.m_icon_theme_paper_cut, AppIconCategory.Styles),
    Candy("IconCandy", R.drawable.ic_iconpreview_candy, R.string.m_icon_theme_candy, AppIconCategory.Styles),
    Lava("IconLava", R.drawable.ic_iconpreview_lava, R.string.m_icon_theme_lava, AppIconCategory.Styles),
    Popcorn("IconPopcorn", R.drawable.ic_iconpreview_popcorn, R.string.m_icon_theme_popcorn, AppIconCategory.Cinema),
    FilmStrip("IconFilmStrip", R.drawable.ic_iconpreview_film_strip, R.string.m_icon_theme_film_strip, AppIconCategory.Cinema),
    VhsTape("IconVhsTape", R.drawable.ic_iconpreview_vhs_tape, R.string.m_icon_theme_vhs_tape, AppIconCategory.Cinema),
    Clapperboard("IconClapperboard", R.drawable.ic_iconpreview_clapperboard, R.string.m_icon_theme_clapperboard, AppIconCategory.Cinema),
    RedCurtain("IconRedCurtain", R.drawable.ic_iconpreview_red_curtain, R.string.m_icon_theme_red_curtain, AppIconCategory.Cinema),
    Ticket("IconTicket", R.drawable.ic_iconpreview_ticket, R.string.m_icon_theme_ticket, AppIconCategory.Cinema),
    FlyingSaucer("IconFlyingSaucer", R.drawable.ic_iconpreview_flying_saucer, R.string.m_icon_theme_flying_saucer, AppIconCategory.Cinema),
    FilmNoir("IconFilmNoir", R.drawable.ic_iconpreview_film_noir, R.string.m_icon_theme_film_noir, AppIconCategory.Cinema),
    Cinema3d("IconCinema3d", R.drawable.ic_iconpreview_cinema_3d, R.string.m_icon_theme_cinema_3d, AppIconCategory.Cinema),
    Western("IconWestern", R.drawable.ic_iconpreview_western, R.string.m_icon_theme_western, AppIconCategory.Cinema);

    companion object {
        private fun component(context: Context, choice: AppIconChoice) = ComponentName(context.packageName, "${context.packageName}.${choice.alias}")

        fun current(context: Context): AppIconChoice = entries.firstOrNull {
            val state = context.packageManager.getComponentEnabledSetting(component(context, it))
            state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED || (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && it == Light)
        } ?: Light

        /** From a theme's id in `design/icon/themes` (`christmas_tree` is `ChristmasTree`). */
        fun ofTheme(id: String): AppIconChoice? {
            val name = id.split('_').joinToString("") { part -> part.replaceFirstChar { it.uppercaseChar() } }
            return entries.firstOrNull { it.name == name }
        }

        /** Whether an icon was ever set: until then every alias is as the manifest declares it. */
        fun wasPicked(context: Context): Boolean = entries.any {
            context.packageManager.getComponentEnabledSetting(component(context, it)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        }

        /** Enables the new alias first so the launcher never has none; only touches the aliases that are not already off. */
        fun select(context: Context, choice: AppIconChoice) {
            val pm = context.packageManager
            pm.setComponentEnabledSetting(component(context, choice), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
            entries.filter { it != choice }.forEach {
                val state = pm.getComponentEnabledSetting(component(context, it))
                val on = state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED || (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && it == Light)
                if (on) pm.setComponentEnabledSetting(component(context, it), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
            }
        }
    }
}

@Composable
fun AppIconScreen(onOpenEvents: () -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    var current by remember { mutableStateOf(AppIconChoice.current(context)) }
    var automatic by remember { mutableStateOf(AppIconSettings.isAutomatic(context)) }
    TopBarScaffold(stringResource(R.string.m_settings_app_icon), onBack) {
        AppIconGrid {
            fullWidth("automatic") {
                Column(verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm)) {
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(Tokens.Radius.md)).background(Tokens.palette.card)) {
                        SwitchRow(Icons.Outlined.Event, stringResource(R.string.m_icon_default), automatic) {
                            automatic = it
                            current = AppIconSettings.setAutomatic(context, it)
                        }
                        if (automatic) NavRow(Icons.Outlined.Celebration, stringResource(R.string.m_icon_events), onClick = onOpenEvents)
                    }
                    Text(stringResource(R.string.m_icon_footer), fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg, modifier = Modifier.padding(horizontal = Tokens.Spacing.xs))
                }
            }
            fullWidth("fixed") {
                Text(
                    stringResource(R.string.m_icon_fixed), fontSize = Tokens.FontSize.title3, fontWeight = FontWeight.SemiBold, color = Tokens.palette.fg,
                    modifier = Modifier.padding(top = Tokens.Spacing.md).semantics { heading() },
                )
            }
            allIcons(current) { choice ->
                AppIconSettings.pick(context, choice)
                automatic = false
                current = choice
            }
        }
    }
}

/** The days of the automatic mode, soonest first, each with the icon it gets. */
@Composable
fun AppIconEventsScreen(onOpen: (String) -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    val events = remember { AppIconSettings.calendar(context).upcoming(LocalDate.now(), AppIconSettings.region) }
    val locale = LocalConfiguration.current.locales[0]
    val format = remember(locale) { DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "dMMMM"), locale) }
    TopBarScaffold(stringResource(R.string.m_icon_events), onBack) {
        LazyColumn(Modifier.fillMaxSize()) {
            item {
                Text(
                    stringResource(R.string.m_icon_events_footer), fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg,
                    modifier = Modifier.padding(horizontal = Tokens.Spacing.lg, vertical = Tokens.Spacing.sm),
                )
            }
            items(events, key = { it.event.id }) { (event, first, last) ->
                Row(
                    Modifier.fillMaxWidth().clickable { onOpen(event.id) }.padding(horizontal = Tokens.Spacing.lg, vertical = Tokens.Spacing.sm),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.md),
                ) {
                    AppIconImage(AppIconSettings.iconFor(context, event), 48.dp)
                    Column(Modifier.weight(1f)) {
                        Text(eventTitle(event.id), fontSize = Tokens.FontSize.body, color = Tokens.palette.fg)
                        Text(
                            if (first == last) first.format(format) else "${first.format(format)} – ${last.format(format)}",
                            fontSize = Tokens.FontSize.footnote, color = Tokens.palette.mutedFg,
                        )
                    }
                }
            }
        }
    }
}

/** The icon of one day: the suggested ones and the usual icon first, then all of them. */
@Composable
fun AppIconEventScreen(eventId: String, onBack: () -> Unit) {
    val context = LocalContext.current
    val event = remember(eventId) { AppIconSettings.calendar(context).upcoming(LocalDate.now(), AppIconSettings.region).firstOrNull { it.event.id == eventId }?.event }
    var selection by remember(eventId) { mutableStateOf(event?.let { AppIconSettings.iconFor(context, it) }) }
    TopBarScaffold(eventTitle(eventId), onBack) {
        if (event == null) return@TopBarScaffold
        val pick = { choice: AppIconChoice? ->
            AppIconSettings.setIconFor(context, event, choice)
            selection = choice
        }
        AppIconGrid {
            sectionTitle("suggested", R.string.m_icon_suggested)
            items(event.icons.mapNotNull { AppIconChoice.ofTheme(it) }, key = { "suggested ${it.alias}" }, contentType = { "icon" }) { choice ->
                AppIconCell(choice, stringResource(choice.title), choice == selection) { pick(choice) }
            }
            item(key = "usual", contentType = "icon") { AppIconCell(null, stringResource(R.string.m_icon_usual), selection == null) { pick(null) } }
            allIcons(selection, pick)
        }
    }
}

@Composable
private fun eventTitle(id: String): String = LocalContext.current.stringByName("m_icon_event_$id") ?: id

/** Columns widen with the text size, or the names are cut. */
@Composable
private fun AppIconGrid(content: LazyGridScope.() -> Unit) = LazyVerticalGrid(
    GridCells.Adaptive(88.dp * LocalDensity.current.fontScale.coerceIn(1f, 1.7f)), Modifier.fillMaxSize(), contentPadding = PaddingValues(Tokens.Spacing.lg),
    horizontalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm), verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.sm), content = content,
)

private fun LazyGridScope.fullWidth(key: String, content: @Composable () -> Unit) =
    item(key = key, span = { GridItemSpan(maxLineSpan) }, contentType = key) { content() }

private fun LazyGridScope.sectionTitle(key: String, title: Int) = item(key = key, span = { GridItemSpan(maxLineSpan) }, contentType = "header") {
    Text(
        stringResource(title), fontSize = Tokens.FontSize.headline, fontWeight = FontWeight.SemiBold, color = Tokens.palette.fg,
        modifier = Modifier.padding(top = Tokens.Spacing.sm).semantics { heading() },
    )
}

/** Every icon, by category. */
private fun LazyGridScope.allIcons(selection: AppIconChoice?, onPick: (AppIconChoice) -> Unit) = AppIconCategory.entries.forEach { category ->
    sectionTitle(category.name, category.title)
    items(AppIconChoice.entries.filter { it.category == category }, key = { it.alias }, contentType = { "icon" }) { choice ->
        AppIconCell(choice, stringResource(choice.title), choice == selection) { onPick(choice) }
    }
}

/** An icon as on the home screen; without a choice, the standard one. */
@Composable
private fun AppIconImage(choice: AppIconChoice?, size: Dp) {
    val shape = RoundedCornerShape(size * 0.23f)
    Image(painterResource((choice ?: AppIconChoice.Light).preview), null, Modifier.size(size).clip(shape).border(BorderStroke(1.dp, Tokens.palette.border), shape))
}

@Composable
private fun AppIconCell(choice: AppIconChoice?, title: String, selected: Boolean, onClick: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(Tokens.Radius.md)).selectable(selected, role = Role.RadioButton, onClick = onClick).padding(vertical = Tokens.Spacing.sm),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Tokens.Spacing.xs),
    ) {
        Box(Modifier.border(BorderStroke(2.dp, if (selected) Tokens.palette.fg else Color.Transparent), RoundedCornerShape(19.dp)).padding(4.dp)) { AppIconImage(choice, 64.dp) }
        Text(
            title, fontSize = Tokens.FontSize.footnote, color = if (selected) Tokens.palette.fg else Tokens.palette.mutedFg,
            textAlign = TextAlign.Center, maxLines = if (LocalDensity.current.fontScale > 1.3f) 3 else 2, overflow = TextOverflow.Ellipsis,
        )
    }
}

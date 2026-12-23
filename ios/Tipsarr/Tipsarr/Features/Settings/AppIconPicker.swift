import SwiftUI

/// Groups of the picker, in display order.
enum AppIconCategory: String, CaseIterable, Identifiable {
    case classic, winter, spring, halloween, moments, seasons, styles, cinema

    var id: Self { self }

    var title: LText {
        switch self {
        case .classic: "m.icon.category.classic"
        case .winter: "m.icon.category.winter"
        case .spring: "m.icon.category.spring"
        case .halloween: "m.icon.category.halloween"
        case .moments: "m.icon.category.moments"
        case .seasons: "m.icon.category.seasons"
        case .styles: "m.icon.category.styles"
        case .cinema: "m.icon.category.cinema"
        }
    }

    var icons: [AppIconChoice] {
        switch self {
        case .classic: [.light, .dark, .mono]
        case .winter: [.christmas, .christmasTree, .gift, .gingerbread, .candyCane, .uglySweater, .snowGlobe, .newYear, .lunarNewYear, .epiphany]
        case .spring: [.valentine, .loveLetter, .carnival, .stPatrick, .easterBunny, .easterEgg, .aprilFools, .cherryBlossom, .bastilleDay, .pride]
        case .halloween: [.pumpkin, .ghost, .fullMoon, .slime, .diaDeMuertos, .vampire, .spiderWeb]
        case .moments: [.hanukkah, .ramadan, .diwali, .birthday, .musicDay, .backToSchool]
        case .seasons: [.spring, .summer, .iceCream, .autumn, .winter, .forest, .ocean, .desert, .northernLights, .tropical, .rainyDay]
        case .styles: [.neon, .acidNeon, .neonSign, .synthwave, .cyberpunk, .glitch, .pixel, .terminal, .gold, .holographic, .galaxy, .blueprint, .popArt, .bauhaus, .artDeco, .paperCut, .candy, .lava]
        case .cinema: [.popcorn, .filmStrip, .vhsTape, .clapperboard, .redCurtain, .ticket, .flyingSaucer, .filmNoir, .cinema3d, .western]
        }
    }
}

/// App icons the person can choose from. The themed ones are built from `design/icon/themes` by `design/icon/build-themes.py`;
/// each needs its alternate icon set in the asset catalog and its name in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case light, dark, mono
    case christmas, christmasTree, gift, gingerbread, candyCane, uglySweater, snowGlobe, newYear, lunarNewYear, epiphany
    case valentine, loveLetter, carnival, stPatrick, easterBunny, easterEgg, aprilFools, cherryBlossom, bastilleDay, pride
    case pumpkin, ghost, fullMoon, slime, diaDeMuertos, vampire, spiderWeb
    case hanukkah, ramadan, diwali, birthday, musicDay, backToSchool
    case spring, summer, iceCream, autumn, winter, forest, ocean, desert, northernLights, tropical, rainyDay
    case neon, acidNeon, neonSign, synthwave, cyberpunk, glitch, pixel, terminal, gold, holographic, galaxy, blueprint, popArt, bauhaus, artDeco, paperCut, candy, lava
    case popcorn, filmStrip, vhsTape, clapperboard, redCurtain, ticket, flyingSaucer, filmNoir, cinema3d, western

    var id: Self { self }

    private var assetSuffix: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// Name of the alternate icon set.
    var iconName: String { "AppIcon" + assetSuffix }

    /// From a theme's id in `design/icon/themes` (`christmas_tree` is `.christmasTree`).
    init?(themeID: String) {
        let parts = themeID.split(separator: "_")
        guard let first = parts.first else { return nil }
        let rest = parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }
        self.init(rawValue: String(first) + rest.joined())
    }

    var preview: String { "IconPreview" + assetSuffix }

    var title: LText {
        switch self {
        case .light: "m.icon.light"
        case .dark: "m.icon.dark"
        case .mono: "m.icon.mono"
        case .christmas: "m.icon.theme.christmas"
        case .christmasTree: "m.icon.theme.christmas_tree"
        case .gift: "m.icon.theme.gift"
        case .gingerbread: "m.icon.theme.gingerbread"
        case .candyCane: "m.icon.theme.candy_cane"
        case .uglySweater: "m.icon.theme.ugly_sweater"
        case .snowGlobe: "m.icon.theme.snow_globe"
        case .newYear: "m.icon.theme.new_year"
        case .lunarNewYear: "m.icon.theme.lunar_new_year"
        case .epiphany: "m.icon.theme.epiphany"
        case .valentine: "m.icon.theme.valentine"
        case .loveLetter: "m.icon.theme.love_letter"
        case .carnival: "m.icon.theme.carnival"
        case .stPatrick: "m.icon.theme.st_patrick"
        case .easterBunny: "m.icon.theme.easter_bunny"
        case .easterEgg: "m.icon.theme.easter_egg"
        case .aprilFools: "m.icon.theme.april_fools"
        case .cherryBlossom: "m.icon.theme.cherry_blossom"
        case .bastilleDay: "m.icon.theme.bastille_day"
        case .pride: "m.icon.theme.pride"
        case .pumpkin: "m.icon.theme.pumpkin"
        case .ghost: "m.icon.theme.ghost"
        case .fullMoon: "m.icon.theme.full_moon"
        case .slime: "m.icon.theme.slime"
        case .diaDeMuertos: "m.icon.theme.dia_de_muertos"
        case .vampire: "m.icon.theme.vampire"
        case .spiderWeb: "m.icon.theme.spider_web"
        case .hanukkah: "m.icon.theme.hanukkah"
        case .ramadan: "m.icon.theme.ramadan"
        case .diwali: "m.icon.theme.diwali"
        case .birthday: "m.icon.theme.birthday"
        case .musicDay: "m.icon.theme.music_day"
        case .backToSchool: "m.icon.theme.back_to_school"
        case .spring: "m.icon.theme.spring"
        case .summer: "m.icon.theme.summer"
        case .iceCream: "m.icon.theme.ice_cream"
        case .autumn: "m.icon.theme.autumn"
        case .winter: "m.icon.theme.winter"
        case .forest: "m.icon.theme.forest"
        case .ocean: "m.icon.theme.ocean"
        case .desert: "m.icon.theme.desert"
        case .northernLights: "m.icon.theme.northern_lights"
        case .tropical: "m.icon.theme.tropical"
        case .rainyDay: "m.icon.theme.rainy_day"
        case .neon: "m.icon.theme.neon"
        case .acidNeon: "m.icon.theme.acid_neon"
        case .neonSign: "m.icon.theme.neon_sign"
        case .synthwave: "m.icon.theme.synthwave"
        case .cyberpunk: "m.icon.theme.cyberpunk"
        case .glitch: "m.icon.theme.glitch"
        case .pixel: "m.icon.theme.pixel"
        case .terminal: "m.icon.theme.terminal"
        case .gold: "m.icon.theme.gold"
        case .holographic: "m.icon.theme.holographic"
        case .galaxy: "m.icon.theme.galaxy"
        case .blueprint: "m.icon.theme.blueprint"
        case .popArt: "m.icon.theme.pop_art"
        case .bauhaus: "m.icon.theme.bauhaus"
        case .artDeco: "m.icon.theme.art_deco"
        case .paperCut: "m.icon.theme.paper_cut"
        case .candy: "m.icon.theme.candy"
        case .lava: "m.icon.theme.lava"
        case .popcorn: "m.icon.theme.popcorn"
        case .filmStrip: "m.icon.theme.film_strip"
        case .vhsTape: "m.icon.theme.vhs_tape"
        case .clapperboard: "m.icon.theme.clapperboard"
        case .redCurtain: "m.icon.theme.red_curtain"
        case .ticket: "m.icon.theme.ticket"
        case .flyingSaucer: "m.icon.theme.flying_saucer"
        case .filmNoir: "m.icon.theme.film_noir"
        case .cinema3d: "m.icon.theme.cinema_3d"
        case .western: "m.icon.theme.western"
        }
    }
}

struct AppIconPicker: View {
    @State private var icons = AppIconManager.shared
    @Environment(ToastCenter.self) private var toast

    var body: some View {
        ScrollView {
            automatic
            Text("m.icon.fixed")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Tokens.palette.fg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            // The standard icon looks like the light one.
            AppIconGrid { AppIconSections(selection: icons.current ?? .light, onPick: select) }
        }
        .contentMargins(Tokens.Spacing.lg, for: .scrollContent)
        .readableColumn()
        .background(Tokens.palette.bg)
        .navigationTitle("m.settings.app_icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var automatic: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.sm) {
            VStack(spacing: 0) {
                Toggle(isOn: Binding(get: { icons.isAutomatic }, set: { on in Task { await setAutomatic(on) } })) {
                    Text("m.icon.default").foregroundStyle(Tokens.palette.fg)
                }
                .padding(Tokens.Spacing.md)
                if icons.isAutomatic {
                    Divider().padding(.leading, Tokens.Spacing.md)
                    NavigationLink { AppIconEventsView() } label: {
                        HStack {
                            Text("m.icon.events").foregroundStyle(Tokens.palette.fg)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Tokens.palette.mutedFg)
                        }
                        .padding(Tokens.Spacing.md)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Tokens.palette.card, in: .rect(cornerRadius: Tokens.Radius.md))
            Group {
                Text("m.icon.footer")
                Text("m.icon.footer_ios")
            }
            .font(.footnote)
            .foregroundStyle(Tokens.palette.mutedFg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, Tokens.Spacing.lg)
    }

    private func select(_ choice: AppIconChoice) {
        Task {
            do { try await icons.select(choice) } catch { toast.show(error.localizedDescription, kind: .error) }
        }
    }

    private func setAutomatic(_ on: Bool) async {
        do { try await icons.setAutomatic(on) } catch { toast.show(error.localizedDescription, kind: .error) }
    }
}

/// The days of the automatic mode, soonest first, each with the icon it gets.
private struct AppIconEventsView: View {
    @State private var icons = AppIconManager.shared

    var body: some View {
        List {
            Section {
                ForEach(icons.calendar?.upcoming(region: icons.region) ?? []) { item in
                    NavigationLink { AppIconEventPicker(event: item.event) } label: {
                        HStack(spacing: Tokens.Spacing.md) {
                            AppIconImage(preview: icons.icon(for: item.event)?.preview, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.event.title).foregroundStyle(Tokens.palette.fg)
                                Group {
                                    if item.last == item.first {
                                        Text(item.first, format: .dateTime.day().month(.wide))
                                    } else {
                                        Text(item.first..<item.last, format: .interval.day().month(.wide))
                                    }
                                }
                                .font(.footnote)
                                .foregroundStyle(Tokens.palette.mutedFg)
                            }
                        }
                    }
                }
            } footer: {
                Text("m.icon.events_footer")
            }
        }
        .scrollContentBackground(.hidden)
        .readableColumn()
        .background(Tokens.palette.bg)
        .navigationTitle("m.icon.events")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The icon of one day: the suggested ones and the usual icon first, then all of them.
private struct AppIconEventPicker: View {
    let event: AppIconCalendar.Event

    @State private var icons = AppIconManager.shared
    @Environment(ToastCenter.self) private var toast

    var body: some View {
        let selection = icons.icon(for: event)
        ScrollView {
            AppIconGrid {
                Section {
                    ForEach(event.icons.compactMap(AppIconChoice.init(themeID:))) { choice in
                        AppIconCell(preview: choice.preview, title: choice.title, isSelected: selection == choice) { pick(choice) }
                    }
                    AppIconCell(preview: nil, title: "m.icon.usual", isSelected: selection == nil) { pick(nil) }
                } header: {
                    AppIconHeader(title: "m.icon.suggested")
                }
                AppIconSections(selection: selection, onPick: pick)
            }
        }
        .contentMargins(Tokens.Spacing.lg, for: .scrollContent)
        .readableColumn()
        .background(Tokens.palette.bg)
        .navigationTitle(Text(event.title))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ choice: AppIconChoice?) {
        Task {
            do { try await icons.setIcon(choice, for: event) } catch { toast.show(error.localizedDescription, kind: .error) }
        }
    }
}

private extension AppIconCalendar.Event {
    var title: LText { LText(stringLiteral: "m.icon.event.\(id)") }
}

private struct AppIconGrid<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 150 : 84), spacing: Tokens.Spacing.md, alignment: .top)], alignment: .leading, spacing: Tokens.Spacing.lg) {
            content
        }
    }
}

/// Every icon, by category.
private struct AppIconSections: View {
    let selection: AppIconChoice?
    let onPick: @MainActor (AppIconChoice) -> Void

    var body: some View {
        ForEach(AppIconCategory.allCases) { category in
            Section {
                ForEach(category.icons) { choice in
                    AppIconCell(preview: choice.preview, title: choice.title, isSelected: selection == choice) { onPick(choice) }
                }
            } header: {
                AppIconHeader(title: category.title)
            }
        }
    }
}

private struct AppIconHeader: View {
    let title: LText

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(Tokens.palette.fg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Tokens.Spacing.sm)
            .accessibilityAddTraits(.isHeader)
    }
}

/// An icon as on the home screen; without a preview, the standard one.
private struct AppIconImage: View {
    let preview: String?
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
        Image(preview ?? "IconPreviewDefault")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Tokens.palette.border) }
            .accessibilityHidden(true)
    }
}

private struct AppIconCell: View {
    let preview: String?
    let title: LText
    let isSelected: Bool
    let action: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: Tokens.Spacing.sm) {
                AppIconImage(preview: preview, size: 64)
                    .padding(4)
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(Tokens.palette.fg, lineWidth: 2)
                        }
                    }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(isSelected ? Tokens.palette.fg : Tokens.palette.mutedFg)
                    .multilineTextAlignment(.center)
                    .lineLimit(textSize.isAccessibilitySize ? nil : 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

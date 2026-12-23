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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: Tokens.Spacing.md, alignment: .top)], alignment: .leading, spacing: Tokens.Spacing.lg) {
                ForEach(AppIconCategory.allCases) { category in
                    Section {
                        ForEach(category.icons) { choice in
                            Button { Task { await select(choice) } } label: { cell(choice) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(shown == choice ? .isSelected : [])
                        }
                    } header: {
                        Text(category.title)
                            .font(.headline)
                            .foregroundStyle(Tokens.palette.fg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, Tokens.Spacing.sm)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
        }
        .contentMargins(Tokens.Spacing.lg, for: .scrollContent)
        .readableColumn()
        .background(Tokens.palette.bg)
        .navigationTitle("m.settings.app_icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The standard icon looks like the light one.
    private var shown: AppIconChoice { icons.current ?? .light }

    private var automatic: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.sm) {
            Toggle(isOn: Binding(get: { icons.isAutomatic }, set: { on in Task { await setAutomatic(on) } })) {
                Text("m.icon.default").foregroundStyle(Tokens.palette.fg)
            }
            .padding(Tokens.Spacing.md)
            .background(Tokens.palette.card, in: .rect(cornerRadius: Tokens.Radius.md))
            Group {
                Text("m.icon.footer")
                Text("m.icon.footer_ios")
            }
            .font(.footnote)
            .foregroundStyle(Tokens.palette.mutedFg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, Tokens.Spacing.sm)
    }

    private func cell(_ choice: AppIconChoice) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return VStack(spacing: Tokens.Spacing.sm) {
            Image(choice.preview)
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Tokens.palette.border) }
                .padding(4)
                .overlay {
                    if shown == choice {
                        RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(Tokens.palette.fg, lineWidth: 2)
                    }
                }
            Text(choice.title)
                .font(.caption)
                .foregroundStyle(shown == choice ? Tokens.palette.fg : Tokens.palette.mutedFg)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func select(_ choice: AppIconChoice) async {
        do {
            try await icons.select(choice)
        } catch {
            toast.show(error.localizedDescription, kind: .error)
        }
    }

    private func setAutomatic(_ on: Bool) async {
        do {
            try await icons.setAutomatic(on)
        } catch {
            toast.show(error.localizedDescription, kind: .error)
        }
    }
}

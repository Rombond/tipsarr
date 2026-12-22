import SwiftUI

/// Layout kind of a screen's content area, from its own width (a screen can sit in a sidebar window,
/// a split view column or a narrow window).
enum ContentWidth {
    case compact, regular, wide

    init(_ width: CGFloat) {
        self = width < 620 ? .compact : (width < 900 ? .regular : .wide)
    }
}


/// Background level of a column of a split view: each column of a `NavigationSplitView` has its own, so the columns read
/// as separate surfaces (primary for the content, secondary and tertiary for the columns before it).
enum ColumnTier {
    case primary, secondary, tertiary

    var color: Color {
        switch self {
        case .primary: Tokens.palette.bg
        case .secondary: Color.dynamic(light: 0xF5F5F5FF, dark: 0x171717FF)
        case .tertiary: Color.dynamic(light: 0xEBEBEBFF, dark: 0x262626FF)
        }
    }
}

extension View {
    /// The background of a column, also under the bars: the container background keeps the navigation bar and the
    /// system tab bar area the same colour as the column instead of the window's black.
    func columnBackground(_ tier: ColumnTier) -> some View {
        background(tier.color)
            .containerBackground(tier.color, for: .navigation)
    }
}

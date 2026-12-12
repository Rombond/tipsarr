import SwiftUI

/// The horizontal hinge of an iPhone Duo half folded like a laptop: content above `top`, controls below `bottom`
/// (window coordinates, margins included).
struct LaptopFold: Equatable {
    var top: CGFloat
    var bottom: CGFloat
}

enum FoldInfo {
    /// The fold of a Duo held sideways and half folded (laptop posture): a horizontal division region that is active.
    /// Lying flat the region is inactive, and held upright the hinge is vertical, so both give nil.
    static func laptopFold(_ proxy: GeometryProxy) -> LaptopFold? {
        guard #available(iOS 27.1, *) else { return nil }
        for region in proxy.reservedRegions(kind: .division) where region.isActive && region.frame.width > region.frame.height && region.frame.height > 0 {
            return LaptopFold(top: region.frame.minY - region.margins.top, bottom: region.frame.maxY + region.margins.bottom)
        }
        return nil
    }
}

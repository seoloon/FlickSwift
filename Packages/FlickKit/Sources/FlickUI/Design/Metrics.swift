import SwiftUI
import FlickCore

/// Layout tokens (`--gutter`, `--poster-w`…). 1 rem = 16 pt on desktop.
struct Metrics: Hashable, Sendable {
    var gutter: Double
    var pageTop: Double
    var posterWidth: Double
    var thumbWidth: Double
    var cardGap: Double
    var sidebarWidth: Double
    var sidebarCollapsedWidth: Double
    /// Where screens start: right of the sidebar (heroes bleed under it).
    var contentLeft: Double
    /// Featured carousel height: `max(heroMinHeight, heroFraction x the screen)`.
    var heroFraction: Double = 0.74
    var heroMinHeight: Double = 544
    /// Flick Frame factor the lengths were multiplied by (radii follow it).
    var scale: Double = 1

    /// `--radius: 0.875rem`; the others derive from it as in index.css.
    static let baseRadius: Double = 14
    var radiusSM: Double { Self.baseRadius * 0.6 * scale }
    var radiusMD: Double { Self.baseRadius * 0.8 * scale }
    var radiusLG: Double { Self.baseRadius * scale }
    var radiusXL: Double { Self.baseRadius * 1.4 * scale }
    var radius2XL: Double { Self.baseRadius * 1.8 * scale }
    var radius3XL: Double { Self.baseRadius * 2.2 * scale }
    var radius4XL: Double { Self.baseRadius * 2.6 * scale }

    static let desktop = Metrics(gutter: 56, pageTop: 64, posterWidth: 168, thumbWidth: 320, cardGap: 24,
                                 sidebarWidth: 248, sidebarCollapsedWidth: 90.4, contentLeft: 248)
    static let desktopCompact = Metrics(gutter: 56, pageTop: 64, posterWidth: 144, thumbWidth: 272, cardGap: 18,
                                        sidebarWidth: 248, sidebarCollapsedWidth: 90.4, contentLeft: 248)
    /// Phone layout (this plan's choice); no sidebar.
    static let phone = Metrics(gutter: 20, pageTop: 16, posterWidth: 116, thumbWidth: 248, cardGap: 12,
                               sidebarWidth: 0, sidebarCollapsedWidth: 0, contentLeft: 0,
                               heroFraction: 0.64, heroMinHeight: 480)

    /// Flick Frame (`:root.frame`), in 16 pt rems. The tvOS interim shell
    /// uses it until chantier 4 scales the whole frame for the sofa.
    static let frame = Metrics(gutter: 72, pageTop: 112, posterWidth: 184, thumbWidth: 336, cardGap: 32,
                               sidebarWidth: 0, sidebarCollapsedWidth: 0, contentLeft: 0)

    /// `frame` with every length multiplied by `scale`.
    static func frame(scale: CGFloat) -> Metrics {
        let k = Double(scale), b: Metrics = Self.frame
        var m = Metrics(gutter: b.gutter * k, pageTop: b.pageTop * k, posterWidth: b.posterWidth * k,
                        thumbWidth: b.thumbWidth * k, cardGap: b.cardGap * k,
                        sidebarWidth: b.sidebarWidth * k, sidebarCollapsedWidth: b.sidebarCollapsedWidth * k,
                        contentLeft: b.contentLeft * k, heroFraction: b.heroFraction,
                        heroMinHeight: b.heroMinHeight * k, scale: k)
        #if os(tvOS)
        // A television's own margins, not the desktop window's (author, 2026-11-28):
        // the desktop Frame gave 92 pt sides, 6.6 posters a row and titles 203 pt
        // down (its `pageTop` plus the system's 60 pt). Swiftfin's 60 pt edge,
        // about 8 posters a row; pages lay out on the whole screen (`FrameShell`).
        m.gutter = 60
        m.pageTop = 140
        m.posterWidth = 200
        m.thumbWidth = 364
        m.cardGap = 32
        #endif
        return m
    }

    static func desktop(_ density: Density) -> Metrics {
        density == .compact ? Self.desktopCompact : Self.desktop
    }
}

extension EnvironmentValues {
    @Entry var metrics: Metrics = .desktop
}

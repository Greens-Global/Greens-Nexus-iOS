//
//  DesignTokens.swift
//  NexusiOS
//
//  Design tokens from the "Nexus iOS — Native Light & Dark" canvas.
//  Every colour is light/dark aware via UIColor dynamic providers, so
//  views just use `Color.nx.card` etc. and get the right theme for free.
//

import SwiftUI
import UIKit

// MARK: - Colours

extension Color {
    /// Nexus palette. `Color.nx.brand`, `Color.nx.card`, …
    static let nx = NXColors()
}

struct NXColors {
    // Brand (green) — brightens on dark so it holds contrast on black
    let brand        = Color(light: "#2D6B3F", dark: "#3F9A5A")
    let brandTint    = Color(lightRGBA: (45, 107, 63, 0.12), darkRGBA: (63, 154, 90, 0.22))

    // Grounds
    let bg           = Color(light: "#FFFFFF", dark: "#000000")
    let card         = Color(light: "#F5F5F7", dark: "#1C1C1E")
    let cardRaised   = Color(light: "#F2F2F7", dark: "#2C2C2E")
    let line         = Color(light: "#E5E5EA", dark: "#3A3A3C")

    // Text
    let ink          = Color(light: "#1C1C1E", dark: "#F5F5F7")
    let ink2         = Color(light: "#3A3A3C", dark: "#D1D1D6")
    let dim          = Color(light: "#6E6E73", dark: "#A1A1A6")
    let faint        = Color(light: "#8E8E93", dark: "#8E8E93")
    let chevron      = Color(light: "#C7C7CC", dark: "#48484A")

    // Selected chip (inverts between themes)
    let selected     = Color(light: "#1C1C1E", dark: "#F5F5F7")
    let selectedInk  = Color(light: "#FFFFFF", dark: "#1C1C1E")

    // Semantic (Apple system colours, dark variants)
    let red          = Color(light: "#FF3B30", dark: "#FF453A")
    let orange       = Color(light: "#FF9500", dark: "#FF9F0A")
    let green        = Color(light: "#34C759", dark: "#30D158")
    let gray4        = Color(light: "#D1D1D6", dark: "#48484A")

    // Tinted tiles: background + foreground pairs
    let blueBg       = Color(light: "#E8F0FE", dark: "#15233F")
    let blueInk      = Color(light: "#2F6FE4", dark: "#6AA6FF")
    let redBg        = Color(light: "#FDEAEA", dark: "#3B1719")
    let redInk       = Color(light: "#C62828", dark: "#FF6B6B")
    let orangeBg     = Color(light: "#FFF3E0", dark: "#3A2810")
    let orangeInk    = Color(light: "#C25E00", dark: "#FFB86B")
    let greenBg      = Color(light: "#E9F6EE", dark: "#12301D")
    let greenInk     = Color(light: "#1F8A4C", dark: "#4ADE80")

    // Module icon fills (same in both themes)
    let modTasks     = Color(hex: "#2F6FE4")
    let modTickets   = Color(hex: "#E5484D")
    let modItems     = Color(hex: "#E8930C")
    let modDocs      = Color(hex: "#AF52DE")
    let modFiles     = Color(hex: "#5856D6")
    let modPeople    = Color(hex: "#1F8A4C")
    let modWorkflows = Color(hex: "#0F9D8A")
    let modCreds     = Color(hex: "#636366")
    let modWorkday   = Color(hex: "#FF7A33")

    // Priority (the app's TaskPriority from Modules/Tasks/TaskModels.swift)
    func priority(_ p: TaskPriority) -> Color {
        switch p {
        case .urgent: return red
        case .high:   return orange
        case .medium: return faint
        case .low:    return chevron
        }
    }
}

// MARK: - Gradients

extension LinearGradient {
    /// Hero card / sign-in background.
    @MainActor static var nxHero: LinearGradient {
        LinearGradient(
            colors: [Color(hex: "#3F8A55"), Color.nx.brand, Color(hex: "#1C4D2D")],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Radii, spacing, type

enum NXRadius {
    static let chip: CGFloat = 17
    static let tile: CGFloat = 18
    static let card: CGFloat = 18
    static let hero: CGFloat = 24
    static let sheet: CGFloat = 36
    static let bar: CGFloat = 33
}

enum NXSpace {
    static let gutter: CGFloat = 20   // screen side padding
    static let cardPad: CGFloat = 14
    static let gap: CGFloat = 10
    static let section: CGFloat = 22
    static let barInset: CGFloat = 16 // floating tab bar inset from edges
    static let barBottomPad: CGFloat = 120 // scroll content padding under the bar
}

enum NXType {
    static let largeTitle = Font.system(size: 30, weight: .heavy)   // tracking -1
    static let title      = Font.system(size: 20, weight: .bold)    // tracking -0.4
    static let heading    = Font.system(size: 17, weight: .bold)
    static let body       = Font.system(size: 16, weight: .semibold)
    static let bodyRegular = Font.system(size: 16, weight: .regular)
    static let meta       = Font.system(size: 13, weight: .regular)
    static let caption    = Font.system(size: 12, weight: .medium)
    static let chip       = Font.system(size: 13, weight: .semibold)
    static let tab        = Font.system(size: 10, weight: .medium)
    static let stat       = Font.system(size: 22, weight: .heavy)
    static let timer      = Font.system(size: 46, weight: .heavy).monospacedDigit()
}

// MARK: - Glass surface (iOS 26 Liquid Glass, material fallback below)

struct GlassSurface: ViewModifier {
    var shape: AnyShape = AnyShape(Capsule())
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.14), radius: 15, y: 10)
        }
    }
}

extension View {
    func nxGlass<S: Shape>(_ shape: S = Capsule()) -> some View {
        modifier(GlassSurface(shape: AnyShape(shape)))
    }
    /// Standard card: tinted fill, 18pt radius, no border, no shadow.
    func nxCard() -> some View {
        self.padding(NXSpace.cardPad)
            .background(Color.nx.card, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
    }
}

// MARK: - Hex / dynamic colour helpers

extension Color {
    init(hex: String) {
        let c = UIColor(hex: hex)
        self.init(uiColor: c)
    }
    init(light: String, dark: String) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
    init(lightRGBA l: (CGFloat, CGFloat, CGFloat, CGFloat), darkRGBA d: (CGFloat, CGFloat, CGFloat, CGFloat)) {
        self.init(uiColor: UIColor { tc in
            let v = tc.userInterfaceStyle == .dark ? d : l
            return UIColor(red: v.0/255, green: v.1/255, blue: v.2/255, alpha: v.3)
        })
    }
}

extension UIColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xFF)/255,
                  green: CGFloat((v >> 8) & 0xFF)/255,
                  blue: CGFloat(v & 0xFF)/255, alpha: 1)
    }
}

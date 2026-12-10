import SwiftUI

// Shared pieces of the "Nexus iOS — Native Light & Dark" canvas (Design/README.md),
// built on DesignTokens.swift. Rules: white/black ground; cards are
// `Color.nx.card` with 18pt continuous corners and no border or shadow; colour
// lives in tinted icon tiles; status is a dot or ring plus text.
//
// The legacy asset colours (`.brand`, `.canvas`, `.ink`, `.statusGreen`…) are
// re-pointed at the same palette, so older views read correctly too.

// MARK: - Icon tiles

/// A rounded icon tile. Tinted (soft background, coloured icon) by default;
/// `filled` gives the solid fill + white icon used for module/app icons.
struct IconChip: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = 36
    var filled = false
    var circular = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(filled ? Color.white : tint)
            .frame(width: size, height: size)
            .background(filled ? tint : tint.opacity(0.14), in: shape)
            .accessibilityHidden(true)
    }

    private var shape: AnyShape {
        circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: size * 0.33, style: .continuous))
    }
}

// MARK: - Cards

/// Standard card: `Color.nx.card`, 18pt continuous corners, no border, no shadow.
/// (Padding is the caller's; `nxCard()` in DesignTokens adds 14pt for you.)
struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color.nx.card, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
    }
}

extension View {
    func nexusCard() -> some View {
        modifier(CardStyle())
    }
}

// MARK: - Text pieces

/// Filled soft-tint pill with coloured text, for statuses and short tags.
/// `muted` draws dim text for neutral states like "Not started".
struct Pill: View {
    let text: String
    let color: Color
    var muted = false

    var body: some View {
        Text(text)
            .font(NXType.caption)
            .foregroundStyle(muted ? Color.nx.dim : color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .lineLimit(1)
    }
}

/// A status dot and its word — the canvas's preferred way to show state.
struct DotStatus: View {
    let text: String
    let color: Color
    var font: Font = NXType.meta

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(font).foregroundStyle(Color.nx.dim)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Section header: 20pt bold title, optional faint count, optional trailing control.
struct CardHeader<Trailing: View>: View {
    let title: String
    var count: Int? = nil
    @ViewBuilder var trailing: Trailing

    init(_ title: String, count: Int? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.count = count
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(NXType.title).tracking(-0.4).foregroundStyle(Color.nx.ink)
            if let count {
                Text(count, format: .number)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.nx.faint)
            }
            Spacer()
            trailing
        }
    }
}

/// Large screen title (30pt heavy), optional one-line subtitle, and the
/// avatar button on the right (every module screen on the canvas opens this way).
struct ScreenHeader: View {
    let title: String
    var subtitle: String = ""
    var initials: String = ""
    var onAvatar: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(NXType.largeTitle)
                    .tracking(-1)
                    .foregroundStyle(Color.nx.ink)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.nx.dim)
                        .lineLimit(1)
                }
            }
            Spacer()
            if let onAvatar, !initials.isEmpty {
                Button(action: onAvatar) {
                    Text(initials)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.nx.brand, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Profile")
            }
        }
    }
}

// MARK: - Chips

/// Pill chips under a title for a module's sub-sections (Today · Time Sheet ·
/// Time Off…). The selected chip inverts (black-on-white / white-on-black).
struct ChipBar<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String
    var badge: (Item) -> Int = { _ in 0 }
    /// Extra room after the last chip, for a button laid over the row's end.
    var trailingInset: CGFloat = 0

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    let on = item == selection
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { selection = item }
                    } label: {
                        HStack(spacing: 6) {
                            Text(label(item))
                                .font(.system(size: 13, weight: on ? .semibold : .medium))
                            let n = badge(item)
                            if n > 0 {
                                Text(n, format: .number)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .padding(.horizontal, 3)
                                    .background(Color.nx.red, in: Capsule())
                            }
                        }
                        .foregroundStyle(on ? Color.nx.selectedInk : Color.nx.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(on ? Color.nx.selected : Color.nx.cardRaised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .id(item)
                }
            }
            .padding(.leading, NXSpace.gutter)
            .padding(.trailing, trailingInset > 0 ? 8 : NXSpace.gutter)
        }
        .scrollIndicators(.hidden)
        // With a button over the row's end, chips stop at the row's edge
        // instead of running underneath it, fading out rather than cut.
        .scrollClipDisabled(trailingInset == 0)
        .mask {
            if trailingInset > 0 {
                LinearGradient(stops: [.init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            } else {
                Rectangle()
            }
        }
        // The chosen chip is always fully in view, never half under the edge.
        .onChange(of: selection, initial: true) { _, item in
            withAnimation(.snappy) { proxy.scrollTo(item, anchor: .center) }
        }
        }
    }
}

// MARK: - Controls

/// Capsule search field on the card colour (Tickets, Help Center).
struct SearchField: View {
    @Binding var text: String
    var prompt: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.nx.faint)
            TextField(prompt, text: $text)
                .font(.system(size: 17))
                .foregroundStyle(Color.nx.ink)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Color.nx.faint)
                    .buttonStyle(.plain)
            }
            if let trailing { trailing }
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(Color.nx.card, in: Capsule())
    }
}

/// Thin progress bar: 6pt capsule, raised-card track.
struct ProgressBar: View {
    let value: Double
    var total: Double = 1
    var color: Color = Color.nx.brand
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let fraction = total > 0 ? min(max(value / total, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.nx.cardRaised)
                Capsule().fill(color).frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue("\(Int((total > 0 ? value / total : 0) * 100)) percent")
    }
}

/// Primary (brand filled) and secondary (card) buttons at the canvas sizes.
struct NXButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, glass }
    var kind: Kind = .primary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(kind == .secondary ? Color.nx.ink : Color.white)
            .padding(.horizontal, 20)
            .frame(height: 48)
            .frame(maxWidth: .infinity)
            .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }

    private var background: Color {
        switch kind {
        case .primary: Color.nx.brand
        case .secondary: Color.nx.card
        case .glass: Color.white.opacity(0.2)
        }
    }
}

extension ButtonStyle where Self == NXButtonStyle {
    static var nxPrimary: NXButtonStyle { NXButtonStyle(kind: .primary) }
    static var nxSecondary: NXButtonStyle { NXButtonStyle(kind: .secondary) }
}

// MARK: - States

/// Designed zero state: tinted icon, warm headline, one explanatory line.
struct EmptyStateView: View {
    let systemImage: String
    let tint: Color
    let headline: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            IconChip(systemImage: systemImage, tint: tint, size: 52, circular: true)
            Text(headline)
                .font(NXType.heading)
                .foregroundStyle(Color.nx.ink)
            Text(message)
                .font(NXType.meta)
                .foregroundStyle(Color.nx.dim)
                .multilineTextAlignment(.center)
        }
        .padding(32)
    }
}

/// Quiet notice that the screen shows sample data (PRODUCT.md: sample-data
/// surfaces are labeled, never presented as live).
struct SampleDataNotice: View {
    var body: some View {
        Label("Sample data. Your own will show here once you sign in.", systemImage: "info.circle")
            .font(NXType.meta)
            .foregroundStyle(Color.nx.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Inline error with a retry, for a card whose load failed.
struct LoadErrorView: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.title2)
                .foregroundStyle(Color.nx.red)
            Text(message)
                .font(NXType.meta)
                .foregroundStyle(Color.nx.dim)
                .multilineTextAlignment(.center)
            Button("Retry") { Task { await retry() } }
                .buttonStyle(.bordered)
                .tint(Color.nx.brand)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}

#Preview {
    @Previewable @State var chip = "Today"
    ScrollView {
        VStack(alignment: .leading, spacing: 20) {
            ScreenHeader(title: "Workday", subtitle: "Clocked in · 2:31", initials: "SS") {}
            ChipBar(items: ["Today", "Time Sheet", "Time Off", "Documents"], selection: $chip, label: { $0 },
                    badge: { $0 == "Time Off" ? 2 : 0 })
            SearchField(text: .constant(""), prompt: "Search tickets")
            HStack {
                IconChip(systemImage: "checkmark.square", tint: Color.nx.modTasks, size: 40, filled: true)
                IconChip(systemImage: "pencil", tint: Color.nx.greenInk, size: 42, circular: true)
                Pill(text: "In progress", color: Color.nx.orangeInk)
                DotStatus(text: "Working since 9:02 AM", color: Color.nx.green)
            }
            ProgressBar(value: 2, total: 8)
            EmptyStateView(systemImage: "checkmark.circle", tint: Color.nx.greenInk,
                           headline: "You're all caught up", message: "New tasks will show up here.")
                .frame(maxWidth: .infinity)
                .nexusCard()
            SampleDataNotice()
        }
        .padding()
    }
    .background(Color.nx.bg)
}

import SwiftUI

// The Today tab's clock, to Design/Screens/Workday.png: a ring timer with the
// session time inside, a slide-to-punch control, and the small cards around it.

// MARK: - Ring timer

/// 220pt ring: soft green track, a brand arc that sweeps once per hour of the
/// session, and a white/black disc carrying the status, time and since-when.
struct RingClock: View {
    @Environment(WorkdayStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    private let size: CGFloat = 220
    private let stroke: CGFloat = 14

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let status = store.status
            let clockedIn = status?.isClockedIn ?? false
            let onBreak = status?.isOnBreak ?? false
            let start = status?.sessionStart
            let elapsed = start.map { max(context.date.timeIntervalSince($0), 0) } ?? 0
            // The arc shows the minutes of the current hour, like a clock hand.
            let fraction = clockedIn ? elapsed.truncatingRemainder(dividingBy: 3600) / 3600 : 0

            ZStack {
                Circle()
                    .stroke(Color(light: "#E9F6EE", dark: "#1F3A28"), lineWidth: stroke)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(onBreak ? Color.nx.orange : Color.nx.brand, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: fraction)
                Circle()
                    .fill(Color.nx.bg)
                    .padding(stroke + 6)
                    // The one shadow the canvas allows: the disc floating on its ring.
                    .shadow(color: Color.nx.brand.opacity(scheme == .dark ? 0.0 : 0.18), radius: 20, y: 18)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.5 : 0.0), radius: 20, y: 18)

                VStack(spacing: 6) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(onBreak ? Color.nx.orange : (clockedIn ? Color.nx.green : Color.nx.gray4))
                            .frame(width: 10, height: 10)
                        Text(onBreak ? "On break" : (clockedIn ? "Clocked in" : "Clocked out"))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(onBreak ? Color.nx.orangeInk : (clockedIn ? Color.nx.greenInk : Color.nx.dim))
                    }
                    if clockedIn, let start {
                        Text(ClockHeroCard.sessionText(from: start, to: context.date))
                            .font(NXType.timer)
                            .tracking(-2)
                            .foregroundStyle(Color.nx.ink)
                            .contentTransition(.numericText())
                        Text("since \(start.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.nx.dim)
                    } else {
                        Text(context.date, format: .dateTime.hour().minute())
                            .font(NXType.timer)
                            .tracking(-2)
                            .foregroundStyle(Color.nx.ink)
                        Text(lastPunchLine(status))
                            .font(.system(size: 16))
                            .foregroundStyle(Color.nx.dim)
                    }
                }
                .padding(.horizontal, 24)
            }
            .frame(width: size, height: size)
            .accessibilityElement(children: .combine)
        }
    }

    private func lastPunchLine(_ status: ClockStatus?) -> String {
        if let last = status?.lastPunch, let at = last.date {
            return "\(last.kind.pastTense) at \(at.formatted(date: .omitted, time: .shortened))"
        }
        return "Not clocked in"
    }
}

// MARK: - Slide to punch

/// A 68pt track with a knob you drag to the far end to punch; a secondary
/// pill at the right starts or ends a break when the server allows one.
struct SlideToPunch: View {
    @Environment(WorkdayStore.self) private var store
    @State private var drag: CGFloat = 0
    @State private var committing = false

    private let height: CGFloat = 68
    private let knob: CGFloat = 52
    private let inset: CGFloat = 8

    private var punchKind: ClockPunchKind? {
        guard let allowed = store.status?.allowed else { return nil }
        if allowed.contains(.clockOut) { return .clockOut }
        if allowed.contains(.clockIn) { return .clockIn }
        return nil
    }

    private var breakKind: ClockPunchKind? {
        guard let allowed = store.status?.allowed else { return nil }
        if allowed.contains(.breakStart) { return .breakStart }
        if allowed.contains(.breakEnd) { return .breakEnd }
        return nil
    }

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.width - knob - inset * 2 - (breakKind == nil ? 0 : 96), 1)
            let progress = min(max(drag / travel, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.nx.cardRaised)

                Text(label)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.nx.dim)
                    .frame(maxWidth: .infinity)
                    .padding(.trailing, breakKind == nil ? 0 : 96)
                    .opacity(1 - Double(progress) * 1.4)

                if let breakKind {
                    HStack {
                        Spacer()
                        Button {
                            Task { await store.punch(breakKind) }
                        } label: {
                            Text(breakKind == .breakStart ? "Break" : "End break")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.nx.ink)
                                .padding(.horizontal, 16)
                                .frame(height: 48)
                                .background(Color.nx.bg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isPunching)
                        .padding(.trailing, inset + 2)
                    }
                }

                Circle()
                    .fill(Color.nx.selected)
                    .frame(width: knob, height: knob)
                    .overlay {
                        if store.isLocating || committing {
                            ProgressView().tint(Color.nx.selectedInk)
                        } else {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Color.nx.selectedInk)
                        }
                    }
                    .offset(x: inset + drag)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard punchKind != nil, !store.isPunching else { return }
                                drag = min(max(value.translation.width, 0), travel)
                            }
                            .onEnded { _ in
                                guard let kind = punchKind, !store.isPunching else { return }
                                if drag >= travel * 0.8 {
                                    committing = true
                                    Task {
                                        await store.punch(kind)
                                        committing = false
                                        withAnimation(.snappy) { drag = 0 }
                                    }
                                } else {
                                    withAnimation(.spring(duration: 0.35)) { drag = 0 }
                                }
                            }
                    )
                    .sensoryFeedback(.impact(weight: .medium), trigger: committing) { _, new in new }
                    .accessibilityLabel(punchKind?.buttonTitle ?? "Punch")
                    .accessibilityHint("Swipe right to confirm")
                    .accessibilityAction {
                        if let kind = punchKind { Task { await store.punch(kind) } }
                    }
            }
        }
        .frame(height: height)
        .opacity(punchKind == nil ? 0.5 : 1)
    }

    private var label: String {
        if store.isLocating { return "Getting location…" }
        switch punchKind {
        case .clockOut: return "Slide to punch out"
        case .clockIn: return "Slide to punch in"
        default: return "Nothing to punch right now"
        }
    }
}

// MARK: - Small cards

/// "18h · This week" — a big number with a small unit, over a label.
struct StatTile: View {
    let value: String
    let unit: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 28, weight: .heavy))
                    .tracking(-0.8)
                    .foregroundStyle(Color.nx.ink)
                    .monospacedDigit()
                Text(unit)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.nx.dim)
            }
            Text(label)
                .font(.system(size: 15))
                .foregroundStyle(Color.nx.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NXSpace.cardPad)
        .frame(minHeight: 96)
        .nexusCard()
        .accessibilityElement(children: .combine)
    }
}

/// Tinted full-width card with a circular icon, title, meta and one action.
struct AttentionCard: View {
    let systemImage: String
    let title: String
    let meta: String
    let action: String
    var tint: Color = Color.nx.greenInk
    var background: Color = Color.nx.greenBg
    let onAction: () -> Void

    var body: some View {
        Button(action: onAction) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(tint, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.nx.ink).lineLimit(1)
                    Text(meta).font(.system(size: 15)).foregroundStyle(Color.nx.dim).lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(action)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .padding(NXSpace.cardPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Half-width quick action: filled icon tile, title, subtitle.
struct QuickCard: View {
    let systemImage: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconChip(systemImage: systemImage, tint: tint, size: 56, filled: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.nx.ink).lineLimit(1)
                    Text(subtitle).font(.system(size: 14)).foregroundStyle(Color.nx.dim).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(NXSpace.cardPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nexusCard()
        }
        .buttonStyle(.plain)
    }
}

/// "Turn on location / Skip" after a punch the server took without a fix.
struct LocationAskBar: View {
    @Environment(WorkdayStore.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "location")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.nx.blueInk, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Add your location to this punch?").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.nx.ink)
                Text("Your manager sees where you punched.").font(NXType.meta).foregroundStyle(Color.nx.dim)
            }
            Spacer(minLength: 4)
            Button("Skip") { Task { await store.skipLocation() } }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.nx.dim)
            Button("Turn on") { Task { await store.attachLocation() } }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.nx.blueInk)
                .disabled(store.isLocating)
        }
        .padding(NXSpace.cardPad)
        .background(Color.nx.blueBg, in: RoundedRectangle(cornerRadius: NXRadius.card, style: .continuous))
    }
}

// MARK: - Day note sheet

/// The BOD/EOD note the clock asks for before a punch goes through.
struct TeamMessageSheet: View {
    @Environment(WorkdayStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let gate: TeamMessageGate
    @State private var message = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What's the plan?", text: $message, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($focused)
                } footer: {
                    Text(gate.prompt)
                }
                Section {
                    Button("I sent it another way") {
                        Task { await store.completeGate(gate, message: nil) }
                        dismiss()
                    }
                    .foregroundStyle(Color.nx.dim)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.nx.bg)
            .navigationTitle(gate.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        store.pendingGate = nil
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(gate.punch.kind.buttonTitle) {
                        Task { await store.completeGate(gate, message: message) }
                        dismiss()
                    }
                    .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }
}

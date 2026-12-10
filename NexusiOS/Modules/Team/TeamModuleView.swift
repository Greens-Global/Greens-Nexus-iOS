import SwiftUI

/// Chips under the Team title (Design/Screens/Team.png): Now (who's in),
/// Shifts (the week), Requests (managers), Directory (everyone).
enum TeamSection: String, CaseIterable, Identifiable {
    case now, shifts, requests, directory
    var id: String { rawValue }

    var title: String {
        switch self {
        case .now: "Now"
        case .shifts: "Shifts"
        case .requests: "Requests"
        case .directory: "Directory"
        }
    }

    init(_ destination: TeamDestination) {
        switch destination {
        case .shifts: self = .shifts
        case .requests: self = .requests
        case .directory: self = .directory
        }
    }
}

/// Root of Team, pushed from More (the system back button is the design's
/// back arrow). The big title, avatar stack, team picker and chips sit above
/// whichever section is showing.
struct TeamModuleView: View {
    @Environment(AppRouter.self) private var router
    @State private var store: TeamStore
    @State private var section: TeamSection = .now

    init(service: any TeamService) {
        _store = State(initialValue: TeamStore(service: service))
    }

    private var sections: [TeamSection] {
        TeamSection.allCases.filter { $0 != .requests || store.canSeeRequests }
    }

    var body: some View {
        Group {
            switch section {
            case .now: TeamNowView()
            case .shifts: TeamShiftsView()
            case .requests: TeamRequestsView()
            case .directory: TeamDirectoryView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .background(Color.nx.bg)
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            if store.teams.count > 1 {
                ToolbarItem(placement: .primaryAction) { teamPicker }
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .task { await store.bootstrap() }
        .task {
            // Live punches refresh each minute while Team is on screen.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if store.isCurrentWeek { await store.loadLive() }
            }
        }
        .onAppear(perform: applyPendingDestination)
        .onChange(of: router.pendingTeam) { applyPendingDestination() }
        .onChange(of: store.inboxLoaded) {
            // A deep link to Requests for a non-manager lands on Shifts instead.
            if section == .requests, !store.canSeeRequests { section = .shifts }
        }
        .environment(store)
    }

    private var header: some View {
        let members = store.visibleMembers
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Team")
                    .font(NXType.largeTitle)
                    .tracking(-1)
                    .foregroundStyle(Color.nx.ink)
                Spacer()
                HStack(spacing: -12) {
                    ForEach(members.prefix(3)) { m in
                        TeamPhoto(url: m.photoUrl, email: m.email, size: 40)
                            .overlay(Circle().stroke(Color.nx.bg, lineWidth: 2))
                    }
                    if members.count > 3 {
                        Text("+\(members.count - 3)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.nx.ink)
                            .frame(width: 40, height: 40)
                            .background(Color.nx.card, in: Circle())
                            .overlay(Circle().stroke(Color.nx.bg, lineWidth: 2))
                    }
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            ChipBar(items: sections, selection: $section, label: \.title,
                    badge: { $0 == .requests ? store.pendingCount : 0 })
        }
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(Color.nx.bg)
    }

    private var teamPicker: some View {
        @Bindable var store = store
        return Menu {
            Picker("Team", selection: $store.selectedTeamId) {
                Text("All teams").tag("")
                ForEach(store.teams) { Text($0.name).tag($0.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(store.selectedTeam?.name ?? "All teams").font(.system(size: 15, weight: .semibold))
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(Color.nx.ink)
        }
    }

    private func applyPendingDestination() {
        guard let destination = router.pendingTeam else { return }
        section = TeamSection(destination)
        router.pendingTeam = nil
    }
}

// MARK: - Now

/// Who's in right now (Team.png): a ring of on-shift over total, the four
/// counts, then one card per person with a status badge and today's shift.
struct TeamNowView: View {
    @Environment(TeamStore.self) private var store

    private func order(_ g: TeamLiveGroup) -> Int {
        switch g { case .working: 0; case .onBreak: 1; case .late: 2; case .notIn: 3 }
    }

    var body: some View {
        let members = store.visibleMembers.sorted {
            let a = order(store.liveGroup($0.email)), b = order(store.liveGroup($1.email))
            return a != b ? a < b : $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        let counts = store.liveCounts()
        ScrollView {
            VStack(spacing: 12) {
                if store.isSample { SampleDataNotice() }
                if store.schedule == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if members.isEmpty {
                    EmptyStateView(systemImage: "person.3", tint: Color.nx.greenInk, headline: "No team yet",
                                   message: "Your group will show here once your manager adds you to one.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                } else {
                    summary(counts: counts, total: members.count)
                    ForEach(members) { member in
                        TeamNowRow(member: member)
                    }
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 24)
        }
        .refreshable { await store.loadLive() }
    }

    private func summary(counts: [TeamLiveGroup: Int], total: Int) -> some View {
        let inCount = (counts[.working] ?? 0) + (counts[.onBreak] ?? 0)
        return HStack(spacing: 24) {
            ZStack {
                Circle().stroke(Color.nx.gray4, lineWidth: 12)
                Circle()
                    .trim(from: 0, to: total > 0 ? Double(counts[.working] ?? 0) / Double(total) : 0)
                    .stroke(Color.nx.green, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(inCount)").font(.system(size: 24, weight: .heavy)).foregroundStyle(Color.nx.ink)
                        Text("/\(total)").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.nx.dim)
                    }
                    Text("on shift").font(NXType.caption).foregroundStyle(Color.nx.dim)
                }
            }
            .frame(width: 100, height: 100)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 12) {
                GridRow {
                    legend(counts[.working] ?? 0, "In", Color.nx.green)
                    legend(counts[.onBreak] ?? 0, "Break", Color.nx.faint)
                }
                GridRow {
                    legend(counts[.late] ?? 0, "Late", Color.nx.orange)
                    legend(counts[.notIn] ?? 0, "Out", Color.nx.gray4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .nexusCard()
    }

    private func legend(_ n: Int, _ label: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text("\(n)").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.nx.ink)
            Text(label).font(.system(size: 16)).foregroundStyle(Color.nx.ink2)
        }
    }
}

/// A person on the Now list: photo with a status badge, what they're doing, today's hours.
struct TeamNowRow: View {
    @Environment(TeamStore.self) private var store
    let member: TeamMember

    var body: some View {
        let group = store.liveGroup(member.email)
        let live = store.livePerson(member.email)
        let today = store.shifts(for: member, on: TaskDay.today).first
        HStack(spacing: 14) {
            TeamPhoto(url: member.photoUrl, email: member.email, size: 56)
                .overlay(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(badge(group))
                        .frame(width: 20, height: 20)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.nx.card, lineWidth: 2))
                        .offset(x: 2, y: 2)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(member.isMe ? "You" : member.displayName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.nx.ink)
                    .lineLimit(1)
                Text(statusLine(group, live: live, shift: today))
                    .font(.system(size: 15))
                    .foregroundStyle(Color.nx.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let shift = today ?? nil {
                Text("\(Self.hour(shift.start))–\(Self.hour(shift.end))")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.nx.dim)
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
        .accessibilityElement(children: .combine)
    }

    private func badge(_ g: TeamLiveGroup) -> Color {
        switch g {
        case .working: Color.nx.green
        case .onBreak: Color.nx.faint
        case .late: Color.nx.orange
        case .notIn: Color.nx.gray4
        }
    }

    private func statusLine(_ g: TeamLiveGroup, live: TeamLivePerson?, shift: TeamShift?) -> String {
        let since = live?.sinceDate.map { $0.formatted(date: .omitted, time: .shortened) }
        switch g {
        case .working: return since.map { "Working since \($0)" } ?? "Working"
        case .onBreak: return since.map { "On break since \($0)" } ?? "On break"
        case .late:
            return shift.map { "Late · expected \(NexusTime.clock($0.start))" } ?? "Late"
        case .notIn:
            if live?.state == .out, let since { return "Clocked out at \(since)" }
            return shift == nil ? "Not scheduled today" : "Not in yet"
        }
    }

    /// "9" / "2:30" from "HH:MM", 12-hour, no am/pm (the design's "9–6").
    static func hour(_ hhmm: String) -> String {
        let p = hhmm.split(separator: ":")
        guard p.count >= 2, let h = Int(p[0]), let m = Int(p[1]) else { return hhmm }
        let h12 = h % 12 == 0 ? 12 : h % 12
        return m == 0 ? "\(h12)" : "\(h12):\(String(format: "%02d", m))"
    }
}

// MARK: - Shared pieces

/// A person's photo, falling back to their initials while it loads or when there is none.
struct TeamPhoto: View {
    let url: String
    let email: String
    var size: CGFloat = 36

    var body: some View {
        if let photoURL = URL(string: url), !url.isEmpty {
            AsyncImage(url: photoURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                PersonAvatar(email: email, size: size)
            }
            .frame(width: size, height: size)
            .clipShape(.circle)
        } else {
            PersonAvatar(email: email, size: size)
        }
    }
}

/// Selectable chip row used by the live strip, request kinds and directory filters.
struct TeamChip: View {
    let title: String
    var count: Int? = nil
    var color: Color = Color.nx.brand
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                if let count {
                    Text(count, format: .number).monospacedDigit()
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(selected ? Color.nx.selectedInk : Color.nx.ink)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(selected ? Color.nx.selected : Color.nx.cardRaised, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Shifts

/// The team's week: a day strip with counts, then everyone's day in one list.
struct TeamShiftsView: View {
    @Environment(TeamStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if store.isSample { SampleDataNotice() }
                weekNav
                if let error = store.scheduleError, store.schedule == nil {
                    LoadErrorView(message: error) { await store.loadSchedule() }.nexusCard()
                } else if store.schedule == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else if store.teams.isEmpty {
                    EmptyStateView(systemImage: "person.3", tint: Color.nx.greenInk, headline: "No team yet",
                                   message: "Your group will show here once your manager adds you to one.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                } else {
                    if store.isCurrentWeek, store.live != nil { liveStrip }
                    dayStrip
                    dayCard
                    footer
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 24)
        }
        .refreshable {
            await store.loadSchedule()
            await store.loadLive()
        }
    }

    private var weekNav: some View {
        HStack {
            Button("Previous week", systemImage: "chevron.left") { Task { await store.moveWeek(by: -1) } }
                .labelStyle(.iconOnly)
            Spacer()
            VStack(spacing: 2) {
                Text(TeamDay.rangeText(store.weekStart, store.weekEnd))
                    .font(.headline)
                    .foregroundStyle(Color.nx.ink)
                if !store.isCurrentWeek {
                    Button("This week") { Task { await store.goToThisWeek() } }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.semibold))
                }
            }
            Spacer()
            Button("Next week", systemImage: "chevron.right") { Task { await store.moveWeek(by: 1) } }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .overlay {
            if store.isLoadingSchedule { ProgressView().controlSize(.small).offset(y: 22) }
        }
    }

    private var liveStrip: some View {
        let counts = store.liveCounts()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TeamLiveGroup.allCases) { group in
                    TeamChip(title: group.label, count: counts[group] ?? 0, color: group.color, selected: store.liveFilter == group) {
                        withAnimation(.snappy) { store.liveFilter = store.liveFilter == group ? nil : group }
                    }
                }
            }
        }
    }

    private var dayStrip: some View {
        HStack(spacing: 6) {
            ForEach(store.weekDays, id: \.self) { day in
                TeamDayCell(day: day, count: store.shiftCount(on: day), selected: day == store.selectedDay) {
                    withAnimation(.snappy) { store.selectedDay = day }
                }
            }
        }
    }

    private var dayCard: some View {
        let day = store.selectedDay
        let open = store.openShifts(on: day)
        let members = store.filteredMembers
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(store.selectedTeam?.name ?? "All teams") · \(store.shiftCount(on: day)) shifts · \(NexusTime.hours(minutes: store.paidMinutes(on: day)))")
                    .font(.headline)
                    .foregroundStyle(Color.nx.ink)
                Text(TeamDay.shortText(day))
                    .font(.subheadline)
                    .foregroundStyle(Color.nx.dim)
                if let holiday = store.holiday(on: day) {
                    Label(holiday, systemImage: "star")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(TeamAvailabilityState.holiday.color)
                }
                if let note = store.dayNote(on: day) {
                    Label(note, systemImage: "note.text")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.nx.orangeInk)
                }
            }
            .padding(16)

            ForEach(open) { shift in
                Divider().overlay(Color.nx.line)
                TeamOpenShiftRow(shift: shift, requested: store.requestedOpenShiftIds.contains(shift.id)) { Task { await store.claimOpenShift(shift) } }
            }
            if members.isEmpty {
                Divider().overlay(Color.nx.line)
                Text(store.liveFilter == nil ? "Nobody on this team yet." : "Nobody is \(store.liveFilter?.label.lowercased() ?? "") right now.")
                    .font(.subheadline)
                    .foregroundStyle(Color.nx.dim)
                    .frame(maxWidth: .infinity)
                    .padding(24)
            }
            ForEach(members) { member in
                Divider().overlay(Color.nx.line)
                TeamMemberRow(member: member, day: day)
            }
        }
        .nexusCard()
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let zone = store.schedule?.timeZone, !zone.isEmpty {
                Text("Times in \(zone.replacingOccurrences(of: "_", with: " "))")
            }
            Text("Shifts are set by your manager. Only shifts they have shared appear here.")
        }
        .font(.caption)
        .foregroundStyle(Color.nx.faint)
    }
}

/// One day in the week strip: weekday, date and how many shifts are on it.
struct TeamDayCell: View {
    let day: String
    let count: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let date = TaskDay.date(from: day) ?? .now
        let isToday = day == TaskDay.today
        Button(action: action) {
            VStack(spacing: 4) {
                Text(date.formatted(.dateTime.weekday(.narrow)))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(selected ? Color.nx.selectedInk.opacity(0.8) : Color.nx.dim)
                Text(date.formatted(.dateTime.day()))
                    .font(.body.weight(isToday ? .bold : .semibold))
                    .foregroundStyle(selected ? Color.nx.selectedInk : (isToday ? Color.nx.brand : Color.nx.ink))
                Text(count, format: .number)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.nx.selected : count == 0 ? Color.nx.faint : Color.nx.dim)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(selected ? Color.nx.selectedInk : Color.nx.cardRaised, in: .capsule)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(selected ? Color.nx.selected : Color.nx.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(TeamDay.shortText(day)), \(count) shifts")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// An unfilled slot anyone on the team can ask for.
struct TeamOpenShiftRow: View {
    let shift: TeamShift
    let requested: Bool
    let request: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            IconChip(systemImage: "hand.raised", tint: shift.tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("Open shift · \(shift.shiftName.isEmpty ? shift.label : shift.shiftName)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.nx.ink)
                Text([shift.timeText, shift.team, shift.openSlots > 0 ? "\(shift.openSlots) open" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Color.nx.dim)
            }
            Spacer()
            Button(requested ? "Requested" : "Request", action: request)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(requested)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// A teammate's day: who they are, whether they are in, and what they work.
struct TeamMemberRow: View {
    @Environment(TeamStore.self) private var store
    let member: TeamMember
    let day: String

    var body: some View {
        let live = store.livePerson(member.email)
        let shifts = store.shifts(for: member, on: day)
        let off = store.timeOff(for: member, on: day)
        HStack(alignment: .top, spacing: 12) {
            TeamPhoto(url: member.photoUrl, email: member.email, size: 36)
                .overlay(alignment: .bottomTrailing) {
                    if let live, live.state != .out {
                        Circle()
                            .fill(live.state == .working ? Color.nx.greenInk : Color.nx.orangeInk)
                            .frame(width: 11, height: 11)
                            .overlay { Circle().strokeBorder(Color.nx.card, lineWidth: 2) }
                    }
                }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(member.isMe ? "You" : member.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    Spacer()
                    liveChip(live)
                }
                if let preset = member.shift {
                    Text("Usual \(preset.timeText)")
                        .font(.caption)
                        .foregroundStyle(Color.nx.dim)
                }
                if let off {
                    let when = off.allDay ? "All day" : NexusTime.range(off.startTime, off.endTime)
                    Label("\(off.type.isEmpty ? "Time off" : off.type.prefix(1).uppercased() + off.type.dropFirst()) · \(when)", systemImage: "calendar.badge.minus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.nx.redInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.nx.redBg, in: .rect(cornerRadius: 6))
                }
                ForEach(shifts) { shift in
                    TeamShiftBlock(shift: shift)
                }
                if shifts.isEmpty, off == nil {
                    Text(usualCoversDay ? "Usual hours" : "Not scheduled")
                        .font(.caption)
                        .foregroundStyle(Color.nx.faint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.nx.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// Whether the person's usual preset runs on this weekday (ISO, 7 = Sunday).
    private var usualCoversDay: Bool {
        guard let preset = member.shift, let date = TaskDay.date(from: day) else { return false }
        let weekday = Calendar.current.component(.weekday, from: date)
        let iso = weekday == 1 ? 7 : weekday - 1
        return preset.days.split(separator: ",").compactMap { Int($0) }.contains(iso)
    }

    @ViewBuilder
    private func liveChip(_ live: TeamLivePerson?) -> some View {
        if store.isCurrentWeek, day == TaskDay.today {
            switch live?.state {
            case .working: Pill(text: "Working", color: Color.nx.greenInk)
            case .break: Pill(text: "On break · \(TeamDay.minutesSince(live?.sinceDate))m", color: Color.nx.orangeInk)
            case .out: Pill(text: "Clocked out", color: Color.nx.dim, muted: true)
            case nil where store.live?.late.contains(member.email) == true: Pill(text: "Late", color: Color.nx.redInk)
            case nil: EmptyView()
            }
        }
    }
}

/// A shift inside a member's day: dot, time, name; a second line only when needed.
struct TeamShiftBlock: View {
    let shift: TeamShift

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(shift.tint).frame(width: 8, height: 8)
                Text(shift.timeText)
                    .font(.caption.weight(.semibold))
                    .strikethrough(shift.isCancelled)
                Spacer()
                Text(shift.shiftName)
                    .font(.caption)
                    .foregroundStyle(Color.nx.dim)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.nx.ink)
            let extras = [
                shift.openSlots > 0 ? "\(shift.openSlots) open" : "",
                shift.isCancelled ? "Weather - unpaid" : "",
                shift.label != shift.shiftName ? shift.label : "",
            ].filter { !$0.isEmpty }
            if !extras.isEmpty {
                Text(extras.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(shift.isCancelled ? Color.nx.redInk : Color.nx.dim)
                    .padding(.leading, 14)
            }
        }
        .opacity(shift.isCancelled ? 0.6 : 1)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(shift.tint.opacity(0.08), in: .rect(cornerRadius: 6))
    }
}

#Preview {
    NavigationStack {
        TeamModuleView(service: SampleTeamService())
            .navigationTitle("Team")
    }
    .environment(AppRouter())
}

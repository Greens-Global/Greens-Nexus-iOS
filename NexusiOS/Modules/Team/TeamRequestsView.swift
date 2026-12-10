import SwiftUI

// MARK: - Requests (manager inbox)

/// Which list the inbox shows: time off, or one kind of shift request.
enum TeamRequestTab: Hashable {
    case timeOff
    case kind(TeamRequestKind)

    var title: String {
        switch self {
        case .timeOff: "Time off"
        case .kind(let k): k.tabTitle
        }
    }
}

/// What a Decline needs a reason for.
enum TeamDeclineTarget {
    case timeOff(TeamTimeOffRequest)
    case shift(TeamShiftRequest)
}

/// The manager's inbox: time off, then each request kind the company allows.
struct TeamRequestsView: View {
    @Environment(TeamStore.self) private var store
    @State private var tab: TeamRequestTab = .timeOff
    @State private var declining: TeamDeclineTarget?
    @State private var reason = ""
    /// A shift approval the server refused with a conflict, awaiting "Approve anyway?".
    @State private var conflict: (request: TeamShiftRequest, message: String)?

    private var tabs: [TeamRequestTab] { [.timeOff] + store.requestKinds.map { .kind($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if store.isSample { SampleDataNotice() }
                Text("A swap or an offer reaches you once the teammate has accepted; time off comes straight to you.")
                    .font(.footnote)
                    .foregroundStyle(Color.nx.dim)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tabs, id: \.self) { t in
                            TeamChip(title: t.title, count: pendingCount(t), selected: tab == t) {
                                withAnimation(.snappy) { tab = t }
                            }
                        }
                    }
                }
                if let error = store.inboxError, store.inbox == nil {
                    LoadErrorView(message: error) { await store.loadInbox() }.nexusCard()
                } else if !store.inboxLoaded {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                } else {
                    switch tab {
                    case .timeOff: timeOffList
                    case .kind(let kind): requestList(kind)
                    }
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 24)
        }
        .refreshable { await store.loadInbox() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await store.loadInbox()
            }
        }
        .alert("Decline request", isPresented: Binding(get: { declining != nil }, set: { if !$0 { declining = nil } })) {
            TextField("Reason", text: $reason)
            Button("Decline", role: .destructive) { submitDecline() }
                .disabled(reason.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) { declining = nil }
        } message: {
            Text("The person is told why. A reason is required.")
        }
        .alert("Approve with a conflict", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })) {
            Button("Approve anyway") {
                guard let conflict else { return }
                Task { try? await store.decideShiftRequest(conflict.request, approve: true, note: "", force: true) }
                self.conflict = nil
            }
            Button("Cancel", role: .cancel) { conflict = nil }
        } message: {
            Text("\(conflict?.message ?? "") Approve anyway?")
        }
    }

    private func pendingCount(_ t: TeamRequestTab) -> Int? {
        let n = switch t {
        case .timeOff: store.pendingTimeOff.filter(\.canDecide).count
        case .kind(let k): store.inbox?.pending.filter { $0.kind == k }.count ?? 0
        }
        return n == 0 ? nil : n
    }

    private var timeOffList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.pendingTimeOff.isEmpty {
                EmptyStateView(systemImage: "calendar.badge.checkmark", tint: Color.nx.greenInk, headline: "No time-off requests waiting",
                               message: "New requests from your team land here for a decision.")
                    .frame(maxWidth: .infinity)
                    .nexusCard()
            }
            ForEach(store.pendingTimeOff.sorted { $0.startDate < $1.startDate }) { request in
                TeamTimeOffCard(request: request, photo: store.inbox?.photos[request.email] ?? "") {
                    Task { await store.decideTimeOff(request, approve: true, note: "") }
                } decline: {
                    reason = ""
                    declining = .timeOff(request)
                }
            }
        }
    }

    private func requestList(_ kind: TeamRequestKind) -> some View {
        let pending = (store.inbox?.pending ?? []).filter { $0.kind == kind }.sorted { $0.shiftDate < $1.shiftDate }
        let waiting = (store.inbox?.waitingOnPeer ?? []).filter { $0.kind == kind }.sorted { $0.shiftDate < $1.shiftDate }
        let recent = (store.inbox?.recent ?? []).filter { $0.kind == kind }
        return VStack(alignment: .leading, spacing: 12) {
            if pending.isEmpty, waiting.isEmpty {
                EmptyStateView(systemImage: "tray", tint: Color.nx.greenInk, headline: "Nothing waiting on you",
                               message: "\(kind.tabTitle) that need a decision show up here.")
                    .frame(maxWidth: .infinity)
                    .nexusCard()
            }
            if !pending.isEmpty {
                sectionTitle("Pending", count: pending.count)
                ForEach(pending) { request in
                    TeamShiftRequestCard(request: request, photo: store.inbox?.photos[request.requester.email] ?? "", canDecide: true) {
                        approve(request)
                    } decline: {
                        reason = ""
                        declining = .shift(request)
                    }
                }
            }
            if !waiting.isEmpty {
                sectionTitle("Waiting on teammate", count: waiting.count)
                ForEach(waiting) { request in
                    TeamShiftRequestCard(request: request, photo: store.inbox?.photos[request.requester.email] ?? "", canDecide: false, approve: {}, decline: {})
                }
            }
            if !recent.isEmpty {
                sectionTitle("Recent", count: nil)
                ForEach(recent) { request in
                    TeamShiftRequestCard(request: request, photo: store.inbox?.photos[request.requester.email] ?? "", canDecide: false, approve: {}, decline: {})
                }
            }
        }
    }

    private func sectionTitle(_ title: String, count: Int?) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.footnote.weight(.semibold))
            if let count { Text(count, format: .number).foregroundStyle(Color.nx.faint) }
        }
        .font(.footnote)
        .foregroundStyle(Color.nx.dim)
        .padding(.top, 4)
    }

    private func approve(_ request: TeamShiftRequest) {
        Task {
            do {
                try await store.decideShiftRequest(request, approve: true, note: "")
            } catch {
                // Only the 409 conflict is rethrown by the store.
                conflict = (request, error.localizedDescription)
            }
        }
    }

    private func submitDecline() {
        guard let declining else { return }
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        self.declining = nil
        Task {
            switch declining {
            case .timeOff(let request): await store.decideTimeOff(request, approve: false, note: why)
            case .shift(let request): try? await store.decideShiftRequest(request, approve: false, note: why)
            }
        }
    }
}

/// Approve / Decline pair under a request card.
private struct TeamDecisionButtons: View {
    let approve: () -> Void
    let decline: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button("Approve", action: approve)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Color.nx.brand, in: Capsule())
            Button("Decline", action: decline)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.nx.ink)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Color.nx.bg, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct TeamTimeOffCard: View {
    let request: TeamTimeOffRequest
    let photo: String
    let approve: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                TeamPhoto(url: photo, email: request.email, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(request.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(Color.nx.ink)
                        Spacer()
                        Pill(text: request.typeLabel, color: Color.nx.blueInk)
                    }
                    Text(TeamDay.rangeText(request.startDate, request.endDate) + (request.isPartialDay ? " · \(NexusTime.range(request.startTime, request.endTime))" : ""))
                        .font(.caption)
                        .foregroundStyle(Color.nx.dim)
                    if request.confidential {
                        Label("Confidential", systemImage: "lock").font(.caption2).foregroundStyle(Color.nx.faint)
                    }
                }
            }
            if !request.note.isEmpty {
                Text(request.note).font(.footnote).foregroundStyle(Color.nx.ink)
            }
            if let hint = request.recommendation, request.canDecide, !hint.label.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Pill(text: hint.label, color: hint.color)
                    if !hint.reasons.isEmpty {
                        Text(hint.reasons.joined(separator: " ")).font(.caption).foregroundStyle(Color.nx.dim)
                    }
                }
            }
            if request.canDecide {
                TeamDecisionButtons(approve: approve, decline: decline)
            } else {
                Label(request.reviewer.isEmpty ? "Waiting on another approver" : "Waiting on \(request.reviewer)", systemImage: "person.badge.clock")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.nx.orangeInk)
            }
        }
        .padding(14)
        .nexusCard()
    }
}

struct TeamShiftRequestCard: View {
    let request: TeamShiftRequest
    let photo: String
    let canDecide: Bool
    let approve: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                TeamPhoto(url: photo, email: request.requester.email, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(request.kind.label, systemImage: request.kind.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.nx.dim)
                        Spacer()
                        if !canDecide || request.status != .pendingManager {
                            Pill(text: request.status.label, color: request.status.color, muted: request.status == .cancelled)
                        }
                    }
                    Text(request.summary.isEmpty ? "\(request.requester.displayName) sent a \(request.kind.label.lowercased()) request" : request.summary)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.nx.ink)
                    Text([request.requester.displayName, request.target?.displayName].compactMap { $0 }.joined(separator: " → ")
                         + (request.team.isEmpty ? "" : " · \(request.team)"))
                        .font(.caption)
                        .foregroundStyle(Color.nx.dim)
                }
            }
            if let shift = request.shift { shiftLine(shift, title: request.targetShift == nil ? "Shift" : "Gives") }
            if let target = request.targetShift { shiftLine(target, title: "Takes") }
            if !request.note.isEmpty {
                Text(request.note).font(.footnote).foregroundStyle(Color.nx.ink)
            }
            if !request.peerNote.isEmpty {
                Text("Teammate: \(request.peerNote)").font(.footnote).foregroundStyle(Color.nx.dim)
            }
            if !request.decisionNote.isEmpty {
                Text("Decision: \(request.decisionNote)").font(.footnote).foregroundStyle(Color.nx.dim)
            }
            if canDecide {
                TeamDecisionButtons(approve: approve, decline: decline)
            }
        }
        .padding(14)
        .nexusCard()
    }

    private func shiftLine(_ shift: TeamShift, title: String) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.nx.faint).frame(width: 40, alignment: .leading)
            Circle().fill(shift.tint).frame(width: 8, height: 8)
            Text("\(TeamDay.shortText(shift.date)) · \(shift.timeText)")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.nx.ink)
            Spacer()
            Text(shift.shiftName).font(.caption).foregroundStyle(Color.nx.dim)
        }
    }
}

// MARK: - Directory

enum TeamDirectoryFilter: String, CaseIterable, Identifiable {
    case everyone, myTeam, leads, offToday
    var id: String { rawValue }

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .myTeam: "My team"
        case .leads: "Department leads"
        case .offToday: "Off today"
        }
    }
}

/// Everyone in the company, grouped by department, with today's availability.
struct TeamDirectoryView: View {
    @Environment(TeamStore.self) private var store
    @State private var search = ""
    @State private var filter: TeamDirectoryFilter = .everyone
    @State private var selected: TeamDirectoryPerson?

    /// Department name → people, A–Z with "No department" last.
    private var groups: [(name: String, people: [TeamDirectoryPerson])] {
        let myDepartment = store.me?.department ?? ""
        let rows = store.people.filter { p in
            let keep = switch filter {
            case .everyone: true
            case .myTeam: !myDepartment.isEmpty && p.department == myDepartment
            case .leads: p.isLead
            case .offToday: p.isOffToday
            }
            return keep && matches(p)
        }
        let grouped = Dictionary(grouping: rows) { $0.department.isEmpty ? "No department" : $0.department }
        return grouped.keys.sorted { a, b in
            if a == "No department" { return false }
            if b == "No department" { return true }
            return a.localizedStandardCompare(b) == .orderedAscending
        }.map { key in
            (key, (grouped[key] ?? []).sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending })
        }
    }

    private func matches(_ p: TeamDirectoryPerson) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return [p.displayName, p.jobTitle, p.department, p.location, p.city, p.email].contains { $0.localizedStandardContains(q) }
    }

    var body: some View {
        List {
            if store.isSample {
                SampleDataNotice().listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            ForEach(groups, id: \.name) { group in
                CardHeader(group.name, count: group.people.count)
                    .listRowInsets(EdgeInsets(top: 14, leading: NXSpace.gutter, bottom: 4, trailing: NXSpace.gutter))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                ForEach(group.people) { person in
                    Button { selected = person } label: { TeamPersonRow(person: person) }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 5, leading: NXSpace.gutter, bottom: 5, trailing: NXSpace.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TeamDirectoryFilter.allCases) { f in
                        TeamChip(title: f.title, selected: filter == f) { withAnimation(.snappy) { filter = f } }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .background(Color.nx.bg)
        }
        .overlay {
            if store.directoryForbidden {
                EmptyStateView(systemImage: "person.crop.circle.badge.xmark", tint: Color.nx.dim, headline: "Directory isn't available",
                               message: "Directory isn't available for your account.")
            } else if let error = store.directoryError, store.directory == nil {
                LoadErrorView(message: error) { await store.loadDirectory() }
            } else if !store.directoryLoaded {
                ProgressView()
            } else if groups.isEmpty, !search.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if groups.isEmpty {
                EmptyStateView(systemImage: "person.2", tint: Color.nx.greenInk, headline: "Nobody here",
                               message: filter == .everyone ? "People show here once the directory is set up." : "Nobody matches this filter today.")
            }
        }
        .searchable(text: $search, prompt: "Name, title, department, office")
        .refreshable { await store.loadDirectory() }
        .task { if !store.directoryLoaded { await store.loadDirectory() } }
        .sheet(item: $selected) { TeamPersonSheet(person: $0) }
    }
}

struct TeamPersonRow: View {
    let person: TeamDirectoryPerson

    var body: some View {
        HStack(spacing: 12) {
            TeamPhoto(url: person.photoUrl, email: person.email, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(person.displayName).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.nx.ink)
                    if person.isLead { Pill(text: "Lead", color: Color.nx.brand) }
                }
                Text([person.jobTitle, person.department].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Color.nx.dim)
                    .lineLimit(1)
            }
            Spacer()
            if let a = person.availability {
                DotStatus(text: a.text, color: a.state.color, font: NXType.caption)
            }
        }
        .padding(NXSpace.cardPad)
        .nexusCard()
        .contentShape(.rect)
    }
}

/// A person's contact card.
struct TeamPersonSheet: View {
    @Environment(\.dismiss) private var dismiss
    let person: TeamDirectoryPerson

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 8) {
                        TeamPhoto(url: person.photoUrl, email: person.email, size: 72)
                        Text(person.displayName).font(.title3.weight(.semibold)).foregroundStyle(Color.nx.ink)
                        Text([person.jobTitle, person.department, person.companyName].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Color.nx.dim)
                            .multilineTextAlignment(.center)
                        if let a = person.availability {
                            HStack(spacing: 6) {
                                Circle().fill(a.state.color).frame(width: 8, height: 8)
                                Text(a.detail.isEmpty ? a.text : "\(a.text) · \(a.detail)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(a.state.color)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section("Contact") {
                    if let url = URL(string: "mailto:\(person.email)") {
                        Link(destination: url) { row("Email", person.email, systemImage: "envelope") }
                    }
                    if let url = telURL(person.mobile) {
                        Link(destination: url) { row("Mobile", person.mobile, systemImage: "iphone") }
                    }
                    if let url = telURL(person.officePhone) {
                        Link(destination: url) { row("Office phone", person.officePhone, systemImage: "phone") }
                    }
                }
                Section("Details") {
                    if !person.location.isEmpty || !person.place.isEmpty {
                        row("Location", [person.location, person.place].filter { !$0.isEmpty }.joined(separator: " · "), systemImage: "mappin.and.ellipse")
                    }
                    if !person.managerName.isEmpty || !person.managerEmail.isEmpty {
                        row("Manager", person.managerName.isEmpty ? TaskPeople.displayName(for: person.managerEmail) : person.managerName, systemImage: "person")
                    }
                    if !person.timeZone.isEmpty {
                        row("Time zone", person.timeZone.replacingOccurrences(of: "_", with: " "), systemImage: "globe")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.nx.bg)
            .navigationTitle("Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    private func row(_ label: String, _ value: String, systemImage: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.caption).foregroundStyle(Color.nx.dim)
                Text(value).font(.body).foregroundStyle(Color.nx.ink)
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(Color.nx.brand)
        }
    }

    /// `tel:` URL from a display number; nil when there is nothing to dial.
    private func telURL(_ number: String) -> URL? {
        let digits = number.filter { $0.isNumber || $0 == "+" }
        return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
    }
}

#Preview("Directory") {
    NavigationStack {
        TeamDirectoryView()
            .environment(TeamStore(service: SampleTeamService()))
            .navigationTitle("Team")
    }
}

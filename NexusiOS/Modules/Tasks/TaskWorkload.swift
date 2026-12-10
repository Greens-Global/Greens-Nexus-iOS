import SwiftUI

/// Open work per person (views/more.jsx WorkloadView): each assignee's open
/// tasks and their estimated hours against a 40-hour week, red when over.
/// Nexus has no per-person capacity, so 40h is the web's fixed default.
struct TaskWorkloadView: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.openPerson) private var openPerson
    let tasks: [TaskItem]

    static let capacity = 40.0

    struct Load: Identifiable {
        let id: String
        var tasks = 0
        var hours = 0.0
        var unestimated = 0
    }

    static func loads(_ tasks: [TaskItem]) -> [Load] {
        var by: [String: Load] = [:]
        for t in tasks where t.isOpen && !t.isSection {
            for who in t.assigneeIds {
                var load = by[who] ?? Load(id: who)
                load.tasks += 1
                if let h = t.estimateHours { load.hours += h } else { load.unestimated += 1 }
                by[who] = load
            }
        }
        return by.values.sorted { ($0.hours, $0.tasks) > ($1.hours, $1.tasks) }
    }

    var body: some View {
        let rows = Self.loads(tasks)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Workload").font(NXType.heading).foregroundStyle(Color.nx.ink)
                    Text("Estimated hours of open tasks against a \(Int(Self.capacity))-hour week")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.nx.dim)
                }
                if rows.isEmpty {
                    EmptyStateView(systemImage: "person.2", tint: Color.nx.blueInk, headline: "No assigned open tasks",
                                   message: "Assign tasks and give them estimates to see who has how much.")
                        .frame(maxWidth: .infinity)
                        .nexusCard()
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { n, load in
                            if n > 0 { Divider().overlay(Color.nx.line) }
                            row(load)
                        }
                    }
                    .padding(.horizontal, NXSpace.cardPad)
                    .nexusCard()
                }
            }
            .padding(.horizontal, NXSpace.gutter)
            .padding(.bottom, 16)
        }
        .refreshable { await store.load() }
    }

    @ViewBuilder
    private func row(_ load: Load) -> some View {
        let over = load.hours > Self.capacity
        let content = HStack(spacing: 12) {
            PersonAvatar(email: load.id, size: 36)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(load.id == store.myEmail ? "You" : TaskPeople.displayName(for: load.id))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.nx.ink)
                        .lineLimit(1)
                    Spacer()
                    Text("\(Self.hours(load.hours)) / \(Int(Self.capacity))h")
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(over ? Color.nx.red : Color.nx.dim)
                }
                ProgressBar(value: load.hours, total: Self.capacity, color: over ? Color.nx.red : Color.nx.brand)
                Text(detail(load))
                    .font(.system(size: 13))
                    .foregroundStyle(over ? Color.nx.red : Color.nx.faint)
            }
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        if let openPerson {
            Button { openPerson(load.id) } label: { content }.buttonStyle(.plain)
        } else {
            content
        }
    }

    private func detail(_ load: Load) -> String {
        var parts = ["\(load.tasks) open task\(load.tasks == 1 ? "" : "s")"]
        if load.unestimated > 0 { parts.append("\(load.unestimated) without an estimate") }
        if load.hours > Self.capacity { parts.append("\(Self.hours(load.hours - Self.capacity)) over") }
        return parts.joined(separator: " · ")
    }

    static func hours(_ h: Double) -> String {
        h == h.rounded() ? "\(Int(h))h" : String(format: "%.1fh", h)
    }
}

import SwiftUI

/// New-ticket sheet (the web's Create a Ticket form, phone-sized): subject,
/// description, type, priority and an optional "on behalf of". Status and
/// assignee are never sent: tickets arrive unassigned for triage. Also
/// presented by the Help Center, pre-filled from an article.
struct CreateTicketView: View {
    @Environment(TicketsStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var subject: String
    @State private var details: String
    @State private var type: String
    @State private var priority: TaskPriority = .medium
    @State private var onBehalfOf = ""
    @State private var isSaving = false
    @FocusState private var subjectFocused: Bool

    init(subject: String = "", description: String = "", type: String = "") {
        _subject = State(initialValue: subject)
        _details = State(initialValue: description)
        // Only an intake type is offered; anything else opens on the default.
        let known = TicketTypeMeta.intake.contains { $0.key == type }
        _type = State(initialValue: known ? type : TicketTypeMeta.defaultIntake)
    }

    private var canSave: Bool {
        !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
    }

    /// Blank is fine (the ticket is yours); otherwise it must look like an email.
    private var behalfIsValid: Bool {
        let email = onBehalfOf.trimmingCharacters(in: .whitespaces)
        return email.isEmpty || (email.contains("@") && email.contains("."))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What's the problem?", text: $subject, axis: .vertical)
                        .font(.headline)
                        .focused($subjectFocused)
                    TextField("Describe what happened, and what you expected", text: $details, axis: .vertical)
                        .lineLimit(4...10)
                }
                Section {
                    Picker(selection: $type) {
                        ForEach(TicketTypeMeta.intake, id: \.key) { option in
                            Label(option.label, systemImage: TicketTypeMeta.symbol(for: option.key)).tag(option.key)
                        }
                    } label: {
                        Label("Type", systemImage: "tag")
                    }
                    Picker(selection: $priority) {
                        ForEach(TaskPriority.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label("Priority", systemImage: "flag")
                    }
                } footer: {
                    Text(typeHint)
                }
                Section {
                    TextField("Their email", text: $onBehalfOf)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("On behalf of")
                } footer: {
                    Text(behalfIsValid ? "Leave blank to raise it as yourself." : "That doesn't look like an email address.")
                        .foregroundStyle(behalfIsValid ? Color.nx.dim : Color.nx.redInk)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.nx.bg)
            .navigationTitle("New ticket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Submit", role: .nxConfirm, action: save)
                        .disabled(!canSave || !behalfIsValid)
                }
            }
            .onAppear { if subject.isEmpty { subjectFocused = true } }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(NXRadius.sheet)
        .tint(Color.nx.brand)
    }

    /// The one-line "which one am I?" under the type picker (ticketMeta.js hints).
    private var typeHint: String {
        switch type {
        case "incident": "Something is broken or stopped working: a system, a device, or something at a building."
        case "bug": "An app works, but does something wrong: a wrong number, a button that does nothing."
        case "feature_request": "An idea for something new, or a way to make something work better."
        case "access_request": "You need an account or a permission added, changed or removed."
        default: "None of these fit; the team will sort it out."
        }
    }

    private func save() {
        isSaving = true
        let email = onBehalfOf.trimmingCharacters(in: .whitespaces)
        let body = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = NewTicket(
            subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
            description: body.isEmpty ? "" : TicketHTML.paragraphs(body),
            type: type,
            priority: priority,
            requesterEmail: email.isEmpty ? nil : email
        )
        Task {
            if await store.create(new) != nil { dismiss() }
            isSaving = false
        }
    }
}

#Preview {
    CreateTicketView(subject: "Printer offline")
        .environment(TicketsStore(service: SampleTicketService()))
}

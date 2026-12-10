import SwiftUI
import Speech
import AVFoundation

// MARK: - Add several

/// Many tasks at once (AddSeveralModal.jsx): one per line, indent for a
/// subtask, sharing one project, section, assignees, due date and priority.
/// A pasted bulleted or numbered list works as-is.
struct AddSeveralSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var initialText = ""
    var projectId = ""
    var onAdded: () -> Void = {}

    @State private var text = ""
    @State private var project = ""
    @State private var section = ""
    @State private var assignees: [String] = []
    @State private var hasDue = false
    @State private var due = Date.now
    @State private var priority: TaskPriority = .medium
    @State private var pickingPeople = false
    @State private var checking = false
    @State private var errors: [String] = []
    @State private var warnings: [String] = []
    @State private var confirmedWarnings = false
    /// One per sheet, so a double tap can't add the list twice (the server
    /// refuses a repeated id).
    @State private var importId = UUID().uuidString

    private var rows: [ListedTask] { TaskListParser.parse(text) }

    var body: some View {
        let rows = rows
        let subtasks = rows.filter { $0.depth == 1 }.count
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 160)
                        .font(.body)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("One task per line\n    Indent a line for a subtask\nPaste a list — bullets and numbers are removed")
                                    .foregroundStyle(Color.nx.faint)
                                    .padding(.top, 8)
                                    .padding(.leading, 4)
                                    .allowsHitTesting(false)
                            }
                        }
                    HStack {
                        Button("Indent line", systemImage: "increase.indent") { indentLastLine(true) }
                        Button("Outdent", systemImage: "decrease.indent") { indentLastLine(false) }
                        Spacer()
                        Text(summary(rows.count - subtasks, subtasks))
                            .font(.footnote)
                            .foregroundStyle(Color.nx.dim)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                } header: {
                    Text("Tasks")
                }

                Section("For all of them") {
                    Picker(selection: $project) {
                        Text("No project").tag("")
                        ForEach(store.activeProjects) { Text($0.name).tag($0.id) }
                    } label: { Label("Project", systemImage: "folder") }
                    let sections = store.sections(inProject: project)
                    if !sections.isEmpty {
                        Picker(selection: $section) {
                            Text("No section").tag("")
                            ForEach(sections) { Text($0.name).tag($0.id) }
                        } label: { Label("Section", systemImage: "rectangle.stack") }
                    }
                    Button {
                        pickingPeople = true
                    } label: {
                        HStack {
                            Label("Assignees", systemImage: "person").foregroundStyle(Color.nx.ink)
                            Text("*").foregroundStyle(Color.nx.red)
                            Spacer()
                            PeopleSummary(emails: assignees, placeholder: "Assign to…")
                        }
                    }
                    Toggle(isOn: $hasDue.animation()) { Label("Due date", systemImage: "calendar") }
                    if hasDue {
                        DatePicker("Due", selection: $due, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                    }
                    Picker(selection: $priority) {
                        ForEach(TaskPriority.allCases) { Text($0.label).tag($0) }
                    } label: { Label("Priority", systemImage: "flag") }
                }

                if !errors.isEmpty || !warnings.isEmpty {
                    Section {
                        ForEach(errors, id: \.self) { Label($0, systemImage: "xmark.octagon.fill").foregroundStyle(Color.nx.red) }
                        ForEach(warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.nx.orange) }
                    }
                    .font(.footnote)
                }
            }
            .navigationTitle("Add several")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmedWarnings ? "Add anyway" : "Add \(rows.count)") { Task { await submit() } }
                        .disabled(rows.isEmpty || assignees.isEmpty || checking)
                }
            }
            .sheet(isPresented: $pickingPeople) {
                PeoplePickerSheet(title: "Assignees", selected: assignees) { assignees = $0 }
                    .environment(store)
            }
            .onAppear {
                if text.isEmpty { text = initialText }
                if project.isEmpty { project = projectId }
                if assignees.isEmpty { assignees = [store.myEmail] }
            }
            .onChange(of: text) { resetCheck() }
            .onChange(of: project) { section = ""; resetCheck() }
        }
        .presentationDetents([.large])
    }

    private func summary(_ tasks: Int, _ subtasks: Int) -> String {
        var parts = ["\(tasks) task\(tasks == 1 ? "" : "s")"]
        if subtasks > 0 { parts.append("\(subtasks) subtask\(subtasks == 1 ? "" : "s")") }
        if !hasDue { parts.append("no due date") }
        return parts.joined(separator: ", ")
    }

    private func resetCheck() {
        errors = []
        warnings = []
        confirmedWarnings = false
    }

    /// Adds or removes a tab at the start of the last line (where you're typing).
    private func indentLastLine(_ indent: Bool) {
        var lines = text.components(separatedBy: "\n")
        guard var last = lines.popLast() else { return }
        if indent { last = "\t" + last } else if last.hasPrefix("\t") { last.removeFirst() } else if last.hasPrefix("  ") { last.removeFirst(2) }
        lines.append(last)
        text = lines.joined(separator: "\n")
    }

    private func body(dryRun: Bool) -> TaskImportBody {
        let dueOn = hasDue ? TaskDay.string(from: due) : ""
        return TaskImportBody(projectId: project, sectionId: section, source: text.contains("\n") && text == initialText ? "paste" : "typed",
                              importId: importId, dryRun: dryRun,
                              rows: rows.map { r in
                                  .init(row: r.id, title: r.title, parent: r.parentRow.map(String.init),
                                        assignees: assignees.joined(separator: ", "), due: dueOn, priority: priority.rawValue)
                              })
    }

    /// Dry run first: errors block, warnings need a second tap.
    private func submit() async {
        checking = true
        defer { checking = false }
        do {
            if !confirmedWarnings {
                let check = try await store.service.importTasks(body(dryRun: true))
                errors = check.errors
                warnings = check.warnings
                guard errors.isEmpty else { return }
                if !warnings.isEmpty {
                    confirmedWarnings = true
                    return
                }
            }
            _ = try await store.service.importTasks(body(dryRun: false))
            await store.load()
            dismiss()
            onAdded()
        } catch {
            errors = [error.localizedDescription]
        }
    }
}

// MARK: - Say it

/// On-device speech to text for "Say it".
@Observable
final class SpeechListener {
    private(set) var transcript = ""
    private(set) var isListening = false
    var problem: String?

    private let recognizer = SFSpeechRecognizer()
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start() async {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard speech == .authorized else {
            problem = "Allow Speech Recognition for Nexus in Settings to use Say it."
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = "Allow the microphone for Nexus in Settings to use Say it."
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            self.request = request
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            // Deprecated in iOS 27 in favour of Speech's CaptureInputSequenceProvider;
            // still works, and keeps Say it on the long-standing recognizer.
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            transcript = ""
            isListening = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let done = error != nil || result?.isFinal == true
                Task { @MainActor in
                    guard let self else { return }
                    if let text { self.transcript = text }
                    if done { self.stop() }
                }
            }
        } catch {
            problem = error.localizedDescription
            stop()
        }
    }

    func stop() {
        guard isListening || engine.isRunning else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Speak a task: "Call the landlord tomorrow, high priority, for Alex".
/// What was understood shows as chips; tap one's ✕ to drop it. Use fills
/// the create form, it doesn't save on its own.
struct SayItSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onUse: (SpokenTask) -> Void

    @State private var listener = SpeechListener()
    @State private var typed = ""
    @State private var ignored: Set<SpokenTask.Match.Kind> = []

    private var source: String { listener.isListening || typed.isEmpty ? listener.transcript : typed }

    private var parsed: SpokenTask {
        SpokenTaskParser.parse(source, people: store.knownPeople, myEmail: store.myEmail, ignore: ignored)
    }

    var body: some View {
        let result = parsed
        NavigationStack {
            VStack(spacing: 20) {
                Button {
                    if listener.isListening { listener.stop() } else { Task { await listener.start() } }
                } label: {
                    Image(systemName: listener.isListening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 92, height: 92)
                        .background(listener.isListening ? Color.nx.red : Color.nx.brand, in: Circle())
                        .symbolEffect(.pulse, isActive: listener.isListening)
                }
                .accessibilityLabel(listener.isListening ? "Stop listening" : "Start listening")
                Text(listener.isListening ? "Listening…" : "Tap and say the task, its date, priority and who it's for.")
                    .font(.subheadline)
                    .foregroundStyle(Color.nx.dim)
                    .multilineTextAlignment(.center)

                TextField("Or type it: “Send the report Friday, urgent, for Priya”", text: Binding(
                    get: { listener.isListening ? listener.transcript : (typed.isEmpty ? listener.transcript : typed) },
                    set: { typed = $0 }
                ), axis: .vertical)
                .lineLimit(2...5)
                .padding(14)
                .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .disabled(listener.isListening)

                if !source.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledContent("Title", value: result.title.isEmpty ? "—" : result.title)
                        FlowLayout(spacing: 8) {
                            ForEach(result.matched) { match in
                                chip(match)
                            }
                            ForEach(Array(ignored), id: \.rawValue) { kind in
                                Button("Use \(kind.rawValue) again", systemImage: "arrow.uturn.backward") { ignored.remove(kind) }
                                    .font(.caption)
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.nx.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if let problem = listener.problem {
                    Text(problem).font(.footnote).foregroundStyle(Color.nx.red)
                }
                Spacer()
            }
            .padding(NXSpace.gutter)
            .navigationTitle("Say it")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { listener.stop(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        listener.stop()
                        onUse(parsed)
                        dismiss()
                    }
                    .disabled(result.title.isEmpty)
                }
            }
            .onDisappear { listener.stop() }
        }
        .presentationDetents([.large])
    }

    private func chip(_ match: SpokenTask.Match) -> some View {
        HStack(spacing: 6) {
            Image(systemName: match.kind == .due ? "calendar" : match.kind == .priority ? "flag.fill" : "person.fill")
            Text(match.value)
            Button("Remove", systemImage: "xmark") { ignored.insert(match.kind) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color.nx.brand)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.nx.brand.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(match.kind.rawValue): \(match.value), heard “\(match.words)”")
    }
}

// MARK: - Templates

/// Make a task from a template: pick one, name it, give it a due date
/// (subtasks are dated from it) and a project.
struct TemplatePickerSheet: View {
    @Environment(TasksStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var projectId = ""
    var onCreated: (TaskItem) -> Void = { _ in }

    @State private var templates: [TaskTemplate]?
    @State private var chosen: TaskTemplate?
    @State private var title = ""
    @State private var hasDue = true
    @State private var due = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var project = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Group {
                if let chosen {
                    Form {
                        Section {
                            TextField("Task name", text: $title)
                        } footer: {
                            Text([chosen.subtaskCount > 0 ? "\(chosen.subtaskCount) subtasks" : "",
                                  chosen.checklistCount > 0 ? "\(chosen.checklistCount) checklist items" : ""]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                        }
                        Section {
                            Toggle(isOn: $hasDue.animation()) { Label("Due date", systemImage: "calendar") }
                            if hasDue {
                                DatePicker("Due", selection: $due, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                            }
                            Picker(selection: $project) {
                                Text("Template's project").tag("__template")
                                Text("No project").tag("")
                                ForEach(store.activeProjects) { Text($0.name).tag($0.id) }
                            } label: { Label("Project", systemImage: "folder") }
                        } footer: {
                            Text("Subtask due dates are set relative to this due date.")
                        }
                    }
                } else if let templates {
                    List(templates) { template in
                        Button {
                            choose(template)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(template.name).font(.body.weight(.semibold)).foregroundStyle(Color.nx.ink)
                                if !template.description.isEmpty {
                                    Text(template.description).font(.caption).foregroundStyle(Color.nx.dim).lineLimit(2)
                                }
                            }
                        }
                    }
                    .overlay {
                        if templates.isEmpty {
                            ContentUnavailableView("No templates yet", systemImage: "doc.on.doc",
                                                   description: Text("Save a task as a template on the website to reuse it here."))
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(chosen?.name ?? "From a template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(chosen == nil ? "Cancel" : "Back") { if chosen == nil { dismiss() } else { chosen = nil } }
                }
                if chosen != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create") { Task { await create() } }
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                    }
                }
            }
            .task { templates = (try? await store.service.fetchTemplates()) ?? [] }
        }
        .presentationDetents([.large])
    }

    private func choose(_ template: TaskTemplate) {
        title = template.name
        project = projectId.isEmpty ? "__template" : projectId
        chosen = template
    }

    private func create() async {
        guard let chosen else { return }
        saving = true
        defer { saving = false }
        do {
            let made = try await store.service.useTemplate(id: chosen.id, title: title.trimmingCharacters(in: .whitespaces),
                                                           dueOn: hasDue ? TaskDay.string(from: due) : "",
                                                           projectId: project == "__template" ? nil : project)
            await store.load()
            dismiss()
            onCreated(made)
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}

import SwiftUI
import UIKit
import PhotosUI

// Rich task descriptions (RichDescription.jsx). The web stores TipTap HTML:
// paragraphs, bold / italic / underline / strike, links and images; older
// descriptions are plain text. Here the description is edited in a UIKit
// text view (whose Format menu gives B / I / U) and written back as that
// same small HTML vocabulary, so the web's editor reads it unchanged.

/// HTML ⇄ attributed text for the subset the web's sanitizer allows.
enum RichHTML {
    /// Marks an inline image with the address it came from, so it can be
    /// written back as `<img src>`.
    static let imageSource = NSAttributedString.Key("nexusImageSource")

    static func isHTML(_ text: String) -> Bool {
        text.range(of: #"<(p|br|strong|b|em|i|u|s|ul|ol|li|a|img|h[1-4]|blockquote)[\s>/]"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isEmpty(_ text: String) -> Bool {
        let stripped = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty && !text.contains("<img")
    }

    // MARK: Reading

    static func attributed(from text: String, font: UIFont) -> NSAttributedString {
        guard isHTML(text) else {
            return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.label])
        }
        // Images become placeholders the HTML importer won't try to fetch.
        var sources: [String] = []
        let imgPattern = #"<img[^>]*src\s*=\s*"([^"]*)"[^>]*>"#
        var html = text
        if let regex = try? NSRegularExpression(pattern: imgPattern, options: .caseInsensitive) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                sources.insert(ns.substring(with: match.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&"), at: 0)
                html = (html as NSString).replacingCharacters(in: match.range, with: "[[nexus-img-\(sources.count - 1)]]")
            }
            // Indices were assigned back to front; renumber front to back.
            var n = 0
            html = html.replacingOccurrences(of: #"\[\[nexus-img-\d+\]\]"#, with: "§IMG§", options: .regularExpression)
            while let r = html.range(of: "§IMG§") {
                html.replaceSubrange(r, with: "[[nexus-img-\(n)]]")
                n += 1
            }
        }
        guard let data = html.data(using: .utf8),
              let parsed = try? NSMutableAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil) else {
            return NSAttributedString(string: text, attributes: [.font: font])
        }
        // The importer uses Times and fixed sizes; keep only bold / italic.
        let whole = NSRange(location: 0, length: parsed.length)
        parsed.enumerateAttribute(.font, in: whole) { value, range, _ in
            let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            var descriptor = font.fontDescriptor
            if let styled = descriptor.withSymbolicTraits(traits.intersection([.traitBold, .traitItalic])) { descriptor = styled }
            parsed.addAttribute(.font, value: UIFont(descriptor: descriptor, size: font.pointSize), range: range)
        }
        parsed.addAttribute(.foregroundColor, value: UIColor.label, range: whole)
        parsed.removeAttribute(.paragraphStyle, range: whole)
        // Drop the importer's trailing newline.
        while parsed.string.hasSuffix("\n") { parsed.deleteCharacters(in: NSRange(location: parsed.length - 1, length: 1)) }
        // Put the images back as attachments.
        for (n, source) in sources.enumerated().reversed() {
            let token = "[[nexus-img-\(n)]]"
            let range = (parsed.string as NSString).range(of: token)
            guard range.location != NSNotFound else { continue }
            parsed.replaceCharacters(in: range, with: imageAttachment(source: source))
        }
        return parsed
    }

    /// An image attachment showing the picture once it's loaded.
    static func imageAttachment(source: String, image: UIImage? = nil) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = image ?? inlineImage(source) ?? UIImage(systemName: "photo")
        let maxWidth: CGFloat = 280
        if let size = attachment.image?.size, size.width > 0 {
            let scale = min(1, maxWidth / size.width)
            attachment.bounds = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        }
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttribute(imageSource, value: source, range: NSRange(location: 0, length: result.length))
        return result
    }

    /// A `data:image/…` address decoded; stored images load later.
    static func inlineImage(_ source: String) -> UIImage? {
        guard source.hasPrefix("data:image"), let comma = source.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(source[source.index(after: comma)...])).flatMap(UIImage.init(data:))
    }

    // MARK: Writing

    /// Paragraphs and inline styles as TipTap-style HTML; plain text when
    /// there's no formatting at all, so simple descriptions stay simple.
    static func html(from text: NSAttributedString) -> String {
        var formatted = false
        var paragraphs: [String] = []
        let ns = text.string as NSString
        var start = 0
        while start <= ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: min(start, ns.length), length: 0))
            var content = NSRange(location: lineRange.location, length: lineRange.length)
            while content.length > 0, let scalar = UnicodeScalar(ns.character(at: content.location + content.length - 1)),
                  CharacterSet.newlines.contains(scalar) {
                content.length -= 1
            }
            var html = ""
            if content.length > 0 {
                text.enumerateAttributes(in: content) { attrs, range, _ in
                    if let source = attrs[imageSource] as? String {
                        html += "<img src=\"\(escape(source))\">"
                        formatted = true
                        return
                    }
                    var piece = escape(ns.substring(with: range))
                    let traits = (attrs[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
                    if traits.contains(.traitBold) { piece = "<strong>\(piece)</strong>"; formatted = true }
                    if traits.contains(.traitItalic) { piece = "<em>\(piece)</em>"; formatted = true }
                    // Links come in underlined; that's their look, not an <u>.
                    if attrs[.link] == nil, let u = attrs[.underlineStyle] as? Int, u != 0 { piece = "<u>\(piece)</u>"; formatted = true }
                    if let s = attrs[.strikethroughStyle] as? Int, s != 0 { piece = "<s>\(piece)</s>"; formatted = true }
                    if let link = attrs[.link] {
                        let href = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
                        if !href.isEmpty { piece = "<a href=\"\(escape(href))\">\(piece)</a>"; formatted = true }
                    }
                    html += piece
                }
            }
            paragraphs.append(html)
            if lineRange.location + lineRange.length >= ns.length { break }
            start = lineRange.location + lineRange.length
        }
        guard formatted else { return text.string }
        return paragraphs.map { $0.isEmpty ? "<p></p>" : "<p>\($0)</p>" }.joined()
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Editor

/// A self-sizing UITextView with the system Format menu (B / I / U),
/// inline images and links.
struct RichTextView: UIViewRepresentable {
    @Binding var text: NSAttributedString
    var placeholder = "Add details"
    /// Hands the view to the parent so it can insert at the cursor.
    var onReady: (UITextView) -> Void = { _ in }
    var onEndEditing: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.allowsEditingTextAttributes = true
        view.dataDetectorTypes = []
        view.delegate = context.coordinator
        view.attributedText = text
        view.inputAccessoryView = context.coordinator.formatBar(for: view)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.showPlaceholder(view)
        onReady(view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if !view.isFirstResponder, !view.attributedText.isEqual(to: text) {
            view.attributedText = text
            context.coordinator.showPlaceholder(view)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fitted.height, 66))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichTextView
        private let placeholderLabel = UILabel()

        init(_ parent: RichTextView) { self.parent = parent }

        /// Bold / Italic / Underline on a bar above the keyboard: always in
        /// reach while typing, and never under the Cut / Copy / Paste menu.
        func formatBar(for view: UITextView) -> UIToolbar {
            let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
            func item(_ symbol: String, _ label: String, _ apply: @escaping (UITextView) -> Void) -> UIBarButtonItem {
                let button = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { [weak self, weak view] _ in
                    guard let self, let view else { return }
                    apply(view)
                    self.textViewDidChange(view)
                })
                button.accessibilityLabel = label
                return button
            }
            bar.items = [
                item("bold", "Bold") { $0.toggleBoldface(nil) },
                item("italic", "Italic") { $0.toggleItalics(nil) },
                item("underline", "Underline") { $0.toggleUnderline(nil) },
                .flexibleSpace(),
                UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak view] _ in view?.resignFirstResponder() }),
            ]
            bar.sizeToFit()
            return bar
        }

        func showPlaceholder(_ view: UITextView) {
            if placeholderLabel.superview == nil {
                placeholderLabel.text = parent.placeholder
                placeholderLabel.font = .preferredFont(forTextStyle: .body)
                placeholderLabel.textColor = .placeholderText
                placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(placeholderLabel)
                NSLayoutConstraint.activate([
                    placeholderLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
                    placeholderLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                ])
            }
            placeholderLabel.isHidden = view.attributedText.length > 0
        }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.attributedText
            showPlaceholder(view)
            view.invalidateIntrinsicContentSize()
        }

        func textViewDidEndEditing(_ view: UITextView) {
            parent.text = view.attributedText
            parent.onEndEditing()
        }
    }
}

/// The task's Description: rich text with Format (bold, italic, underline)
/// from the edit menu and a button to insert a photo. Saves when editing
/// ends, as the web editor does on blur.
struct RichDescriptionField: View {
    @Environment(TasksStore.self) private var store
    let task: TaskItem

    @State private var text = NSAttributedString()
    @State private var textView: UITextView?
    @State private var photo: PhotosPickerItem?
    @State private var uploading = false
    @State private var loadedFor = ""

    private let font = UIFont.preferredFont(forTextStyle: .body)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Bold, Italic and Underline are above the keyboard.")
                    .font(.caption2)
                    .foregroundStyle(Color.nx.faint)
                Spacer()
                if uploading { ProgressView().controlSize(.small) }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Insert photo", systemImage: "photo.badge.plus")
                        .frame(minHeight: 44)
                }
                .disabled(uploading)
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
            RichTextView(text: $text, onReady: { view in
                Task { @MainActor in textView = view }
            }, onEndEditing: save)
        }
        .onAppear(perform: load)
        .onChange(of: task.description) { if textView?.isFirstResponder != true { load() } }
        .task(id: text.length) { await loadRemoteImages() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await insert(item) }
        }
    }

    /// The HTML importer runs the main run loop, so it waits until SwiftUI
    /// has finished drawing rather than running inside an update.
    private func load() {
        guard loadedFor != task.description || text.length == 0 else { return }
        let source = task.description
        loadedFor = source
        Task { @MainActor in
            text = RichHTML.attributed(from: source, font: font)
        }
    }

    private func save() {
        let html = RichHTML.html(from: text)
        let value = RichHTML.isEmpty(html) ? "" : html
        guard value != task.description else { return }
        loadedFor = value
        Task { await store.update(task.id, TaskPatch(description: value)) { $0.description = value } }
    }

    /// Uploads the photo as a task attachment, then shows it inline at the
    /// cursor, pointing at the stored copy (RichDescription.jsx's flow).
    private func insert(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
        // Inline images are kept small: a phone photo re-encoded at 1600px.
        let scaled = image.preparingThumbnail(of: CGSize(width: 1600, height: 1600 * image.size.height / max(image.size.width, 1))) ?? image
        guard let jpeg = scaled.jpegData(compressionQuality: 0.8) else { return }
        uploading = true
        defer { uploading = false }
        let upload = AttachmentUpload(name: "Image \(Date.now.formatted(.dateTime.hour().minute().second())).jpg", data: jpeg, type: .jpeg)
        guard let stored = await store.attachmentWrite(task.id, { try await store.service.uploadAttachment(taskId: task.id, upload) }) else { return }
        let piece = RichHTML.imageAttachment(source: stored.url, image: scaled)
        let mutable = NSMutableAttributedString(attributedString: text)
        let at = min(textView?.selectedRange.location ?? mutable.length, mutable.length)
        mutable.insert(NSAttributedString(string: "\n"), at: at)
        mutable.insert(piece, at: at + 1)
        mutable.insert(NSAttributedString(string: "\n", attributes: [.font: font]), at: at + 1 + piece.length)
        text = mutable
        textView?.attributedText = mutable
        save()
    }

    /// Stored (http) images arrive after the text; swap them in as they load.
    private func loadRemoteImages() async {
        var pending: [(NSRange, String)] = []
        text.enumerateAttribute(RichHTML.imageSource, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let source = value as? String, source.hasPrefix("http"),
               let attachment = text.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment,
               attachment.image?.isSymbolImage == true {
                pending.append((range, source))
            }
        }
        guard !pending.isEmpty else { return }
        let mutable = NSMutableAttributedString(attributedString: text)
        var changed = false
        for (range, source) in pending.reversed() {
            guard let url = URL(string: source),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else { continue }
            mutable.replaceCharacters(in: range, with: RichHTML.imageAttachment(source: source, image: image))
            changed = true
        }
        if changed, textView?.isFirstResponder != true {
            text = mutable
        }
    }
}

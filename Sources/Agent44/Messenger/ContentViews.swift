#if canImport(UIKit)
    import SwiftUI
    import UIKit
    import ImageIO
    import PhotosUI
    import UniformTypeIdentifiers
    import Agent44Core

    /// A picker, a field, a carousel, a file, a GIF or audio in a message.
    struct RichContentView: View {
        @EnvironmentObject var context: SDKContext
        let content: MessageContent
        let entry: ChatEntry
        let busy: Bool
        let palette: Palette
        let fonts: Fonts
        let onChoose: (PickerContent, PickerChoice) -> Void
        let onSubmit: (FieldContent, String) -> Void
        var onConfirm: (ConfirmContent, Bool) -> Void = { _, _ in }

        var body: some View {
            switch content {
            case .text(let text):
                Text(text).font(fonts.body).foregroundColor(palette.text)
            case .picker(let picker):
                PickerView(picker: picker, busy: busy, palette: palette, fonts: fonts) { onChoose(picker, $0) }
            case .field(let field):
                FieldView(field: field, busy: busy, palette: palette, fonts: fonts) { onSubmit(field, $0) }
            case .carousel(let carousel):
                CarouselView(carousel: carousel, palette: palette, fonts: fonts)
            case .confirm(let card):
                ConfirmView(card: card, busy: busy, palette: palette, fonts: fonts) { onConfirm(card, $0) }
            case .file(let name, let url, _):
                Button {
                    context.openLink(url)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc").accessibilityHidden(true)
                        Text(name).font(fonts.callout).lineLimit(1)
                    }
                    .foregroundColor(palette.text)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
                }
                .buttonStyle(.plain)
            case .animation(let url, _):
                AnimatedImageView(url: url)
                    .frame(width: 220, height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel(context.strings.gif)
            case .audio(let url, _, let duration):
                Button {
                    context.openLink(url)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.circle.fill").font(.system(size: 22)).accessibilityHidden(true)
                        Text(duration > 0 ? String(format: "%d:%02d", duration / 60, duration % 60) : "Audio").font(fonts.callout)
                    }
                    .foregroundColor(palette.text)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// The AI agent asking the user to confirm an action: Confirm and Cancel while it's
    /// open, then how it went.
    struct ConfirmView: View {
        @EnvironmentObject var context: SDKContext
        let card: ConfirmContent
        let busy: Bool
        let palette: Palette
        let fonts: Fonts
        let decide: (Bool) -> Void

        private var outcome: String? {
            let strings = context.strings
            switch card.status {
            case .waiting: return card.isOpen() ? nil : strings.confirmExpired
            case .confirmed: return strings.confirmWorking
            case .done: return strings.confirmDone
            case .failed: return strings.confirmFailed
            case .cancelled: return strings.confirmCancelled
            case .expired: return strings.confirmExpired
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(card.title).font(fonts.font(15, .semibold, relativeTo: .body)).foregroundColor(palette.text)
                    .accessibilityAddTraits(.isHeader)
                if !card.body.isEmpty {
                    Text(card.body).font(fonts.font(14, relativeTo: .callout)).foregroundColor(palette.muted).padding(.top, 4)
                }
                if let outcome {
                    Text(outcome).font(fonts.footnote).foregroundColor(palette.muted).padding(.top, 12)
                } else {
                    VStack(spacing: 8) {
                        Button {
                            decide(true)
                        } label: {
                            Text(card.confirmLabel).font(fonts.bodyMedium).foregroundColor(palette.onStrong)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: 12).fill(palette.strong.opacity(busy ? 0.5 : 1)))
                        }
                        .buttonStyle(.plain)
                        Button {
                            decide(false)
                        } label: {
                            Text(card.cancelLabel).font(fonts.bodyMedium).foregroundColor(palette.text)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border))
                        }
                        .buttonStyle(.plain)
                    }
                    .disabled(busy)
                    .padding(.top, 12)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.border))
            // VoiceOver hears how the action went as it changes (working, done, failed…),
            // not when the card is first drawn.
            .onChange(of: outcome) { line in
                if let line { UIAccessibility.post(notification: .announcement, argument: line) }
            }
        }
    }

    /// The question and its choices. Once answered, the chosen one stays highlighted.
    struct PickerView: View {
        let picker: PickerContent
        let busy: Bool
        let palette: Palette
        let fonts: Fonts
        let choose: (PickerChoice) -> Void

        var body: some View {
            let answered = picker.selected != nil
            VStack(alignment: .leading, spacing: 8) {
                if !picker.text.isEmpty {
                    Text(picker.text).font(fonts.body).foregroundColor(palette.text)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.border))
                }
                ForEach(picker.choices, id: \.value) { choice in
                    Button {
                        choose(choice)
                    } label: {
                        HStack(spacing: 8) {
                            if let icon = choice.icon { Text(icon) }
                            Text(choice.label).font(fonts.bodyMedium)
                            Spacer(minLength: 0)
                            if choice.selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                        .foregroundColor(choice.selected ? palette.onBrandTint : palette.text)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 14).fill(choice.selected ? palette.brandTint : palette.card))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(choice.selected ? palette.brand : palette.border))
                        .opacity(answered && !choice.selected ? 0.5 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(answered || busy)
                    .accessibilityAddTraits(choice.selected ? .isSelected : [])
                }
                if busy { ProgressView().padding(.leading, 4) }
            }
        }
    }

    /// The question and a text box; once answered, the answer.
    struct FieldView: View {
        @EnvironmentObject var context: SDKContext
        let field: FieldContent
        let busy: Bool
        let palette: Palette
        let fonts: Fonts
        let submit: (String) -> Void
        @State private var text = ""
        @State private var invalid = false

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                if !field.text.isEmpty { Text(field.text).font(fonts.body).foregroundColor(palette.text) }
                if let value = field.value {
                    HStack {
                        Text(value).font(fonts.bodyMedium).foregroundColor(palette.text)
                        Spacer()
                        Image(systemName: "checkmark.circle.fill").foregroundColor(palette.brandText).accessibilityHidden(true)
                    }
                } else {
                    HStack(spacing: 8) {
                        TextField(field.explain.isEmpty && field.isEmail ? context.strings.emailCaptureHint : field.explain, text: $text)
                            .font(fonts.body)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(field.isEmail ? .emailAddress : .default)
                            .textContentType(field.isEmail ? .emailAddress : nil)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(palette.page))
                            .onSubmit(send)
                        Button(action: send) {
                            if busy { ProgressView() } else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 28)) }
                        }
                        .foregroundColor(palette.strong)
                        .disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel(context.strings.submit)
                    }
                    if invalid {
                        Text(context.strings.emailCaptureInvalid).font(fonts.footnote).foregroundColor(Palette.danger)
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.border))
        }

        private func send() {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !busy else { return }
            invalid = field.isEmail && !ConversationController.looksLikeEmail(value)
            if !invalid { submit(value) }
        }
    }

    /// Cards the user swipes through, each with its links.
    struct CarouselView: View {
        @EnvironmentObject var context: SDKContext
        let carousel: CarouselContent
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                if !carousel.text.isEmpty { Text(carousel.text).font(fonts.body).foregroundColor(palette.text) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(Array(carousel.targets.enumerated()), id: \.offset) { _, target in
                            VStack(alignment: .leading, spacing: 8) {
                                if let image = target.image {
                                    RemoteImage(url: image, placeholder: palette.chip).frame(height: 120).clipped()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(target.title).font(fonts.headline).foregroundColor(palette.text)
                                    if !target.description.isEmpty {
                                        Text(target.description).font(fonts.footnote).foregroundColor(palette.muted).lineLimit(3)
                                    }
                                    ForEach(Array(target.actions.enumerated()), id: \.offset) { _, action in
                                        Button(action.label) { context.openLink(action.url) }
                                            .font(fonts.font(15, .semibold, relativeTo: .callout))
                                            .foregroundColor(palette.brandText)
                                            .padding(.top, 4)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.bottom, 12)
                                .padding(.top, target.image == nil ? 12 : 0)
                            }
                            .frame(width: 230, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16).fill(palette.card))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.border))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
            }
        }
    }

    /// An attachment from the server: images inline (tap for full size), other files as chips.
    struct AttachmentView: View {
        @EnvironmentObject var context: SDKContext
        let attachment: Attachment
        let palette: Palette
        let fonts: Fonts
        @State private var viewing = false

        var body: some View {
            if attachment.isImage {
                RemoteImage(url: attachment.url, placeholder: palette.chip)
                    .frame(width: 220, height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .onTapGesture { viewing = true }
                    .accessibilityLabel(Text(attachment.name))
                    .accessibilityAddTraits(.isImage)
                    .fullScreenCover(isPresented: $viewing) { ImageViewer(url: attachment.url, alt: attachment.name) { viewing = false } }
            } else {
                Button {
                    context.openLink(attachment.url)
                } label: {
                    FileChipLabel(name: attachment.name, size: attachment.size, palette: palette, fonts: fonts)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// A file on its way: the picked image itself, or a chip.
    struct OutgoingAttachmentView: View {
        let attachment: OutgoingAttachment
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            if let data = attachment.data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 220, height: 160).clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel(Text(attachment.name))
            } else {
                FileChipLabel(name: attachment.name, size: attachment.size, palette: palette, fonts: fonts)
            }
        }
    }

    struct FileChipLabel: View {
        let name: String
        let size: Int
        let palette: Palette
        let fonts: Fonts

        var body: some View {
            HStack(spacing: 8) {
                Image(systemName: "doc.fill").foregroundColor(palette.muted).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(fonts.callout).foregroundColor(palette.text).lineLimit(1)
                    if size > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)).font(fonts.caption).foregroundColor(palette.muted)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(palette.page))
        }
    }

    /// A GIF, animated.
    struct AnimatedImageView: UIViewRepresentable {
        let url: String

        func makeUIView(context: Context) -> UIImageView {
            let view = UIImageView()
            view.contentMode = .scaleAspectFill
            view.clipsToBounds = true
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            guard let parsed = URL(string: url) else { return view }
            URLSession.shared.dataTask(with: parsed) { data, _, _ in
                guard let data, let image = Self.animated(data) else { return }
                DispatchQueue.main.async { view.image = image }
            }.resume()
            return view
        }

        func updateUIView(_ uiView: UIImageView, context: Context) {}

        static func animated(_ data: Data) -> UIImage? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return UIImage(data: data) }
            let count = CGImageSourceGetCount(source)
            guard count > 1 else { return UIImage(data: data) }
            var frames: [UIImage] = []
            var duration = 0.0
            for i in 0..<count {
                guard let cg = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
                frames.append(UIImage(cgImage: cg))
                let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
                let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                duration += (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            }
            return UIImage.animatedImage(with: frames, duration: duration)
        }
    }

    // MARK: Picking files

    enum AttachmentSource: String, Identifiable {
        case photo, file
        var id: String { rawValue }
    }

    struct PickedFile {
        let data: Data
        let filename: String
    }

    /// The system's photo picker (no permission needed) or document picker.
    struct AttachmentPicker: UIViewControllerRepresentable {
        let source: AttachmentSource
        let picked: (PickedFile?) -> Void
        let failed: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeUIViewController(context: Context) -> UIViewController {
            switch source {
            case .photo:
                var config = PHPickerConfiguration()
                config.filter = .images
                config.selectionLimit = 1
                let picker = PHPickerViewController(configuration: config)
                picker.delegate = context.coordinator
                return picker
            case .file:
                let types: [UTType] = [.png, .jpeg, .webP, .gif, .pdf, .plainText]
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
                picker.allowsMultipleSelection = false
                picker.delegate = context.coordinator
                return picker
            }
        }

        func updateUIViewController(_ controller: UIViewController, context: Context) {}

        final class Coordinator: NSObject, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
            init(_ parent: AttachmentPicker) { self.parent = parent }
            let parent: AttachmentPicker

            func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
                guard let provider = results.first?.itemProvider else { return parent.picked(nil) }
                // PNG and GIF keep their type; anything else (HEIC included) becomes a JPEG.
                let keep: UTType? = [UTType.png, .gif, .webP, .jpeg].first { provider.hasItemConformingToTypeIdentifier($0.identifier) }
                let parent = self.parent
                if let keep, keep != .jpeg {
                    provider.loadDataRepresentation(forTypeIdentifier: keep.identifier) { data, _ in
                        DispatchQueue.main.async {
                            guard let data else { return parent.failed() }
                            parent.picked(PickedFile(data: data, filename: "photo.\(keep.preferredFilenameExtension ?? "png")"))
                        }
                    }
                    return
                }
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    let data = (object as? UIImage).flatMap { Self.jpeg($0) }
                    DispatchQueue.main.async {
                        guard let data else { return parent.failed() }
                        parent.picked(PickedFile(data: data, filename: "photo.jpg"))
                    }
                }
            }

            /// A JPEG under the 10 MB limit: smaller and smaller until it fits.
            static func jpeg(_ image: UIImage) -> Data? {
                var quality: CGFloat = 0.85
                var data = image.jpegData(compressionQuality: quality)
                while let d = data, d.count > ConversationsAPI.maxAttachmentBytes, quality > 0.2 {
                    quality -= 0.2
                    data = image.jpegData(compressionQuality: quality)
                }
                return data
            }

            func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
                guard let url = urls.first else { return parent.picked(nil) }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return parent.failed() }
                parent.picked(PickedFile(data: data, filename: url.lastPathComponent))
            }

            func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { parent.picked(nil) }
        }
    }
#endif

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Presents the Files picker directly from the top-most view controller.
/// Wrapping UIDocumentPickerViewController in a SwiftUI `.sheet` makes the picker dismiss itself while SwiftUI
/// also dismisses the sheet; on iOS 15/16 the first pick is then often lost ("要选两遍才能选到").
@MainActor
enum FilePicker {
    private static var active: Delegate?

    static func present(_ types: [UTType], asCopy: Bool = true, completion: @escaping @MainActor (URL?) -> Void) {
        guard active == nil, let top = topController() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: asCopy)
        picker.allowsMultipleSelection = false
        let delegate = Delegate { url in
            active = nil
            completion(url)
        }
        active = delegate
        picker.delegate = delegate
        top.present(picker, animated: true)
    }

    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    @MainActor
    final class Delegate: NSObject, UIDocumentPickerDelegate {
        let finish: @MainActor (URL?) -> Void
        init(_ finish: @escaping @MainActor (URL?) -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    }
}

/// Small sheet for typing a name or ID. Replaces `.alert { TextField }`, which on iOS 15 has no text field at all
/// and on iOS 16 often shows the prefilled text as empty.
struct NameEntrySheet: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let title: String
    let label: String
    let placeholder: String
    var message: String? = nil
    var confirm = "保存"
    var limit = 40
    let onSave: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(title: String, label: String = "音色名称", placeholder: String = "给它起个名字", initial: String,
         message: String? = nil, confirm: String = "保存", limit: Int = 40, onSave: @escaping (String) -> Void) {
        self.title = title
        self.label = label
        self.placeholder = placeholder
        self.message = message
        self.confirm = confirm
        self.limit = limit
        self.onSave = onSave
        _text = State(initialValue: String(initial.prefix(limit)))
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 12) {
                Text(label).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
                HStack(spacing: 8) {
                    TextField(placeholder, text: $text)
                        .font(.system(size: 17)).foregroundColor(theme.text)
                        .focused($focused)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.done).onSubmit(save)
                        .accessibilityIdentifier("name-entry-field")
                    if !text.isEmpty {
                        Button { text = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(theme.secondary.opacity(0.6)).frame(width: 32, height: 32)
                        }
                        .accessibilityLabel("清空")
                    }
                }
                .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.accent.opacity(focused ? 0.6 : 0.25), lineWidth: 1))
                HStack {
                    if let message { Text(message).font(.caption).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true) }
                    Spacer()
                    Text("\(text.count) / \(limit)").font(.system(size: 12, design: .monospaced))
                        .foregroundColor(text.count > limit ? theme.danger : theme.secondary)
                }
                Button(action: save) {
                    Text(confirm).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .opacity(trimmed.isEmpty || text.count > limit ? 0.5 : 1)
                }
                .buttonStyle(PressableStyle())
                .disabled(trimmed.isEmpty || text.count > limit)
                .padding(.top, 4)
                Spacer()
            }
            .padding(18)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirm, action: save).font(.body.weight(.semibold)).disabled(trimmed.isEmpty || text.count > limit)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { focused = true }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(theme.colorScheme)
    }

    private func save() {
        guard !trimmed.isEmpty, text.count <= limit else { return }
        onSave(trimmed)
        dismiss()
    }
}

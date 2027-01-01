import SwiftUI
import AppKit

struct DriveSwitcher: View {
    @EnvironmentObject private var lib: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [DriveChoice] = []
    @State private var query = ""
    @State private var selection: Volume.ID?
    @State private var focusRequest = 0
    private var matches: [DriveChoice] { DriveChoice.matches(choices, query: query) }

    var body: some View {
        let results = matches
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let selected = results.first(where: { $0.id == selection }) ?? results.first
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(PoolInk.accent)
                DriveQueryField(text: Binding(get: { query }, set: {
                    query = $0
                    selection = nil
                }), focusRequest: focusRequest, move: move, submit: submit, cancel: { dismiss() })
                    .frame(height: 26)
                if !query.isEmpty {
                    Button {
                        query = ""
                        selection = nil
                        focusRequest &+= 1
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(PoolInk.secondary)
                    }
                    .buttonStyle(.plain).accessibilityLabel("清空关键字")
                }
                Button { dismiss() } label: {
                    Text("esc").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PoolInk.muted)
                        .padding(.horizontal, 6).frame(height: 19)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(PoolInk.rule))
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                .accessibilityLabel("取消快速切换")
            }
            .padding(.horizontal, 18).frame(height: 56)
            PoolInk.rule.frame(height: 1)
            if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "externaldrive.badge.questionmark")
                        .font(.system(size: 30)).foregroundStyle(PoolInk.secondary)
                    Text("没有匹配的索引").font(.system(size: 14, weight: .medium))
                    Text("试试原盘名、设备型号或上次进入的路径")
                        .font(.callout).foregroundStyle(PoolInk.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { item in
                                DriveChoiceRow(item: item, words: words, selected: item.id == selected?.id,
                                               current: lib.screen == .browser && item.id == lib.selectedVolumeID) {
                                    open(item, fromRoot: $0)
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                    .padding(.vertical, 7)
                    .onChange(of: selected?.id) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                    .onChange(of: query) { _, _ in
                        if let first = results.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                }
            }
            PoolInk.rule.frame(height: 1)
            HStack(spacing: 16) {
                Text("\(Fmt.count(results.count)) 份索引")
                    .monospacedDigit()
                Spacer()
                Text("↑ ↓  选择")
                Button("⌘↩  根目录") { submit(true) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("从索引根目录打开")
                    .disabled(selected == nil)
                Button(selected?.canResume == true ? "↩  继续浏览" : "↩  打开索引") { submit(false) }
                    .foregroundStyle(selected == nil ? PoolInk.secondary : PoolInk.focus)
                    .disabled(selected == nil)
            }
            .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(PoolInk.muted)
            .padding(.horizontal, 18).frame(height: 40)
            .background(PoolInk.panel)
        }
        .frame(width: 528, height: 412)
        .background(PoolInk.surface)
        .onChange(of: lib.refreshToken, initial: true) { _, _ in reload() }
        .onChange(of: lib.connectionRevision) { _, _ in reload() }
        .onChange(of: lib.canSwitchDrives) { _, available in if !available { dismiss() } }
    }

    private func reload() {
        choices = lib.driveChoices()
        if !choices.contains(where: { $0.id == selection }) { selection = nil }
    }

    private func move(_ delta: Int) {
        let results = matches
        guard !results.isEmpty else { return }
        let current = results.firstIndex(where: { $0.id == selection }) ?? 0
        selection = results[min(results.count - 1, max(0, current + delta))].id
    }

    private func submit(_ fromRoot: Bool) {
        let results = matches
        guard let item = results.first(where: { $0.id == selection }) ?? results.first else { return }
        open(item, fromRoot: fromRoot)
    }

    private func open(_ item: DriveChoice, fromRoot: Bool) {
        dismiss()
        lib.switchDrive(to: item, fromRoot: fromRoot)
    }
}

private struct DriveChoiceRow: View {
    let item: DriveChoice
    let words: [String]
    let selected: Bool
    let current: Bool
    let open: (Bool) -> Void
    @State private var hovered = false

    private var showRoot: Bool { hovered && item.canResume }

    private func highlighted(_ text: String) -> Text {
        guard !words.isEmpty else { return Text(text) }
        var marked = AttributedString(text)
        for word in words {
            if let range = marked.range(of: word, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) {
                marked[range].foregroundColor = PoolInk.focus
                marked[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return Text(marked)
    }

    var body: some View {
        Button { open(false) } label: { label }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help([item.title, item.distinction, item.clue, item.path].filter { !$0.isEmpty }.joined(separator: "\n"))
            .overlay(alignment: .trailing) {
                if showRoot {
                    Button { open(true) } label: {
                        Label("根目录", systemImage: "arrow.up.to.line")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PoolInk.focus).frame(width: 64, height: 26)
                            .background(PoolInk.surface, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("从根目录打开\n\(item.rootPath)")
                    .accessibilityLabel("打开\(item.title)的根目录")
                    .padding(.trailing, 52)
                }
            }
            .onHover { hovered = $0 }
    }

    private var label: some View {
        HStack(spacing: 12) {
            Image(systemName: item.isDevice ? "externaldrive" : "folder")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(selected ? PoolInk.focus : item.isDevice ? PoolInk.muted : PoolInk.folder)
                .frame(width: 25)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    highlighted(item.title).font(.system(size: 13.5, weight: .semibold))
                    if !item.distinction.isEmpty {
                        highlighted(item.distinction).font(.system(size: 11))
                            .foregroundStyle(PoolInk.secondary).truncationMode(.middle)
                            .frame(maxWidth: 180, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    if current {
                        Text("当前").font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(PoolInk.focus).fixedSize()
                    }
                }
                HStack(spacing: 7) {
                    if !item.clue.isEmpty {
                        highlighted(item.clue).foregroundStyle(PoolInk.focus)
                            .frame(maxWidth: 162, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    highlighted(item.path).foregroundStyle(PoolInk.muted)
                }
                .font(.system(size: 11.5))
            }
            .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(Fmt.count(item.count) + " 项")
                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(PoolInk.muted)
                .fixedSize()
                .frame(minWidth: item.canResume ? 64 : 0, alignment: .trailing)
                .opacity(showRoot ? 0 : 1)
            Text(item.online ? "在线" : "离线")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(item.online ? PoolInk.online : PoolInk.secondary)
                .frame(width: 28, alignment: .trailing)
        }
        .padding(.horizontal, 12).frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(selected ? PoolInk.accent.opacity(0.14) : hovered ? PoolInk.rule : Color.clear))
        .contentShape(Rectangle())
    }
}

/// 仅由当前输入框处理上下键。输入法组词时，方向键和回车继续用于选择候选字。
private struct DriveQueryField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Int
    let move: (Int) -> Void
    let submit: (Bool) -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 17)
        field.placeholderString = "切换硬盘，输入名称或路径"
        field.setAccessibilityLabel("快速切换硬盘")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.owner = self
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            if text.isEmpty, let editor = field.currentEditor() as? NSTextView {
                editor.unmarkText()
                editor.string = ""
            }
            DispatchQueue.main.async { [weak field] in
                if let field { field.window?.makeFirstResponder(field) }
            }
        }
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: DriveQueryField
        var lastFocusRequest: Int?
        init(_ owner: DriveQueryField) { self.owner = owner }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            owner.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveUp(_:)): owner.move(-1)
            case #selector(NSResponder.moveDown(_:)): owner.move(1)
            case #selector(NSResponder.insertNewline(_:)): owner.submit(NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            case #selector(NSResponder.cancelOperation(_:)): owner.cancel()
            default: return false
            }
            return true
        }
    }
}

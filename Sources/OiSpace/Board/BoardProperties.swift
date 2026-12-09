import Foundation
import SwiftUI
import OiSpaceKit

extension Board.Field.Kind {
    var label: String {
        switch self {
        case .text: "文本"; case .choice: "单选"; case .multiChoice: "多选"
        case .number: "数字"; case .currency: "金额"; case .percent: "百分比"; case .duration: "工时"
        case .date: "日期"; case .dateRange: "日期范围"
        case .checkbox: "复选框"; case .progress: "进度"; case .rating: "评分"; case .checklist: "清单"
        case .url: "链接"; case .email: "邮箱"; case .phone: "电话"
        }
    }
    var icon: String {
        switch self {
        case .text: "text.alignleft"; case .choice: "chevron.down.circle"; case .multiChoice: "tag"
        case .number: "number"; case .currency: "banknote"; case .percent: "percent"; case .duration: "clock"
        case .date: "calendar"; case .dateRange: "calendar.badge.clock"
        case .checkbox: "checkmark.square"; case .progress: "chart.bar.xaxis"; case .rating: "star"; case .checklist: "checklist"
        case .url: "link"; case .email: "envelope"; case .phone: "phone"
        }
    }
    static let pickerOrder: [Self] = [
        .text, .choice, .multiChoice, .number, .date, .dateRange, .checkbox, .progress,
        .rating, .checklist, .duration, .percent, .url, .email, .phone, .currency
    ]
}

enum BoardPropertyMode {
    case list, create, edit(UUID)
}

/// Both the board and the task detail edit the same board-wide definitions here.
struct BoardProperties: View {
    let fields: [Board.Field]
    let mode: BoardPropertyMode
    let change: ((inout Board) -> Bool) -> Bool
    let close: () -> Void
    let onCreated: (Board.Field) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: Board.Field?
    @State private var options: [Option] = []
    @State private var isNew: Bool
    @State private var deleting = false
    @State private var editorHeight: CGFloat?
    @FocusState private var nameFocus: Bool
    @FocusState private var focusedOption: UUID?

    private struct Option: Identifiable {
        let id = UUID()
        var original: String? = nil
        var title = ""
    }

    init(fields: [Board.Field], mode: BoardPropertyMode, change: @escaping ((inout Board) -> Bool) -> Bool,
         close: @escaping () -> Void, onCreated: @escaping (Board.Field) -> Void) {
        self.fields = fields; self.mode = mode; self.change = change; self.close = close; self.onCreated = onCreated
        let initial: Board.Field? = switch mode {
        case .list: nil
        case .create: Board.Field("", .text)
        case .edit(let id): fields.first { $0.id == id }
        }
        _draft = State(initialValue: initial)
        if case .create = mode { _isNew = State(initialValue: true) }
        else { _isNew = State(initialValue: false) }
        _options = State(initialValue: initial?.options.map { Option(original: $0, title: $0) } ?? [])
    }

    var body: some View {
        GeometryReader { geometry in
            DismissiblePanel(close: close) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        if draft != nil && showsList {
                            IconButton(icon: "chevron.left", label: "返回任务属性") { draft = nil }
                        }
                        Text(draft == nil ? "任务属性" : isNew ? "新建属性" : "编辑属性")
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        IconButton(icon: "xmark", label: "关闭属性") { close() }
                    }.padding(.horizontal, 16).frame(height: 48)
                    if let field = draft {
                        ScrollView {
                            editor(field)
                                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { editorHeight = $0 }
                        }
                        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                        .frame(height: min(editorHeight ?? (isNew ? 260 : 144), max(120, geometry.size.height - 128)))
                        footer
                    } else { list }
                }.frame(width: 432)
            }
            .actionMenuOverlay()
            .interactionBlocked(deleting)
            .opacity(deleting ? 0 : 1)
            .overlay {
                if deleting, let id = draft?.id, let field = fields.first(where: { $0.id == id }) {
                    DeleteConfirmation(kind: "属性", title: field.title, consequence: "此看板中所有任务的该属性值都会删除。",
                                       close: { deleting = false }) {
                        guard change({ $0.removeField(id) }) else { return }
                        deleting = false
                        leaveEditor()
                    }
                }
            }
        }
    }

    private var showsList: Bool { if case .list = mode { true } else { false } }
    private var name: String { draft?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    private var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !fields.isEmpty {
                ScrollView {
                    ReorderRows(items: fields, title: \.title, move: { source, target, after in
                        withAnimation(reduceMotion ? nil : Motion.settle) {
                            _ = change { $0.moveField(source, relativeTo: target, after: after) }
                        }
                    }) { field in
                        HStack(spacing: 4) {
                            Button { edit(field) } label: {
                                ActionMenuRow(title: field.title, icon: field.kind.icon, trailing: field.kind.label, indicator: "chevron.right")
                            }.buttonStyle(QuietButton()).help("编辑\(field.title)")
                            IconButton(icon: field.visible ? "eye" : "eye.slash", label: field.visible ? "从卡片隐藏：\(field.title)" : "在卡片显示：\(field.title)") {
                                _ = change { b in
                                    guard let i = b.fields.firstIndex(where: { $0.id == field.id }) else { return false }
                                    b.fields[i].visible.toggle(); return true
                                }
                            }
                        }
                    }
                }.scrollIndicators(.hidden).frame(height: CGFloat(min(7, fields.count) * 40 - 4))
            }
            Button { edit(Board.Field("", .text), creating: true) } label: { ActionMenuRow(title: "新建属性", icon: "plus") }
                .buttonStyle(QuietButton())
        }.padding(.horizontal, 12).padding(.bottom, 12)
    }

    private func editor(_ field: Board.Field) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("名称").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sub)
                    Spacer()
                    if !isNew {
                        Label(field.kind.label, systemImage: field.kind.icon)
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.sub)
                            .padding(.horizontal, 8).frame(height: 24)
                            .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
                    }
                }
                TextField("属性名称", text: Binding(get: { draft?.title ?? "" }, set: { draft?.title = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 14)).sheetFieldSurface()
                    .focused($nameFocus).onAppear { nameFocus = true }.onSubmit(save)
            }
            if isNew { kindPicker(field.kind) }
            if field.kind.hasOptions { optionEditor }
            if field.kind == .progress {
                HStack {
                    Text("默认进度颜色")
                    Spacer()
                    PaletteButton(title: "默认进度颜色", value: field.progressColorRGB, fallback: .actionBlue) { draft?.progressColorRGB = $0 }
                }.font(.system(size: 13))
            }
            Toggle("在卡片上显示", isOn: Binding(get: { draft?.visible ?? false }, set: { draft?.visible = $0 }))
                .font(.system(size: 13)).toggleStyle(.switch).controlSize(.small)
        }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
    }

    private func kindPicker(_ selection: Board.Field.Kind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("类型").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sub)
            Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 4) {
                let kinds = Board.Field.Kind.pickerOrder
                ForEach(Array(stride(from: 0, to: kinds.count, by: 4)), id: \.self) { start in
                    GridRow {
                        ForEach(kinds[start..<min(start + 4, kinds.count)], id: \.self) { kind in
                            Button { draft?.kind = kind } label: {
                                Label(kind.label, systemImage: kind.icon).font(.system(size: 12)).lineLimit(1)
                                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                    .contentShape(Rectangle()).foregroundStyle(kind == selection ? Color.actionBlue : Color.ink)
                            }.buttonStyle(QuietButton(hoverFill: .picked, fill: kind == selection ? .tintBlue : .clear))
                                .accessibilityAddTraits(kind == selection ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }

    private var optionEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("选项").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sub)
            ForEach($options) { $option in
                HStack(spacing: 4) {
                    TextField("选项名称", text: $option.title).textFieldStyle(.plain).sheetFieldSurface()
                        .focused($focusedOption, equals: option.id)
                    IconButton(icon: "xmark", label: "移除选项\(option.title)") { options.removeAll { $0.id == option.id } }
                }.font(.system(size: 13))
            }
            Button {
                let option = Option()
                options.append(option); focusedOption = option.id
            } label: { ActionMenuRow(title: "添加选项", icon: "plus") }.buttonStyle(QuietButton())
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if !isNew {
                Button { deleting = true } label: {
                    Label("删除属性", systemImage: "trash").font(.system(size: 13))
                        .foregroundStyle(Color.red).padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(QuietButton(hoverFill: Color.red.opacity(0.10)))
            }
            Spacer()
            SheetButton(title: "取消", action: leaveEditor)
            SheetButton(title: isNew ? "创建" : "保存", primary: true, action: save).disabled(name.isEmpty)
        }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
    }

    private func leaveEditor() { if showsList { draft = nil } else { close() } }

    private func edit(_ field: Board.Field, creating: Bool = false) {
        isNew = creating; editorHeight = nil; draft = field; options = field.options.map { Option(original: $0, title: $0) }
    }

    private func save() {
        guard var field = draft, !name.isEmpty else { return }
        let created = isNew
        field.title = name
        var renames: [String: String] = [:]
        if field.kind.hasOptions {
            field.options = []
            for option in options {
                let title = option.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                if !field.options.contains(title) { field.options.append(title) }
                if let original = option.original, title != original { renames[original] = title }
            }
        }
        guard change({ board in
            if !created { return board.updateField(field, renamingOptions: renames) }
            board.fields.append(field); return true
        }) else { return }
        if created { close(); onCreated(field) } else { leaveEditor() }
    }
}

struct BoardFieldEditor: View {
    let field: Board.Field
    let value: Board.Value?
    var progressOverride: UInt32? = nil
    var setProgressColor: (UInt32?) -> Void = { _ in }
    let save: (Board.Value?) -> Void
    let addOption: (String) -> Void
    var startEditing = false
    @Environment(\.openURL) private var openURL
    @State private var newItem = ""
    @FocusState private var checkItemFocus: Bool

    var body: some View {
        editor.frame(minHeight: 32, alignment: .leading)
    }

    @ViewBuilder private var editor: some View {
        switch field.kind {
        case .text, .url, .email, .phone: textEditor
        case .number, .currency, .percent, .duration: numberEditor
        case .choice, .multiChoice: choiceEditor
        case .date, .dateRange: dateEditor
        case .checkbox: checkboxEditor
        case .progress: progressEditor
        case .rating: ratingEditor
        case .checklist: checklistEditor
        }
    }

    private var checkboxEditor: some View {
        let checked = if case .checkbox(let checked) = value { checked } else { false }
        return Button { save(.checkbox(!checked)) } label: {
            PropertyValueLabel(chevron: false) {
                Image(systemName: checked ? "checkmark.square.fill" : "square").foregroundStyle(checked ? Color.actionBlue : Color.sub)
                Text(checked ? "已勾选" : "未勾选").foregroundStyle(checked ? Color.ink : Color.sub)
            }
        }.buttonStyle(QuietButton()).accessibilityLabel(field.title)
            .accessibilityValue(checked ? "已勾选" : "未勾选").accessibilityAddTraits(checked ? .isSelected : [])
            .focusable(true).focused($checkItemFocus)
            .onChange(of: startEditing, initial: true) { _, active in if active { checkItemFocus = true } }
    }

    private var textEditor: some View {
        let text = if case .text(let text) = value { text } else { "" }
        return HStack(spacing: 2) {
            InlineValue(value: text, placeholder: "未填写", label: field.title, focusOnRequest: startEditing, quiet: true) { save($0.isEmpty ? nil : .text($0)) }
            if let link = link(for: text) {
                IconButton(icon: "arrow.up.right", label: "打开\(field.kind.label)") { openURL(link) }
            }
        }
    }

    private func link(for text: String) -> URL? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        switch field.kind {
        case .url:
            let url = URL(string: cleaned.contains("://") ? cleaned : "https://" + cleaned)
            guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
            return url
        case .email: return cleaned.contains("@") ? URL(string: "mailto:" + cleaned) : nil
        case .phone:
            let digits = cleaned.filter { $0.isASCII && ($0.isNumber || $0 == "+") }
            return digits.isEmpty ? nil : URL(string: "tel:" + digits)
        default: return nil
        }
    }

    private var numberEditor: some View {
        let number = if case .number(let n) = value { n.formatted(.number.grouping(.never).precision(.fractionLength(0...8))) } else { "" }
        let unit: String? = switch field.kind { case .currency: "¥"; case .percent: "%"; case .duration: "h"; default: nil }
        return HStack(spacing: 0) {
            InlineValue(value: number, placeholder: "未填写", label: field.title, validate: { $0.isEmpty || $0.finiteNumber != nil }, focusOnRequest: startEditing, quiet: true) {
                save($0.finiteNumber.map(Board.Value.number))
            }.multilineTextAlignment(unit == nil ? .leading : .trailing).frame(width: field.kind == .percent ? 44 : 80)
            if let unit { Text(unit).font(.system(size: 12)).foregroundStyle(Color.sub).accessibilityHidden(true) }
        }
    }

    private var choiceEditor: some View {
        let selected: [String] = switch value { case .choice(let item): [item]; case .multiChoice(let items): items; default: [] }
        let all = field.options + selected.filter { !field.options.contains($0) }
        return ActionMenuButton(accessibilityTitle: field.title, alignment: .leading, openOnRequest: startEditing, hoverFill: .picked) {
            PropertyValueLabel {
                if selected.isEmpty { Text("选择选项").foregroundStyle(Color.sub) }
                else { TagStrip(values: selected, palette: all) }
            }
        } items: { close in
            ActionMenu(width: 212) {
                if !all.isEmpty {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(all, id: \.self) { item in
                                Button {
                                    if field.kind == .choice { save(selected.contains(item) ? nil : .choice(item)); close() }
                                    else {
                                        let next = selected.contains(item) ? selected.filter { $0 != item } : selected + [item]
                                        save(next.isEmpty ? nil : .multiChoice(next))
                                    }
                                } label: {
                                    ActionMenuRow(title: item, icon: "tag", indicator: selected.contains(item) ? "checkmark" : nil, selected: selected.contains(item))
                                }.buttonStyle(QuietButton(hoverFill: .tintBlue))
                            }
                        }
                    }.frame(height: CGFloat(min(7, all.count) * 32))
                    ActionMenuDivider()
                }
                TextField("新建选项", text: $newItem).textFieldStyle(.plain).font(.system(size: 12)).padding(8)
                    .focused($checkItemFocus).onAppear { if startEditing && all.isEmpty { checkItemFocus = true } }
                    .onSubmit {
                        let title = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty else { return }
                        if !field.options.contains(title) { addOption(title) }
                        if field.kind == .choice { save(.choice(title)); close() }
                        else if !selected.contains(title) { save(.multiChoice(selected + [title])) }
                        newItem = ""
                    }
            }
        }
    }

    private var dateEditor: some View {
        let range = field.kind == .dateRange
        let single: Date? = if case .date(let day) = value { day } else { nil }
        let span: Board.DateSpan? = if case .dateRange(let span) = value { span } else { nil }
        let text: String? = if let span { span.start.formatted(date: .abbreviated, time: .omitted) + " – " + span.end.formatted(date: .abbreviated, time: .omitted) }
                            else { single?.formatted(date: .abbreviated, time: .omitted) }
        return ActionMenuButton(accessibilityTitle: field.title, alignment: .leading,
                                previewOpen: calendarSnapshot(range), openOnRequest: startEditing, hoverFill: .picked) {
            PropertyValueLabel {
                Image(systemName: field.kind.icon).foregroundStyle(Color.sub).font(.system(size: 12))
                Text(text ?? (range ? "选择日期范围" : "选择日期")).lineLimit(1).foregroundStyle(text == nil ? Color.sub : Color.ink)
            }
        } items: { close in
            PropertyCalendar(single: single, span: span, isRange: range) { day in
                save(day.map(Board.Value.date)); close()
            } selectRange: { range in
                save(range.map(Board.Value.dateRange)); close()
            }
        }
    }

    private func calendarSnapshot(_ range: Bool) -> Bool {
        let env = ProcessInfo.processInfo.environment
        return !range && env["APP_SNAPSHOT"] != nil && env["APP_PAGE"] == "property-date" && field.title == "截止日期"
    }

    private var progressEditor: some View {
        let progress = if case .progress(let n) = value { n } else { 0 }
        let base = field.progressColorRGB.map(Color.init(rgb:)) ?? .actionBlue
        return HStack(spacing: 8) {
            ProgressSlider(value: progress, color: progressOverride.map(Color.init(rgb:)) ?? base, label: field.title) { save(.progress($0)) }
                .frame(maxWidth: 176)
            HStack(spacing: 0) {
                InlineValue(value: value == nil ? "" : String(progress), placeholder: "—", label: field.title, validate: { $0.isEmpty || Int($0).map { (0...100).contains($0) } == true }, focusOnRequest: startEditing, quiet: true) {
                    save(Int($0).map(Board.Value.progress))
                }.multilineTextAlignment(.trailing).frame(width: 44)
                Text("%").font(.system(size: 12)).foregroundStyle(Color.sub).accessibilityHidden(true)
            }
            PaletteButton(title: "进度颜色：\(field.title)", value: progressOverride, fallback: base, set: setProgressColor)
        }
    }

    private var ratingEditor: some View {
        let score: Double = if case .number(let n) = value { n } else { 0 }
        return HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                Button { save(Double(star) == score ? nil : .number(Double(star))) } label: {
                    Image(systemName: Double(star) <= score ? "star.fill" : "star").font(.system(size: 14))
                        .foregroundStyle(Double(star) <= score ? Color.sandInk : Color.sub).frame(width: 28, height: 28)
                }.buttonStyle(QuietButton(hoverFill: .tintBlue)).accessibilityLabel("\(star) 星")
                    .modifier(FirstRatingFocus(focus: $checkItemFocus, first: star == 1))
            }
            if score > 0 { Text("\(Int(score)) / 5").font(.system(size: 11)).foregroundStyle(Color.sub).padding(.leading, 8) }
        }.padding(.horizontal, 4)
            .onChange(of: startEditing, initial: true) { _, active in if active { checkItemFocus = true } }
    }

    private var checklistEditor: some View {
        let items: [Board.CheckItem] = if case .checklist(let items) = value { items } else { [] }
        return ActionMenuButton(accessibilityTitle: field.title, alignment: .leading, openOnRequest: startEditing, hoverFill: .picked) {
            PropertyValueLabel {
                Image(systemName: "checklist").foregroundStyle(Color.sub)
                Text(items.isEmpty ? "添加清单项" : "\(items.filter(\.checked).count) / \(items.count)")
                    .monospacedDigit().foregroundStyle(items.isEmpty ? Color.sub : Color.ink)
            }
        } items: { _ in
            ActionMenu(heading: field.title, width: 256) {
                if !items.isEmpty {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(items) { item in
                                HStack(spacing: 2) {
                                    Button {
                                        var changed = items
                                        if let index = changed.firstIndex(where: { $0.id == item.id }) { changed[index].checked.toggle() }
                                        save(.checklist(changed))
                                    } label: { ActionMenuRow(title: item.title, icon: item.checked ? "checkmark.square.fill" : "square") }
                                    .buttonStyle(QuietButton(hoverFill: .tintBlue))
                                    IconButton(icon: "xmark", label: "移除\(item.title)") {
                                        let remaining = items.filter { $0.id != item.id }
                                        save(remaining.isEmpty ? nil : .checklist(remaining))
                                    }
                                }
                            }
                        }
                    }.frame(height: CGFloat(min(7, items.count) * 34))
                    ActionMenuDivider()
                }
                TextField("新建清单项", text: $newItem).textFieldStyle(.plain).font(.system(size: 12)).padding(8)
                    .focused($checkItemFocus).onAppear { checkItemFocus = true }
                    .onSubmit {
                        let name = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        save(.checklist(items + [.init(name)])); newItem = ""
                    }
            }
        }
    }

}

private struct FirstRatingFocus: ViewModifier {
    let focus: FocusState<Bool>.Binding
    let first: Bool
    func body(content: Content) -> some View {
        if first { content.focused(focus) } else { content }
    }
}

struct TagStrip: View {
    let values: [String]
    let palette: [String]
    var size: CGFloat = 11
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { tags(Array(values.prefix(3))); if values.count > 3 { overflow(values.count - 3) } }
            HStack(spacing: 4) { tags(Array(values.prefix(1))); if values.count > 1 { overflow(values.count - 1) } }
            Text(values.first ?? "").font(.system(size: size)).lineLimit(1)
        }.accessibilityLabel(values.joined(separator: "、"))
    }
    private func overflow(_ count: Int) -> some View { Text("+\(count)").font(.system(size: size - 1)).foregroundStyle(Color.sub) }
    private func tags(_ values: [String]) -> some View {
        ForEach(values, id: \.self) { value in
            let index = palette.firstIndex(of: value) ?? 0
            let pair: (Color, Color) = [(Color.sand, Color.sandInk), (.tintBlue, .actionBlue), (.greenGroup, .greenInk)][index % 3]
            Text(value).font(.system(size: size, weight: .medium)).lineLimit(1).foregroundStyle(pair.1)
                .padding(.horizontal, 4).padding(.vertical, 2).background(pair.0, in: RoundedRectangle(cornerRadius: 4))
        }
    }
}

extension String {
    fileprivate var finiteNumber: Double? {
        guard let number = Double(self) ?? Double(self.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        return number
    }
}

private struct ProgressSlider: View {
    let value: Int
    let color: Color
    let label: String
    let save: (Int) -> Void
    @State private var draft: Int?

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 12)
            let amount = CGFloat(draft ?? value) / 100 * width
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.16)).frame(height: 6).padding(.horizontal, 6) // grid: ok slim progress track
                Capsule().fill(color).frame(width: amount, height: 6).padding(.leading, 6) // grid: ok slim progress track
                Circle().fill(Color.card).overlay(Circle().strokeBorder(color, lineWidth: 2))
                    .frame(width: 12, height: 12).offset(x: amount) // grid: ok knob follows progress
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { point in
                draft = progress(at: point.location.x, width: width)
            }.onEnded { point in
                let next = progress(at: point.location.x, width: width)
                draft = nil; save(next)
            })
        }.frame(height: 24)
        .focusable()
        .onKeyPress(.leftArrow) { save(max(0, value - 1)); return .handled }
        .onKeyPress(.rightArrow) { save(min(100, value + 1)); return .handled }
        .accessibilityElement(children: .ignore).accessibilityLabel(label + "滑杆").accessibilityValue("\(draft ?? value)%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: save(min(100, value + 1))
            case .decrement: save(max(0, value - 1))
            @unknown default: break
            }
        }
        .pointingCursor()
    }

    private func progress(at x: CGFloat, width: CGFloat) -> Int {
        Int((100 * min(1, max(0, (x - 6) / width))).rounded())
    }
}

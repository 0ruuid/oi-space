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
    static let groups: [(String, [Self])] = [
        ("常用", [.text, .choice, .multiChoice, .number, .date, .checkbox]),
        ("任务", [.progress, .rating, .checklist, .dateRange, .duration]),
        ("其他", [.url, .email, .phone, .currency, .percent])
    ]
}

struct BoardProperties: View {
    let fields: [Board.Field]
    let change: ((inout Board) -> Bool) -> Bool
    let close: () -> Void
    let onCreated: (Board.Field) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: Board.Field?
    @State private var options = ""
    @FocusState private var nameFocus: Bool

    init(fields: [Board.Field], creating: Bool, change: @escaping ((inout Board) -> Bool) -> Bool, close: @escaping () -> Void, onCreated: @escaping (Board.Field) -> Void = { _ in }) {
        self.fields = fields; self.change = change; self.close = close; self.onCreated = onCreated
        if creating { _draft = State(initialValue: Board.Field("", .text, visible: true)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(draft == nil ? "任务属性" : isNew ? "新建属性" : "编辑属性").font(.system(size: 16, weight: .semibold))
                Spacer()
                if draft != nil {
                    Button(isNew ? "确认" : "保存", action: save).buttonStyle(QuietButton(hoverFill: .tintBlue))
                        .foregroundStyle(Color.actionBlue).disabled(!canSave)
                }
                IconButton(icon: "xmark", label: "关闭属性") { close() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 16).frame(height: 48)
            Rectangle().fill(Color.rule).frame(height: 1)
            if let field = draft { editor(field) } else { list }
        }.frame(width: 464).background(Color.page)
    }

    private var isNew: Bool { draft.map { d in !fields.contains { $0.id == d.id } } ?? false }
    private var name: String { draft?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private var parsedOptions: [String] {
        var seen: Set<String> = []
        return options.split { $0 == "," || $0 == "，" || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    private var canSave: Bool { !name.isEmpty }

    private var list: some View {
        VStack(spacing: 4) {
            if !fields.isEmpty {
                ScrollView {
                    ReorderRows(items: fields, title: \.title, move: { source, target, after in
                        withAnimation(reduceMotion ? nil : Motion.settle) {
                            _ = change { $0.moveField(source, relativeTo: target, after: after) }
                        }
                    }) { field in
                        HStack(spacing: 4) {
                            Button { edit(field) } label: { ActionMenuRow(title: field.title, icon: field.kind.icon, trailing: field.kind.label) }
                                .buttonStyle(QuietButton())
                            IconButton(icon: field.visible ? "eye" : "eye.slash", label: field.visible ? "隐藏卡面：\(field.title)" : "显示卡面：\(field.title)") {
                                _ = change { b in
                                    guard let i = b.fields.firstIndex(where: { $0.id == field.id }) else { return false }
                                    b.fields[i].visible.toggle(); return true
                                }
                            }
                        }
                    }.padding(.horizontal, 8).padding(.vertical, 4)
                }.frame(height: CGFloat(min(9, fields.count) * 40 + 8))
            }
            Button { edit(Board.Field("", .text, visible: true)) } label: { ActionMenuRow(title: "新建属性", icon: "plus") }
                .buttonStyle(QuietButton()).padding(8)
        }
    }

    private func editor(_ field: Board.Field) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("属性名称", text: Binding(get: { draft?.title ?? "" }, set: { draft?.title = $0 }), prompt: Text("属性名称").foregroundStyle(Color.placeholderInk))
                .textFieldStyle(.plain).font(.system(size: 14)).padding(8)
                .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
                .overlay(RoundedRectangle(cornerRadius: Corners.control).strokeBorder(nameFocus ? Color.sub.opacity(0.42) : Color.rule))
                .focused($nameFocus).onAppear { nameFocus = true }.onSubmit(save)
            if isNew {
                ForEach(Board.Field.Kind.groups, id: \.0) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.0).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.sub)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                            ForEach(group.1, id: \.self) { kind in
                                Button { draft?.kind = kind } label: {
                                    Label(kind.label, systemImage: kind.icon).font(.system(size: 12)).lineLimit(1)
                                        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
                                        .background(field.kind == kind ? Color.tintBlue : Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
                                        .foregroundStyle(field.kind == kind ? Color.actionBlue : Color.ink)
                                }.buttonStyle(QuietButton(hoverFill: .tintBlue)).accessibilityAddTraits(field.kind == kind ? .isSelected : [])
                            }
                        }
                    }
                }
            } else { Label(field.kind.label, systemImage: field.kind.icon).font(.system(size: 12)).foregroundStyle(Color.sub) }
            if field.kind == .progress {
                HStack {
                    Text("默认进度颜色").font(.system(size: 12)).foregroundStyle(Color.sub)
                    Spacer()
                    PaletteButton(title: "默认进度颜色", value: field.progressColorRGB, fallback: .actionBlue) { draft?.progressColorRGB = $0 }
                }
            }
            if field.kind.hasOptions {
                TextField("选项（逗号分隔）", text: $options).textFieldStyle(.plain).font(.system(size: 13)).padding(8)
                    .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
            }
            HStack {
                Button("取消") { if isNew { close() } else { draft = nil } }.buttonStyle(QuietButton()).foregroundStyle(Color.sub)
                Spacer()
                Toggle("显示在卡面", isOn: Binding(get: { field.visible }, set: { draft?.visible = $0 }))
                    .toggleStyle(.switch).controlSize(.small)
            }.font(.system(size: 12))
        }.padding(16)
    }

    private func edit(_ field: Board.Field) { draft = field; options = field.options.joined(separator: "，"); nameFocus = true }

    private func save() {
        guard var field = draft, canSave else { return }
        let created = isNew
        field.title = name
        if field.kind.hasOptions { field.options = parsedOptions }
        guard change({ board in
            if let i = board.fields.firstIndex(where: { $0.id == field.id }) { board.fields[i] = field }
            else { board.fields.append(field) }
            return true
        }) else { return }
        if created { close(); onCreated(field) } else { draft = nil }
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
        editor
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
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
        }.buttonStyle(QuietButton(hoverFill: .tintBlue)).accessibilityLabel(field.title)
            .accessibilityValue(checked ? "已勾选" : "未勾选").accessibilityAddTraits(checked ? .isSelected : [])
            .focusable(true).focused($checkItemFocus)
            .onChange(of: startEditing, initial: true) { _, active in if active { checkItemFocus = true } }
    }

    private var textEditor: some View {
        let text = if case .text(let text) = value { text } else { "" }
        return HStack(spacing: 2) {
            InlineValue(value: text, placeholder: "未填写", label: field.title, focusOnRequest: startEditing) { save($0.isEmpty ? nil : .text($0)) }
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
        return HStack(spacing: 4) {
            InlineValue(value: number, placeholder: "未填写", label: field.title, validate: { $0.isEmpty || $0.finiteNumber != nil }, focusOnRequest: startEditing) {
                save($0.finiteNumber.map(Board.Value.number))
            }
            if let unit { Text(unit).font(.caption).foregroundStyle(Color.sub) }
        }
    }

    private var choiceEditor: some View {
        let selected: [String] = switch value { case .choice(let item): [item]; case .multiChoice(let items): items; default: [] }
        let all = field.options + selected.filter { !field.options.contains($0) }
        return ActionMenuButton(accessibilityTitle: field.title, alignment: .leading, openOnRequest: startEditing, hoverFill: .tintBlue) {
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
                                previewOpen: calendarSnapshot(range), openOnRequest: startEditing, hoverFill: .tintBlue) {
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
            InlineValue(value: value == nil ? "" : String(progress), placeholder: "0–100", label: field.title, validate: { $0.isEmpty || Int($0).map { (0...100).contains($0) } == true }, focusOnRequest: startEditing) {
                save(Int($0).map(Board.Value.progress))
            }.frame(width: 60)
            Text("%").font(.caption).foregroundStyle(Color.sub)
            ProgressSlider(value: progress, color: progressOverride.map(Color.init(rgb:)) ?? base, label: field.title) { save(.progress($0)) }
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
        return ActionMenuButton(accessibilityTitle: field.title, alignment: .leading, openOnRequest: startEditing, hoverFill: .tintBlue) {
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

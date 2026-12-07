import SwiftUI
import OiSpaceKit

struct PropertyValueLabel<Content: View>: View {
    var chevron = true
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(spacing: 8) {
            content()
            Spacer(minLength: 0)
            if chevron { Image(systemName: "chevron.down").font(.system(size: 8, weight: .medium)).foregroundStyle(Color.sub) }
        }.font(.system(size: 13)).padding(.horizontal, 8).frame(minHeight: 32).contentShape(Rectangle())
    }
}

struct PropertyCalendar: View {
    let single: Date?
    let span: Board.DateSpan?
    let isRange: Bool
    let select: (Date?) -> Void
    let selectRange: (Board.DateSpan?) -> Void
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @State private var month: Date
    @State private var pendingStart: Date?
    @State private var pendingEnd: Date?

    init(single: Date?, span: Board.DateSpan?, isRange: Bool, select: @escaping (Date?) -> Void, selectRange: @escaping (Board.DateSpan?) -> Void) {
        self.single = single; self.span = span; self.isRange = isRange; self.select = select; self.selectRange = selectRange
        _month = State(initialValue: span?.start ?? single ?? Date())
        _pendingStart = State(initialValue: span?.start)
        _pendingEnd = State(initialValue: span?.end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(month.formatted(.dateTime.year().month(.wide).locale(locale))).font(.system(size: 14, weight: .semibold))
                    .monospacedDigit().lineLimit(1)
                Spacer()
                IconButton(icon: "chevron.left", label: "上个月") { step(-1) }
                IconButton(icon: "chevron.right", label: "下个月") { step(1) }
            }.padding(.horizontal, 4)
            if isRange {
                HStack(spacing: 4) {
                    rangeLabel("开始", pendingStart)
                    Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(Color.sub)
                    rangeLabel("结束", pendingEnd)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 28), spacing: 2), count: 7), spacing: 2) {
                ForEach(weekdays.indices, id: \.self) { i in
                    Text(weekdays[i]).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.sub).frame(height: 24)
                }
                ForEach(days, id: \.self) { day in dayButton(day) }
            }
            Rectangle().fill(Color.rule).frame(height: 1)
            HStack(spacing: 8) {
                footer("清除") { if isRange { selectRange(nil) } else { select(nil) } }
                    .disabled(single == nil && span == nil && pendingStart == nil)
                Spacer()
                footer("今天") { month = Date(); if isRange { choose(Date()) } else { select(calendar.startOfDay(for: Date())) } }
                if isRange {
                    Button {
                        if let start = pendingStart, let end = pendingEnd { selectRange(.init(start: start, end: end)) }
                    } label: {
                        Text("确定").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 8).frame(height: 28).background(Color.primaryButton, in: RoundedRectangle(cornerRadius: Corners.control))
                    }.buttonStyle(QuietButton()).disabled(pendingEnd == nil)
                }
            }
        }.padding(12).frame(width: 280).background(Color.menuSurface)
            .foregroundStyle(Color.ink)
    }

    private var weekdays: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
    }
    private var days: [Date] {
        let first = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 31
        let weeks = max(5, (leading + count + 6) / 7)
        return (0..<(weeks * 7)).compactMap { calendar.date(byAdding: .day, value: $0 - leading, to: first) }
    }
    private func step(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: month) { month = next }
    }
    private func choose(_ day: Date) {
        let date = calendar.startOfDay(for: day)
        if !isRange { select(date); return }
        if let start = pendingStart, pendingEnd == nil {
            pendingStart = min(start, date); pendingEnd = max(start, date)
        } else { pendingStart = date; pendingEnd = nil }
    }
    private func dayButton(_ day: Date) -> some View {
        let edge = (isRange ? [pendingStart, pendingEnd] : [single]).compactMap { $0 }
            .contains { calendar.isDate(day, inSameDayAs: $0) }
        let inRange = if let start = pendingStart, let end = pendingEnd { day > start && day < end } else { false }
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let today = calendar.isDateInToday(day)
        return Button { choose(day) } label: {
            Text(String(calendar.component(.day, from: day))).font(.system(size: 12, weight: edge || today ? .semibold : .regular))
                .monospacedDigit().frame(maxWidth: .infinity).frame(height: 32).contentShape(Rectangle())
                .foregroundStyle(edge ? .white : inMonth ? Color.ink : Color.sub.opacity(0.60))
                .background(edge ? Color.primaryButton : inRange || today ? Color.tintBlue : .clear,
                            in: RoundedRectangle(cornerRadius: Corners.control))
        }.buttonStyle(QuietButton(hoverFill: .tintBlue))
            .accessibilityLabel(day.formatted(.dateTime.year().month().day().locale(locale)))
            .accessibilityAddTraits(edge ? .isSelected : [])
    }
    private func rangeLabel(_ title: String, _ date: Date?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10)).foregroundStyle(Color.sub)
            Text(date?.formatted(.dateTime.month().day().locale(locale)) ?? "—").font(.system(size: 12)).monospacedDigit()
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
    }
    private func footer(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12)).padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(QuietButton()).foregroundStyle(Color.sub)
    }
}

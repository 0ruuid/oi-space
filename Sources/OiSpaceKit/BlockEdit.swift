import Foundation

public enum BlockEdit {
    // NSTextView uses UTF-16 selection offsets; converting through NSString preserves emoji/Chinese widths.
    public static func replace(_ blocks: [Block], range: NSRange, with input: String) -> [Block] {
        let input = input.replacingOccurrences(of: Block.embedCharacter, with: "")
        guard !blocks.isEmpty else { return [Block(input)] }
        let start = blockLocation(in: blocks, offset: range.location)
        let end = blockLocation(in: blocks, offset: NSMaxRange(range))
        if blocks[start.index...end.index].contains(where: { $0.kind.isAtomic }) {
            return replaceAcrossAtomicBlocks(blocks, from: start, to: end, with: input)
        }
        let a = blocks[start.index].text as NSString, b = blocks[end.index].text as NSString
        let parts = input.components(separatedBy: "\n")
        let prefix = a.substring(to: start.offset), suffix = b.substring(from: end.offset)
        var first = blocks[start.index]
        first.text = prefix + parts[0]
        first.styles = sliceStyles(blocks[start.index], from: 0, to: start.offset, shiftedTo: 0)
        var result = [first]
        for part in parts.dropFirst() {
            let kind: Block.Kind = [.bullet, .numbered, .todo, .quote].contains(first.kind) ? first.kind : .paragraph
            result.append(Block(part, kind: kind))
        }
        let last = result.count - 1
        let trailing = sliceStyles(blocks[end.index], from: end.offset, to: b.length, shiftedTo: result[last].text.utf16.count)
        if parts.count == 1, !input.isEmpty, start.offset > 0 {
            let shared = (blocks[start.index].styles ?? []).filter {
                $0.start < start.offset && $0.start + $0.length >= start.offset
            }.map { Block.InlineStyle(start: start.offset, length: input.utf16.count, format: $0.format, rgb: $0.rgb, url: $0.url) }
            result[0].styles = (result[0].styles ?? []) + shared
        }
        result[last].styles = (result[last].styles ?? []) + trailing
        result[last].text += suffix
        var updated = blocks
        updated.replaceSubrange(start.index...end.index, with: result)
        return updated
    }

    /// Join at the separator without letting a hosted block or divider consume the paragraph.
    public static func mergeWithPrevious(in blocks: [Block], at caret: Int) -> (blocks: [Block], caret: Int)? {
        let position = blockLocation(in: blocks, offset: caret)
        guard position.index > 0, position.offset == 0,
              blocks[position.index - 1].kind.hasEditableText, blocks[position.index].kind.hasEditableText else { return nil }
        let seam = caret - 1
        return (replace(blocks, range: NSRange(location: seam, length: 1), with: ""), seam)
    }

    /// Convert only text-bearing types, retaining the block ID, text, and inline styles.
    public static func convert(_ block: Block, to kind: Block.Kind, headingLevel: Int? = nil) -> Block? {
        guard block.kind.hasEditableText, kind.hasEditableText else { return nil }
        var converted = block
        converted.kind = kind
        converted.headingLevel = kind == .heading ? min(6, max(1, headingLevel ?? 2)) : nil
        if kind != .todo { converted.checked = false }
        if kind != .code { converted.codeLanguage = nil; converted.codeWrap = nil }
        return converted
    }

    /// Consume a block-start marker up to the caret, not the text that follows it.
    public static func applyTypingMarker(in blocks: [Block], at caret: Int) -> (blocks: [Block], caret: Int)? {
        guard !blocks.isEmpty else { return nil }
        let point = blockLocation(in: blocks, offset: caret)
        let block = blocks[point.index]
        guard point.offset > 0, block.kind == .paragraph || block.kind == .bullet else { return nil }
        var prefix = (block.text as NSString).substring(to: point.offset)
        if prefix.last == "　" { prefix.removeLast(); prefix += " " }
        guard let marker = MarkdownDocument.marker(prefix),
              var converted = convert(block, to: marker.kind, headingLevel: marker.headingLevel) else { return nil }
        let start = caret - point.offset
        var next = replace(blocks, range: NSRange(location: start, length: point.offset), with: "")
        converted.text = next[point.index].text
        converted.styles = next[point.index].styles
        converted.checked = marker.checked
        next[point.index] = converted
        return (next, start)
    }

    /// Insert structured content as a single edit, preserving the text on either side of the selection.
    public static func insert(_ incoming: [Block], replacing range: NSRange, in blocks: [Block]) -> (blocks: [Block], caret: Int) {
        guard !blocks.isEmpty else { return insert(incoming, replacing: NSRange(location: 0, length: 0), in: [Block()]) }
        guard let first = incoming.first else { return (blocks, range.location) }
        let start = blockLocation(in: blocks, offset: range.location)
        let end = blockLocation(in: blocks, offset: NSMaxRange(range))
        let leading = blocks[start.index], trailing = blocks[end.index]
        func editable(_ kind: Block.Kind) -> Bool { !kind.isAtomic && kind != .divider }
        if incoming.count == 1, first.kind == .paragraph, start.index == end.index, editable(leading.kind) {
            let prefix = (leading.text as NSString).substring(to: start.offset)
            let suffix = (leading.text as NSString).substring(from: end.offset)
            var next = blocks
            next[start.index].text = prefix + first.text + suffix
            let insertionEnd = start.offset + first.text.utf16.count
            let pastedStyles = (first.styles ?? []).map { style in
                var style = style; style.start += start.offset; return style
            }
            next[start.index].styles = sliceStyles(leading, from: 0, to: start.offset, shiftedTo: 0) + pastedStyles
                + sliceStyles(leading, from: end.offset, to: leading.text.utf16.count, shiftedTo: insertionEnd)
            return (next, range.location + first.text.utf16.count)
        }
        var next = Array(blocks.prefix(start.index))
        if editable(leading.kind), start.offset > 0 {
            var left = leading
            left.text = (leading.text as NSString).substring(to: start.offset)
            left.styles = sliceStyles(leading, from: 0, to: start.offset, shiftedTo: 0)
            next.append(left)
        } else if !editable(leading.kind), start.offset > 0 { next.append(leading) }
        next.append(contentsOf: incoming)
        let nextIndex = next.count
        var caret = next.reduce(0) { $0 + $1.text.utf16.count + 1 } - 1
        if editable(trailing.kind), end.offset < trailing.text.utf16.count {
            var right = trailing
            if start.index == end.index, start.offset > 0 { right.id = UUID() }
            right.text = (trailing.text as NSString).substring(from: end.offset)
            right.styles = sliceStyles(trailing, from: end.offset, to: trailing.text.utf16.count, shiftedTo: 0)
            next.append(right)
        } else if !editable(trailing.kind), end.offset == 0 { next.append(trailing) }
        next.append(contentsOf: blocks.dropFirst(end.index + 1))
        if let last = incoming.last, !editable(last.kind) || last.kind == .code {
            if !next.indices.contains(nextIndex) || next[nextIndex].kind != .paragraph { next.insert(Block(), at: nextIndex) }
            caret += 1
        }
        return (next, caret)
    }

    private static func replaceAcrossAtomicBlocks(_ blocks: [Block], from start: (index: Int, offset: Int),
                                           to end: (index: Int, offset: Int), with input: String) -> [Block] {
        let first = blocks[start.index], last = blocks[end.index]
        // A one-character hosted block is atomic. Preserve it only if the edit didn't consume its marker.
        let left = first.kind.isAtomic && start.offset > 0 ? first : nil
        let right = last.kind.isAtomic && end.offset == 0 ? last : nil
        let prefix = first.kind.isAtomic ? "" : (first.text as NSString).substring(to: start.offset)
        let suffix = last.kind.isAtomic ? "" : (last.text as NSString).substring(from: end.offset)
        let parts = (prefix + input + suffix).components(separatedBy: "\n")
        var replacement = parts.map { Block($0) }
        if !first.kind.isAtomic {
            replacement[0] = first
            replacement[0].text = parts[0]
            replacement[0].styles = sliceStyles(first, from: 0, to: start.offset, shiftedTo: 0)
        }
        if !last.kind.isAtomic, let i = replacement.indices.last {
            replacement[i].styles = (replacement[i].styles ?? []) + sliceStyles(last, from: end.offset,
                to: last.text.utf16.count, shiftedTo: parts[i].utf16.count - suffix.utf16.count)
        }
        if left != nil || right != nil { replacement.removeAll { $0.text.isEmpty && input.isEmpty } }
        if let left { replacement.insert(left, at: 0) }
        if let right { replacement.append(right) }
        var next = blocks
        next.replaceSubrange(start.index...end.index, with: replacement)
        return next.isEmpty ? [Block()] : next
    }

    private static func sliceStyles(_ block: Block, from: Int, to: Int, shiftedTo: Int) -> [Block.InlineStyle] {
        (block.styles ?? []).compactMap { style in
            let a = max(style.start, from), b = min(style.start + style.length, to)
            guard b > a else { return nil }
            return .init(start: a - from + shiftedTo, length: b - a, format: style.format, rgb: style.rgb, url: style.url)
        }
    }

    /// The destination is a gap in the original block order, including the final gap.
    public static func move(in blocks: [Block], source: Int, toGap gap: Int) -> (blocks: [Block], index: Int)? {
        guard blocks.indices.contains(source), (0...blocks.count).contains(gap) else { return nil }
        let target = gap - (gap > source ? 1 : 0)
        guard target != source else { return nil }
        var next = blocks
        next.insert(next.remove(at: source), at: target)
        return (next, target)
    }

    /// End a code block on a second Enter on its final empty line, or immediately with Shift-Enter.
    public static func leaveCode(in blocks: [Block], selection: NSRange, forced: Bool) -> (blocks: [Block], caret: Int)? {
        guard !blocks.isEmpty else { return nil }
        let index = blockLocation(in: blocks, offset: selection.location).index
        let block = blocks[index]
        guard block.kind == .code else { return nil }
        let start = blocks.prefix(index).reduce(0) { $0 + $1.text.utf16.count + 1 }
        var next = blocks
        if !forced {
            guard selection.length == 0, selection.location == start + block.text.utf16.count,
                  let separator = block.text.lastIndex(of: "\u{2028}"),
                  block.text[block.text.index(after: separator)...].allSatisfy(\.isWhitespace) else { return nil }
            next[index].text = String(block.text[..<separator])
            if let styles = block.styles {
                let end = next[index].text.utf16.count
                next[index].styles = styles.compactMap { style in
                    guard style.start < end else { return nil }
                    return .init(start: style.start, length: min(style.length, end - style.start), format: style.format, rgb: style.rgb, url: style.url)
                }
            }
        }
        let following = index + 1
        if following == next.count || next[following].kind != .paragraph { next.insert(Block(), at: following) }
        return (next, start + next[index].text.utf16.count + 1)
    }

    /// Delete the empty block itself, not the separator or its neighbor.
    public static func deleteEmptyBlock(in blocks: [Block], at selection: NSRange, backwards: Bool) -> (blocks: [Block], caret: Int)? {
        guard !blocks.isEmpty, selection.length == 0 else { return nil }
        let position = blockLocation(in: blocks, offset: selection.location)
        guard position.offset == 0, blocks[position.index].text.isEmpty,
              !blocks[position.index].kind.isAtomic else { return nil }
        guard blocks.count > 1 else {
            return blocks[0].kind == .paragraph ? nil : ([Block()], 0)
        }
        var next = blocks
        next.remove(at: position.index)
        // Do not jump over a media block to find text elsewhere after removing this gap.
        func editable(_ index: Int) -> Int? {
            guard next.indices.contains(index), !next[index].kind.isAtomic, next[index].kind != .divider else { return nil }
            return index
        }
        let before = editable(position.index - 1), after = editable(position.index)
        let preferred = backwards ? before ?? after : after ?? before
        guard let destination = preferred else { return deleteBlock(in: blocks, at: position.index) }
        let start = next.prefix(destination).reduce(0) { $0 + $1.text.utf16.count + 1 }
        return (next, start + (destination < position.index ? next[destination].text.utf16.count : 0))
    }

    public static func deleteBlock(in blocks: [Block], at index: Int) -> (blocks: [Block], caret: Int)? {
        guard blocks.indices.contains(index) else { return nil }
        var next = blocks
        next.remove(at: index)
        if next.isEmpty { next.append(Block()) }
        let caret = next.prefix(index).reduce(0) { $0 + $1.text.utf16.count + 1 }
        return (next, min(caret, next.reduce(0) { $0 + $1.text.utf16.count } + next.count - 1))
    }

    public static func blockLocation(in blocks: [Block], offset: Int) -> (index: Int, offset: Int) {
        var remaining = max(0, offset)
        for (i, block) in blocks.enumerated() {
            let length = block.text.utf16.count
            if remaining <= length || i == blocks.count - 1 { return (i, min(remaining, length)) }
            remaining -= length + 1
        }
        return (0, 0)
    }
}

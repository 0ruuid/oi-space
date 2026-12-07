import SwiftUI
import OiSpaceKit

struct SidebarTreeDrop: Equatable {
    enum Zone { case before, inside, after, root }
    let id: UUID?
    let zone: Zone
}

struct SidebarRowFrames: PreferenceKey {
    static var defaultValue: [UUID: CGRect] { [:] }
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

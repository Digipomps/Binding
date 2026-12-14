import SwiftUI
import CellBase
import CellApple

/// Edit-mode canvas (HD-0688).
///
/// Earlier this view was a second, partial renderer: it recursed only into HStack, VStack,
/// ScrollView, Section content, ZStack and static Grid, and drew every other element
/// (List, Tabs, Reference, …) as one opaque block. Nothing inside a List row could be
/// selected, which is why the elements in «HAVEN Agent på denne maskinen» (a List of row
/// kinds) could not be chosen.
///
/// Now the ordinary renderer draws the surface, and CellApple hands every element it draws
/// to this view through `SkeletonEditorDecorator`, with the same paths as the web editor
/// (List row template = child 0, Tabs = running index through the panels).
struct EditorSelectableSkeletonView: View {
    let element: SkeletonElement
    let path: SkeletonNodePath
    let selectedPath: SkeletonNodePath?
    let highlightedDropTargetPaths: Set<SkeletonNodePath>
    let onSelect: (SkeletonNodePath) -> Void

    @EnvironmentObject private var viewModel: PortholeBindingViewModel

    var body: some View {
        BindingSkeletonView(element: element, extractsPresentations: false)
            .environmentObject(viewModel)
            .skeletonEditorDecorator(decorator)
    }

    private var decorator: SkeletonEditorDecorator {
        let base = path.indices
        let selectedPath = selectedPath
        let dropTargets = highlightedDropTargetPaths
        let onSelect = onSelect
        return SkeletonEditorDecorator { indices, element, content in
            EditorSelectionDecoration.decorate(
                content,
                element: element,
                path: SkeletonNodePath(indices: base + indices),
                isSelected: selectedPath == SkeletonNodePath(indices: base + indices),
                isDropTarget: dropTargets.contains(SkeletonNodePath(indices: base + indices)),
                onSelect: onSelect
            )
        }
    }
}

enum EditorSelectionDecoration {
    /// Frame, drop highlight, bounds anchor and tap-to-select for one rendered element.
    ///
    /// Leaves get a hit layer on top, so a click selects the element instead of pressing a
    /// button, typing in a field or flipping a toggle while editing. Containers take taps in
    /// their own empty area only; a child's own gesture wins, so the innermost element under
    /// the pointer is selected, as on web.
    static func decorate(
        _ content: AnyView,
        element: SkeletonElement,
        path: SkeletonNodePath,
        isSelected: Bool,
        isDropTarget: Bool,
        onSelect: @escaping (SkeletonNodePath) -> Void
    ) -> AnyView {
        let framed = content
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isDropTarget ? Color.accentColor.opacity(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        isSelected ? Color.accentColor : (isDropTarget ? Color.accentColor.opacity(0.45) : Color.clear),
                        lineWidth: isSelected ? 2 : (isDropTarget ? 1.5 : 0)
                    )
                    .allowsHitTesting(false)
            )
            .anchorPreference(key: EditorSkeletonNodeBoundsPreferenceKey.self, value: .bounds) { [path.description: $0] }
            .accessibilityIdentifier("skeleton-editor-node:" + path.description)

        if catchesTapsAbove(element) {
            return AnyView(
                framed.overlay(
                    Rectangle()
                        .fill(Color.white.opacity(0.001))
                        .contentShape(Rectangle())
                        .onTapGesture { onSelect(path) }
                        .accessibilityLabel(SkeletonTreeQueries.displayName(for: element))
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                )
            )
        }
        return AnyView(
            framed
                .contentShape(Rectangle())
                .onTapGesture { onSelect(path) }
        )
    }

    /// Elements whose inside the editor does not address: a tap anywhere on them selects them.
    static func catchesTapsAbove(_ element: SkeletonElement) -> Bool {
        switch element {
        case .Grid(let grid):
            // Items from a data source carry no path (as on web); keep their buttons inert.
            return grid.keypath?.isEmpty == false
        case .HStack, .VStack, .ScrollView, .Section, .ZStack, .Tabs, .List:
            return false
        default:
            return true
        }
    }
}

struct EditorSkeletonNodeBoundsPreferenceKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]

    /// A List template is drawn once per row with the same path; like web, the toolbar and
    /// drop slots anchor at the first drawn instance.
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { current, _ in current })
    }
}

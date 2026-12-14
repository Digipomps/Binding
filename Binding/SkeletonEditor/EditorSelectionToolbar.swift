import SwiftUI
import CellBase

/// The toolbar beside the selected element, with the same tools and placement as the web
/// editor's `nav.skeleton-element-toolbar` (CellScaffold `porthole-editor-panels.js`):
/// kind label, Forelder, ↑, ↓, Dupliser, Pakk inn, Slett. It sits 6 pt above the element,
/// below it when there is no room above, and is kept inside the canvas (HD-0688).
struct EditorSelectionToolbar: View {
    @ObservedObject var editorState: EditorState
    var onShowProperties: (() -> Void)?

    var body: some View {
        let capabilities = editorState.selectionToolbarCapabilities
        HStack(spacing: 4) {
            Text(kindLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            tool("Forelder", systemImage: "arrow.up.left", enabled: capabilities.canSelectParent) {
                editorState.selectParentOfSelection()
            }
            tool("Flytt opp", systemImage: "arrow.up", enabled: capabilities.canMoveUp) {
                editorState.moveSelection(by: -1)
            }
            tool("Flytt ned", systemImage: "arrow.down", enabled: capabilities.canMoveDown) {
                editorState.moveSelection(by: 1)
            }
            tool("Dupliser", systemImage: "plus.square.on.square", enabled: capabilities.canDuplicate) {
                editorState.duplicateSelection()
            }
            tool("Pakk inn i VStack", systemImage: "square.stack", enabled: capabilities.canWrap) {
                editorState.wrapSelectionInVStack()
            }
            if let onShowProperties {
                tool("Egenskaper", systemImage: "slider.horizontal.3", enabled: editorState.selectedNodePath != nil) {
                    onShowProperties()
                }
            }
            tool("Slett", systemImage: "trash", enabled: capabilities.canDelete, role: .destructive) {
                editorState.deleteSelection()
            }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.accentColor.opacity(0.5), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("skeleton-element-toolbar")
    }

    private var kindLabel: String {
        guard let workingCopy = editorState.workingCopy,
              let path = editorState.selectedNodePath,
              let element = SkeletonTreeQueries.element(in: workingCopy, at: path) else { return "" }
        return SkeletonTreeQueries.displayName(for: element)
    }

    private func tool(
        _ title: String,
        systemImage: String,
        enabled: Bool,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemName: systemImage)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(title)
        .accessibilityLabel(title)
    }

    static let gap: CGFloat = 6
    static let estimatedHeight: CGFloat = 34

    /// Centre point for the toolbar: above the element if it fits, else below; clamped to the canvas.
    static func position(for rect: CGRect, toolbarSize: CGSize, in canvas: CGSize) -> CGPoint {
        let height = toolbarSize.height > 0 ? toolbarSize.height : estimatedHeight
        let width = toolbarSize.width > 0 ? toolbarSize.width : 280
        var y = rect.minY - gap - height / 2
        if y - height / 2 < 0 {
            y = rect.maxY + gap + height / 2
        }
        y = min(max(y, height / 2), max(height / 2, canvas.height - height / 2))
        var x = rect.minX + width / 2
        x = min(max(x, width / 2), max(width / 2, canvas.width - width / 2))
        return CGPoint(x: x, y: y)
    }
}

import Combine
import CoreGraphics

final class WorkspaceLayoutState: ObservableObject {
  @Published private(set) var inspectorPanelWidth: CGFloat =
    WorkspacePreferencesAdapter.inspectorPanelWidth()
  @Published private(set) var toolPaletteVisible = WorkspacePreferencesAdapter.toolPaletteVisible()
  @Published private(set) var overlayInspectorVisible = false
  @Published private(set) var windowLayoutMode: WindowLayoutMode = .wide

  func setOverlayInspectorVisible(_ visible: Bool) {
    overlayInspectorVisible = visible
  }

  func setWindowLayoutMode(_ mode: WindowLayoutMode) {
    windowLayoutMode = mode
  }

  func setToolPaletteVisible(_ visible: Bool) {
    toolPaletteVisible = visible
    WorkspacePreferencesAdapter.setToolPaletteVisible(visible)
  }

  func setInspectorPanelWidth(_ width: CGFloat) {
    inspectorPanelWidth = width
    WorkspacePreferencesAdapter.setInspectorPanelWidth(width)
  }

  func resetStoredLayout() {
    inspectorPanelWidth = WorkspacePreferencesAdapter.inspectorPanelWidth()
    toolPaletteVisible = WorkspacePreferencesAdapter.toolPaletteVisible()
  }
}

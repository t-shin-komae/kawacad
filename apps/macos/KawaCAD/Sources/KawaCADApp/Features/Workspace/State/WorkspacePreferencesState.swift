import Combine
import KawaCADOutput

/// Persistent workspace display choices. These are independent of the Core
/// document and are the Swift counterpart of `useWorkspacePreferences`.
final class WorkspacePreferencesState: ObservableObject {
  @Published private(set) var gridVisible = true
  @Published private(set) var showsUnderConstrained = false
  @Published private(set) var gridSpacingMM = WorkspacePreferencesAdapter.gridSpacingMM()
  @Published private(set) var a4ReferenceVisible = true
  @Published private(set) var a4ReferenceOrientation: OutputPrintOrientation = .portrait
  @Published private(set) var gridSnapEnabled = true
  @Published private(set) var pointSnapEnabled = true
  @Published private(set) var inspectorPanelVisible =
    WorkspacePreferencesAdapter.inspectorPanelVisible()
  @Published private(set) var bottomWorkbenchVisible = false
  func setGridVisible(_ visible: Bool) { gridVisible = visible }
  func setShowsUnderConstrained(_ visible: Bool) { showsUnderConstrained = visible }
  func setGridSpacingMM(_ value: Double) {
    guard WorkspacePreferencesAdapter.gridSpacingOptionsMM.contains(value) else { return }
    gridSpacingMM = value
    WorkspacePreferencesAdapter.setGridSpacingMM(value)
  }
  func setA4ReferenceVisible(_ visible: Bool) { a4ReferenceVisible = visible }
  func setA4ReferenceOrientation(_ orientation: OutputPrintOrientation) {
    a4ReferenceOrientation = orientation
  }

  @discardableResult
  func syncLoadedPrintOrientation(_ orientation: OutputPrintOrientation) -> Bool {
    let changed = a4ReferenceOrientation != orientation
    a4ReferenceOrientation = orientation
    return changed
  }
  func setGridSnapEnabled(_ enabled: Bool) { gridSnapEnabled = enabled }
  func setPointSnapEnabled(_ enabled: Bool) { pointSnapEnabled = enabled }
  func setBottomWorkbenchVisible(_ visible: Bool) {
    bottomWorkbenchVisible = visible
  }

  func setInspectorPanelVisible(_ visible: Bool) {
    inspectorPanelVisible = visible
    WorkspacePreferencesAdapter.setInspectorPanelVisible(visible)
  }

  func resetStoredLayout() {
    WorkspacePreferencesAdapter.resetLayoutPreferences()
    inspectorPanelVisible = WorkspacePreferencesAdapter.inspectorPanelVisible()
  }
}

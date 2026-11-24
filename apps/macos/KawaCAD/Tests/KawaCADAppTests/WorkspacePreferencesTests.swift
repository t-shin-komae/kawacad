import Foundation
import Testing

@testable import KawaCADApp

@Test("ツールパレット表示設定は保存され、レイアウトリセットで既定値へ戻る")
func tool_palette_visibility_preference_persists_and_resets() throws {
  let suiteName = "KawaCADAppTests.WorkspacePreferencesTests"
  let userDefaults = try #require(UserDefaults(suiteName: suiteName))
  userDefaults.removePersistentDomain(forName: suiteName)
  defer { userDefaults.removePersistentDomain(forName: suiteName) }

  WorkspacePreferencesAdapter.setToolPaletteVisible(false, userDefaults: userDefaults)
  #expect(WorkspacePreferencesAdapter.toolPaletteVisible(userDefaults: userDefaults) == false)

  WorkspacePreferencesAdapter.resetLayoutPreferences(groupIDs: [], userDefaults: userDefaults)
  #expect(WorkspacePreferencesAdapter.toolPaletteVisible(userDefaults: userDefaults))
}

@Test("グリッド間隔は許可値だけ保存し、再読込できる")
func grid_spacing_preference_persists() throws {
  let suiteName = "KawaCADAppTests.GridSpacingPreferencesTests"
  let userDefaults = try #require(UserDefaults(suiteName: suiteName))
  userDefaults.removePersistentDomain(forName: suiteName)
  defer { userDefaults.removePersistentDomain(forName: suiteName) }

  #expect(WorkspacePreferencesAdapter.gridSpacingMM(userDefaults: userDefaults) == 5)
  WorkspacePreferencesAdapter.setGridSpacingMM(2.5, userDefaults: userDefaults)
  #expect(WorkspacePreferencesAdapter.gridSpacingMM(userDefaults: userDefaults) == 2.5)
  WorkspacePreferencesAdapter.setGridSpacingMM(3, userDefaults: userDefaults)
  #expect(WorkspacePreferencesAdapter.gridSpacingMM(userDefaults: userDefaults) == 2.5)
  WorkspacePreferencesAdapter.setGridSpacingMM(5, userDefaults: userDefaults)
  #expect(WorkspacePreferencesAdapter.gridSpacingMM(userDefaults: userDefaults) == 5)
  #expect(userDefaults.object(forKey: WorkspacePreferencesAdapter.gridSpacingKey) == nil)
}

@Test("グリッドスナップは選択した間隔に一致する")
@MainActor
func grid_spacing_controls_snap() {
  let inputs = CanvasTestInputBuilder()
  inputs.pointSnapEnabled = false
  inputs.gridSpacingMM = 2.5
  let view = inputs.makeView(frame: CGRect(x: 0, y: 0, width: 520, height: 736))
  let pageRect = view.pageRect(in: view.bounds)
  let point = view.canvasPoint(for: ModelPoint(xMM: 7.4, yMM: -7.4), in: pageRect)

  #expect(
    view.snappedModelPoint(for: point, in: pageRect)
      == ModelPoint(xMM: 7.5, yMM: -7.5))
}

import CoreGraphics
import Foundation

enum WorkspacePreferencesAdapter {
  static let inspectorPanelVisibleKey = "leather.layout.v2.inspectorPanelVisible"
  static let toolPaletteVisibleKey = "leather.layout.v2.toolPaletteVisible"
  static let inspectorPanelWidthKey = "leather.layout.v2.inspectorPanelWidth"
  static let gridSpacingKey = "leather.canvas.gridSpacingMm"
  static let gridSpacingOptionsMM: [Double] = [1, 2, 2.5, 5, 10, 20]
  static let defaultInspectorPanelWidth: CGFloat = WindowLayoutPolicy.minimumInspectorContentWidth

  static func gridSpacingMM(userDefaults: UserDefaults = .standard) -> Double {
    let value = userDefaults.double(forKey: gridSpacingKey)
    return gridSpacingOptionsMM.contains(value) ? value : 5
  }

  static func setGridSpacingMM(_ value: Double, userDefaults: UserDefaults = .standard) {
    guard gridSpacingOptionsMM.contains(value) else { return }
    if value == 5 {
      userDefaults.removeObject(forKey: gridSpacingKey)
    } else {
      userDefaults.set(value, forKey: gridSpacingKey)
    }
  }

  static func inspectorPanelVisible(userDefaults: UserDefaults = .standard) -> Bool {
    userDefaults.object(forKey: inspectorPanelVisibleKey) as? Bool ?? true
  }

  static func setInspectorPanelVisible(_ value: Bool, userDefaults: UserDefaults = .standard) {
    userDefaults.set(value, forKey: inspectorPanelVisibleKey)
  }

  static func toolPaletteVisible(userDefaults: UserDefaults = .standard) -> Bool {
    userDefaults.object(forKey: toolPaletteVisibleKey) as? Bool ?? true
  }

  static func setToolPaletteVisible(_ value: Bool, userDefaults: UserDefaults = .standard) {
    userDefaults.set(value, forKey: toolPaletteVisibleKey)
  }

  static func inspectorPanelWidth(userDefaults: UserDefaults = .standard) -> CGFloat {
    let value = userDefaults.double(forKey: inspectorPanelWidthKey)
    return value == 0 ? defaultInspectorPanelWidth : value
  }

  static func setInspectorPanelWidth(_ value: CGFloat, userDefaults: UserDefaults = .standard) {
    userDefaults.set(Double(value), forKey: inspectorPanelWidthKey)
  }

  static func resetLayoutPreferences(userDefaults: UserDefaults = .standard) {
    userDefaults.removeObject(forKey: inspectorPanelVisibleKey)
    userDefaults.removeObject(forKey: toolPaletteVisibleKey)
    userDefaults.removeObject(forKey: inspectorPanelWidthKey)
  }
}

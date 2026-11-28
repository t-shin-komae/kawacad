import CoreGraphics
import Foundation

enum WindowLayoutMode: Equatable {
  case compact
  case wide
}

struct WindowLayoutPolicy {
  static let minimumWindowWidth: CGFloat = 1024
  static let minimumInspectorContentWidth: CGFloat = 440
  static let maximumInspectorWidth: CGFloat = 520
  static let canvasMinimumWidth: CGFloat = 640
  static let panelResizeHandleWidth: CGFloat = 8

  static let inspectorDockWidthRange = minimumInspectorContentWidth...maximumInspectorWidth

  let mode: WindowLayoutMode
  let inspectorWidth: CGFloat

  init(contentWidth: CGFloat, inspectorWidth: CGFloat, toolPaletteVisible: Bool) {
    let railWidth = toolPaletteVisible ? ToolPalette.railWidth + 1 : 0
    let workspaceWidth = contentWidth - railWidth
    let width =
      inspectorWidth.isFinite
      ? min(max(inspectorWidth, Self.minimumInspectorContentWidth), Self.maximumInspectorWidth)
      : Self.minimumInspectorContentWidth
    let dockSpace = workspaceWidth - Self.canvasMinimumWidth - Self.panelResizeHandleWidth
    mode = dockSpace >= Self.minimumInspectorContentWidth ? .wide : .compact
    self.inspectorWidth = mode == .wide ? min(width, dockSpace) : Self.minimumInspectorContentWidth
  }

  static func constrainedWindowWidth(_ proposedWidth: CGFloat, visibleScreenWidth: CGFloat)
    -> CGFloat
  {
    guard proposedWidth.isFinite, visibleScreenWidth.isFinite, visibleScreenWidth > 0 else {
      return proposedWidth
    }
    let minimumWidth = min(minimumWindowWidth, visibleScreenWidth)
    return min(max(proposedWidth, minimumWidth), visibleScreenWidth)
  }
}

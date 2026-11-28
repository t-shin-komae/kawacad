import AppKit
import SwiftUI
import XCTest

@testable import KawaCADApp

final class ComparisonScreenshotTests: XCTestCase {
  @MainActor
  func testComparisonScreenshots() throws {
    guard let path = ProcessInfo.processInfo.environment["KAWACAD_SCREENSHOT_OUTPUT_DIR"] else {
      return
    }

    let destination = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

    for (theme, scheme, appearance) in [
      ("light", ColorScheme.light, NSAppearance.Name.aqua),
      ("dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
    ] {
      let editor = AppCoordinator()
      XCTAssertTrue(editor.cadSession.hasDocument, "Build kawacad-core-process before capturing.")
      editor.actions.uiBindings.menu.activateTool(.line)
      editor.actions.canvas.handleCanvasPlacement(ModelPoint(xMM: -30, yMM: -16))
      editor.actions.canvas.handleCanvasPlacement(ModelPoint(xMM: 26, yMM: 18))
      editor.actions.uiBindings.menu.activateTool(.select)
      if let line = editor.actions.document.entities.first {
        editor.actions.canvas.selectEntity(line.id)
      }

      let workspace = WorkspaceViewPropsFactory(
        actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
        canvasPresentation: editor.canvasPresentation)
      let state = workspace.workspaceViewState
      let actions = workspace.workspaceViewActions
      for width: CGFloat in [1024, 1440] {
        try capture(
          MainWindowView().environmentObject(editor),
          size: CGSize(width: width, height: 780), scheme: scheme, appearance: appearance,
          to: destination.appendingPathComponent("swift-workspace-\(Int(width))-\(theme).png"))
      }

      try capture(
        CADToolbar(
          state: state.toolbarState, actions: actions.toolbarActions,
          workspaceLayoutMode: .wide, density: .expanded),
        size: CGSize(width: 1532, height: 54), scheme: scheme, appearance: appearance,
        to: destination.appendingPathComponent("swift-toolbar-expanded-\(theme).png"))

      try capture(
        ToolPalette(state: state.toolPaletteState, actions: actions.toolPaletteActions),
        size: CGSize(width: 240, height: 800), scheme: scheme, appearance: appearance,
        to: destination.appendingPathComponent("swift-tool-palette-basic-\(theme).png"))

      let emptyEditor = AppCoordinator()
      let emptyCanvas = emptyEditor.actions.canvas
      try capture(
        CADCanvas(
          renderInput: emptyCanvas.canvasRenderInput,
          interactionInput: emptyCanvas.canvasInteractionInput,
          actions: emptyCanvas.canvasActionGroups),
        size: CGSize(width: 800, height: 520), scheme: scheme, appearance: appearance,
        to: destination.appendingPathComponent("swift-canvas-empty-\(theme).png"))
    }

    let rectangleEditor = AppCoordinator()
    rectangleEditor.actions.uiBindings.menu.activateTool(.rectangle)
    rectangleEditor.actions.canvas.handleCanvasPlacement(ModelPoint(xMM: -50, yMM: -30))
    rectangleEditor.actions.canvas.handleCanvasHover(ModelPoint(xMM: 50, yMM: 30))
    rectangleEditor.actions.canvas.beginRectangleDimensionEntry()
    try capture(
      MainWindowView().environmentObject(rectangleEditor),
      size: CGSize(width: 1440, height: 900), scheme: .light, appearance: .aqua,
      to: destination.appendingPathComponent("swift-rectangle-dimensions-light.png"))
  }

  @MainActor
  private func capture<Content: View>(
    _ content: Content,
    size: CGSize,
    scheme: ColorScheme,
    appearance: NSAppearance.Name,
    to url: URL
  ) throws {
    let bounds = CGRect(origin: .zero, size: size)
    let host = NSHostingView(rootView: content.environment(\.colorScheme, scheme))
    host.frame = bounds
    let window = NSWindow(
      contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    window.contentView = host
    defer { window.close() }

    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    host.layoutSubtreeIfNeeded()
    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: bounds))
    host.cacheDisplay(in: bounds, to: bitmap)
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
  }
}

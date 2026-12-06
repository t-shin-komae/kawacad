import AppKit
import ScreenCaptureKit
import SwiftUI
import XCTest

@testable import KawaCADApp

final class ComparisonScreenshotTests: XCTestCase {
  @MainActor
  func testComparisonScreenshots() async throws {
    guard let path = ProcessInfo.processInfo.environment["KAWACAD_SCREENSHOT_OUTPUT_DIR"] else {
      throw XCTSkip("画面比較スクリプトから実行してください")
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
        try await capture(
          MainWindowView().environmentObject(editor),
          size: CGSize(width: width, height: 780), scheme: scheme, appearance: appearance,
          includeWindowFrame: true,
          toolbarURL: width == 1440
            ? destination.appendingPathComponent("swift-toolbar-expanded-\(theme).png") : nil,
          to: destination.appendingPathComponent("swift-workspace-\(Int(width))-\(theme).png"))
      }

      try await capture(
        ToolPalette(state: state.toolPaletteState, actions: actions.toolPaletteActions),
        size: CGSize(width: 240, height: 800), scheme: scheme, appearance: appearance,
        to: destination.appendingPathComponent("swift-tool-palette-basic-\(theme).png"))

      let line = try XCTUnwrap(editor.actions.document.entities.first)
      if case .line(let start, let end, _) = line.geometry {
        let canvas = editor.actions.canvas
        canvas.activateTool(.stitchGuide)
        canvas.handleCanvasPlacement(start)
        canvas.handleCanvasPlacement(start)
        canvas.handleCanvasPlacement(end)
        try await capture(
          MainWindowView().environmentObject(editor),
          size: CGSize(width: 1440, height: 780), scheme: scheme, appearance: appearance,
          includeWindowFrame: true,
          to: destination.appendingPathComponent("swift-stitch-guide-\(theme).png"))
        canvas.activateTool(.select)
        canvas.selectEntity(line.id)

        let factory = DocumentCommandFactory()
        let value = ["fixedMm": CanvasInteractionFeature.distance(start, end)]
        XCTAssertTrue(
          editor.actions.document.executeDocumentCommand(
            factory.makeAddConstraintCommand(
              kind: "segmentLength", displayName: CanvasTool.segmentLength.displayName,
              targets: [line.entitySelectionTarget.constraintJSON], value: value)))
        let endpoints = [
          CoreConstraintTarget.controlPoint(entityID: line.id, point: .end),
          CoreConstraintTarget.controlPoint(entityID: line.id, point: .start),
        ]
        _ = editor.actions.document.executeDocumentCommand(
          factory.makeAddConstraintCommand(
            kind: "distance", displayName: CanvasTool.distance.displayName,
            targets: endpoints.map(\.jsonObject), value: value))
        try await capture(
          MainWindowView().environmentObject(editor),
          size: CGSize(width: 1024, height: 780), scheme: scheme, appearance: appearance,
          includeWindowFrame: true,
          to: destination.appendingPathComponent("swift-duplicate-driving-dimension-\(theme).png"))
      } else {
        XCTFail("線分の作図に失敗しました")
      }

      let reference = DimensionSideChangePreview.Reference(
        start: .init(xMM: -16, yMM: 0), end: .init(xMM: 16, yMM: 0))
      let sidePreview = DimensionSideChangePreview(
        token: "screenshot",
        changes: [
          .init(
            kind: "pointLineDistance", isRoundHoleCenter: true,
            reference: reference, previousReference: reference,
            before: .init(xMM: 0, yMM: 4), after: .init(xMM: 3, yMM: -12))
        ])
      try await capture(
        DimensionSideChangeDialog(preview: sidePreview, resolve: { _ in })
          .frame(width: 520, height: 350)
          .background(Color(nsColor: .windowBackgroundColor)),
        size: CGSize(width: 520, height: 350), scheme: scheme, appearance: appearance,
        to: destination.appendingPathComponent("swift-dimension-side-change-\(theme).png"))

      let emptyEditor = AppCoordinator()
      let emptyCanvas = emptyEditor.actions.canvas
      try await capture(
        CADCanvas(
          renderInput: emptyCanvas.canvasRenderInput,
          interactionInput: emptyCanvas.canvasInteractionInput,
          actions: emptyCanvas.canvasActionGroups),
        size: CGSize(width: 800, height: 520), scheme: scheme, appearance: appearance,
        to: destination.appendingPathComponent("swift-canvas-empty-\(theme).png"))
    }

    let offsetEditor = AppCoordinator()
    let offsetCanvas = offsetEditor.actions.canvas
    offsetEditor.workspacePreferences.setGridSnapEnabled(false)
    offsetEditor.workspacePreferences.setPointSnapEnabled(false)
    offsetCanvas.activateTool(.rectangle)
    offsetCanvas.handleCanvasPlacement(.init(xMM: -42, yMM: -25))
    offsetCanvas.handleCanvasPlacement(.init(xMM: 42, yMM: 25))
    let offset = ProjectDerivedElement(
      id: "derived:guide-review", layerID: "layer:cut-line",
      sourceEntityIDs: offsetEditor.actions.document.entities.map(\.id),
      distanceMM: 5, distanceParameterID: nil, direction: .inward)
    XCTAssertTrue(
      offsetEditor.actions.document.executeDocumentCommand(
        DocumentCommandFactory().makeAddDerivedElementCommand(offset)))
    offsetCanvas.activateTool(.stitchGuide)
    offsetCanvas.handleCanvasPlacement(.init(xMM: 0, yMM: -20))
    offsetCanvas.handleCanvasPlacement(.init(xMM: 0, yMM: -20))
    XCTAssertEqual(offsetCanvas.leatherPatternPreview?.canCommit, true)
    try await capture(
      MainWindowView().environmentObject(offsetEditor),
      size: CGSize(width: 1440, height: 780), scheme: .light, appearance: .aqua,
      includeWindowFrame: true,
      to: destination.appendingPathComponent("swift-stitch-guide-closed-offset-light.png"))

    let rectangleEditor = AppCoordinator()
    rectangleEditor.actions.uiBindings.menu.activateTool(.rectangle)
    rectangleEditor.actions.canvas.handleCanvasPlacement(ModelPoint(xMM: -50, yMM: -30))
    rectangleEditor.actions.canvas.handleCanvasHover(ModelPoint(xMM: 50, yMM: 30))
    rectangleEditor.actions.canvas.beginRectangleDimensionEntry()
    try await capture(
      MainWindowView().environmentObject(rectangleEditor),
      size: CGSize(width: 1440, height: 900), scheme: .light, appearance: .aqua,
      includeWindowFrame: true,
      to: destination.appendingPathComponent("swift-rectangle-dimensions-light.png"))
  }

  @MainActor
  private func capture<Content: View>(
    _ content: Content,
    size: CGSize,
    scheme: ColorScheme,
    appearance: NSAppearance.Name,
    includeWindowFrame: Bool = false,
    toolbarURL: URL? = nil,
    to url: URL
  ) async throws {
    let bounds = CGRect(origin: .zero, size: size)
    let controller = NSHostingController(rootView: content.environment(\.colorScheme, scheme))
    let window = NSWindow(
      contentRect: bounds,
      styleMask: includeWindowFrame ? [.titled, .closable, .resizable] : [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    window.contentViewController = controller
    window.setContentSize(size)
    if includeWindowFrame { window.makeKeyAndOrderFront(nil) }
    defer { window.close() }

    let host = controller.view
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(includeWindowFrame ? 400 : 100))
    let image: CGImage
    if includeWindowFrame {
      XCTAssertFalse(window.toolbar?.visibleItems?.isEmpty ?? true)
      // WindowServer composites the glass; AppKit view snapshots omit that layer.
      let ownWindows = try await SCShareableContent.currentProcess.windows
      let target = try XCTUnwrap(ownWindows.first { $0.windowID == window.windowNumber })
      let filter = SCContentFilter(desktopIndependentWindow: target)
      let config = SCStreamConfiguration()
      config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
      config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
      config.ignoreShadowsSingleWindow = true
      config.showsCursor = false
      image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
    } else {
      let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: bounds))
      host.cacheDisplay(in: bounds, to: bitmap)
      image = try XCTUnwrap(bitmap.cgImage)
    }
    try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
      .write(to: url)

    if let toolbarURL {
      let scale = CGFloat(image.height) / window.frame.height
      let height = (window.frame.height - window.contentLayoutRect.height) * scale
      let strip = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: height)
      let toolbar = try XCTUnwrap(image.cropping(to: strip))
      try XCTUnwrap(NSBitmapImageRep(cgImage: toolbar).representation(using: .png, properties: [:]))
        .write(to: toolbarURL)
    }
  }
}

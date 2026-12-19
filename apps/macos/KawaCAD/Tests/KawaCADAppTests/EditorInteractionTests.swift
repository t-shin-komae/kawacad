import AppKit
import Testing

@testable import KawaCADApp

@MainActor
struct EditorInteractionTests {
  @Test("確定済みガイドの間隔を縫い線に沿って測り、経路がなければ直線距離にする")
  func stitchGuideSpacingMeasuresTheAvailablePath() throws {
    let origin = ModelPoint(xMM: 0, yMM: 0)
    let join = ModelPoint(xMM: 4, yMM: 0)
    let end = ModelPoint(xMM: 4, yMM: 4)
    let first = CanvasEntity(
      id: "first", label: "", kind: .lineSegment, layerID: nil,
      geometry: .line(start: origin, end: join, centerLine: false))
    let second = CanvasEntity(
      id: "second", label: "", kind: .lineSegment, layerID: nil,
      geometry: .line(start: join, end: end, centerLine: false))
    let guide = CanvasEntity(
      id: "guide", label: "", kind: .stitchGuide, layerID: nil,
      geometry: .stitchGuide(
        [origin, .init(xMM: 4, yMM: 1), end],
        anchors: [
          .init(targetID: first.id, positionRatio: 0),
          .init(targetID: second.id, positionRatio: 0.25),
          .init(targetID: second.id, positionRatio: 1),
        ]))
    let along = try #require(StitchGuideSpacing(guide, in: [first, second]))
    #expect(along.measure == .alongSeam)
    #expect(along.minimumMM == 3)
    #expect(along.maximumMM == 5)

    let straight = try #require(StitchGuideSpacing(guide, in: [first]))
    #expect(straight.measure == .straight)
    #expect(straight.minimumMM == 3)
    #expect(abs(straight.maximumMM - sqrt(17.0)) < 1e-6)

    let circle = CanvasEntity(
      id: "circle", label: "", kind: .circle, layerID: nil,
      geometry: .circle(center: origin, radiusMM: 10))
    let pair = CanvasEntity(
      id: "pair", label: "", kind: .stitchGuide, layerID: nil,
      geometry: .stitchGuide(
        [.init(xMM: 10, yMM: 0), .init(xMM: 0, yMM: 10)],
        anchors: [
          .init(targetID: circle.id, positionRatio: 0),
          .init(targetID: circle.id, positionRatio: 0.25),
        ]))
    let shorter = try #require(StitchGuideSpacing(pair, in: [circle]))
    #expect(shorter.measure == .shorterSeam)
    #expect(abs(shorter.maximumMM - 5 * .pi) < 1e-6)
  }

  @Test("交差する縫い線では各穴が参照する区間に沿って間隔を測る")
  func stitchGuideSpacingUsesAnchorsAtAnIntersection() throws {
    let lowerLeft = ModelPoint(xMM: -10, yMM: -10)
    let upperRight = ModelPoint(xMM: 10, yMM: 10)
    let upperLeft = ModelPoint(xMM: -10, yMM: 10)
    let lowerRight = ModelPoint(xMM: 10, yMM: -10)
    let center = ModelPoint(xMM: 0, yMM: 0)
    let first = CanvasEntity(
      id: "first", label: "", kind: .lineSegment, layerID: nil,
      geometry: .line(start: lowerLeft, end: upperRight, centerLine: false))
    let middle = CanvasEntity(
      id: "middle", label: "", kind: .lineSegment, layerID: nil,
      geometry: .line(start: upperLeft, end: upperRight, centerLine: false))
    let last = CanvasEntity(
      id: "last", label: "", kind: .lineSegment, layerID: nil,
      geometry: .line(start: lowerRight, end: upperLeft, centerLine: false))
    let guide = CanvasEntity(
      id: "guide", label: "", kind: .stitchGuide, layerID: nil,
      geometry: .stitchGuide(
        [center, upperLeft, center, .init(xMM: 5, yMM: -5)],
        anchors: [
          .init(targetID: first.id, positionRatio: 0.5),
          .init(targetID: middle.id, positionRatio: 0),
          .init(targetID: last.id, positionRatio: 0.5),
          .init(targetID: last.id, positionRatio: 0.25),
        ]))
    let spacing = try #require(StitchGuideSpacing(guide, in: [first, middle, last]))
    #expect(spacing.measure == .alongSeam)
    #expect(abs(spacing.minimumMM - 5 * sqrt(2.0)) < 1e-6)
    #expect(abs(spacing.maximumMM - (20 + 10 * sqrt(2.0))) < 1e-6)
  }

  @Test("開いた縫い線のガイド点は線分と円弧の継ぎ目でピッチを引き継ぐ")
  func stitchGuidePathCarriesPitchAcrossSegments() throws {
    let line = LeatherCurve.line(.init(xMM: 0, yMM: 0), .init(xMM: 10, yMM: 0))
    let arc = LeatherCurve.circular(
      center: .init(xMM: 10, yMM: 5), radius: 5, start: -.pi / 2, sweep: .pi / 2)
    let path = try #require(StitchGuidePath([line, arc]))
    let result = try #require(path.stitches(from: 0, forward: true, pitch: 4))
    #expect(result.points.count == 5)
    let expected = arc.point(at: 2 / arc.length)
    #expect(CanvasInteractionFeature.distance(result.points[3], expected) < 1e-6)
  }

  @Test("線分と向きの逆な円弧から17 mmの縫い区間を作る")
  func selectedSeamReversesArcAndCarriesPitch() throws {
    let line = LeatherCurve.line(.init(xMM: 0, yMM: 0), .init(xMM: 10, yMM: 0))
    let radius = 7 / (Double.pi / 2)
    let arc = LeatherCurve.circular(
      center: .init(xMM: 10, yMM: radius), radius: radius, start: -.pi / 2, sweep: .pi / 2)
    let path = try #require(StitchGuidePath.connected([line, arc.reversed]))
    #expect(abs(path.length - 17) < 1e-7)
    let result = try #require(path.stitches(from: 0, to: 1, forward: true, pitch: 4))
    #expect(result.points.count == 5)
    #expect(CanvasInteractionFeature.distance(result.points[3], arc.point(at: 2 / 7)) < 1e-7)
    let branch = LeatherCurve.line(.init(xMM: 10, yMM: 0), .init(xMM: 15, yMM: 0))
    #expect(StitchGuidePath.connected([line, arc, branch]) == nil)
    #expect(
      StitchGuidePath.connected([
        line,
        .line(
          .init(xMM: 20, yMM: 0), .init(xMM: 25, yMM: 0)),
      ]) == nil)
  }

  @Test("直線同士の同数配置は両端を含み、個別に順序を反転できる")
  func matchedLineGuidesIncludeEndpoints() throws {
    let start = ModelPoint(xMM: 0, yMM: 0)
    for (length, spacing) in [(20.0, 5.0), (24.0, 6.0)] {
      let finish = ModelPoint(xMM: length, yMM: 0)
      let path = try #require(StitchGuidePath([.line(start, finish)]))
      let forward = try #require(
        path.matchedStitches(
          from: 0, to: 1, reversed: false, count: 5, halfPitch: false))
      let reverse = try #require(
        path.matchedStitches(
          from: 0, to: 1, reversed: true, count: 5, halfPitch: false))
      #expect(forward.spacing == spacing)
      #expect(forward.points.count == 5)
      #expect(forward.points.first == start)
      #expect(forward.points.last == finish)
      for (point, reversedPoint) in zip(forward.points, reverse.points.reversed()) {
        #expect(CanvasInteractionFeature.distance(point, reversedPoint) < 1e-7)
      }
    }
  }

  @Test("同じ作図ツールを再選択しても始点を保持し、キャンセルで消す")
  func reselectingPlacementToolKeepsDraftPoint() {
    let editor = makeEditor()
    let canvas = editor.actions.canvas
    let origin = ModelPoint(xMM: -20, yMM: -10)
    editor.workspacePreferences.setGridSnapEnabled(false)

    canvas.activateTool(.rectangle)
    canvas.handleCanvasPlacement(origin)
    canvas.activateTool(.rectangle)
    #expect(editor.canvasPresentation.draftStartPoint == origin)

    editor.actions.uiBindings.menu.cancelCurrentInteraction()
    #expect(editor.canvasPresentation.draftStartPoint == nil)
  }

  @Test("矩形の1点目の後にTabを押すと実寸入力に進む")
  func rectangleDimensionsCanBeEnteredAfterTab() throws {
    let editor = makeEditor()
    let canvas = editor.actions.canvas
    canvas.activateTool(.rectangle)
    canvas.handleCanvasPlacement(ModelPoint(xMM: 10, yMM: 20))

    let view = makeCanvas(editor)
    let tab = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false,
        keyCode: 48))
    view.keyDown(with: tab)
    #expect(editor.canvasPresentation.rectangleDimensionEntryDraft != nil)

    canvas.updateRectangleWidth("0")
    canvas.updateRectangleHeight("60")
    #expect(!canvas.commitRectangleDimensionEntry())
    #expect(editor.canvasPresentation.rectangleDimensionEntryDraft?.error != nil)
  }

  @Test("倍率が変わってもスナップマークと線分の始点は一致する", arguments: [0.5, 1.0, 2.0])
  func linePlacementUsesDisplayedSnapPoint(zoomScale: Double) throws {
    let editor = makeEditor()
    let endpoint = ModelPoint(xMM: 50, yMM: 30)
    editor.cadSession.setPreviewEntities([
      CanvasEntity(
        id: "line", label: "線分", kind: .lineSegment, layerID: nil,
        geometry: .line(
          start: ModelPoint(xMM: 0, yMM: 0), end: endpoint, centerLine: false))
    ])
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(true)
    editor.canvasPresentation.setViewport(zoomScale: zoomScale, panOffset: .zero)
    editor.actions.canvas.activateTool(.line)

    let view = makeCanvas(editor)
    let pageRect = view.pageRect(in: view.bounds)
    let endpointOnCanvas = view.canvasPoint(for: endpoint, in: pageRect)
    let point = view.convert(CGPoint(x: endpointOnCanvas.x + 3, y: endpointOnCanvas.y), to: nil)
    let click = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    view.mouseDown(with: click)

    #expect(view.interactionSnapshot().snapIndicatorPoint == endpoint)
    #expect(editor.canvasPresentation.draftStartPoint == endpoint)
  }

  @Test("中点と交点を区別し、グリッドや水平補正よりスナップ座標を優先する")
  func directionalPlacementKeepsGeometricSnap() throws {
    let editor = makeEditor()
    let midpoint = ModelPoint(xMM: 1, yMM: 3)
    let intersection = ModelPoint(xMM: 17, yMM: 3)
    editor.cadSession.setPreviewEntities([
      CanvasEntity(
        id: "horizontal", label: "線分", kind: .lineSegment, layerID: nil,
        geometry: .line(
          start: ModelPoint(xMM: -29, yMM: 3), end: ModelPoint(xMM: 31, yMM: 3),
          centerLine: false)),
      CanvasEntity(
        id: "vertical", label: "線分", kind: .lineSegment, layerID: nil,
        geometry: .line(
          start: ModelPoint(xMM: 17, yMM: -20), end: ModelPoint(xMM: 17, yMM: 16),
          centerLine: false)),
      CanvasEntity(
        id: "ends-before-intersection", label: "線分", kind: .lineSegment, layerID: nil,
        geometry: .line(
          start: ModelPoint(xMM: -16, yMM: -50), end: ModelPoint(xMM: -16, yMM: -20),
          centerLine: false)),
    ])
    editor.workspacePreferences.setGridSnapEnabled(true)
    editor.workspacePreferences.setPointSnapEnabled(true)
    editor.actions.canvas.activateTool(.line)

    let view = makeCanvas(editor)
    let pageRect = view.pageRect(in: view.bounds)
    let midpointOnCanvas = view.canvasPoint(for: midpoint, in: pageRect)
    let midpointClick = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: view.convert(midpointOnCanvas, to: nil),
        modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
        clickCount: 1, pressure: 1))
    view.mouseDown(with: midpointClick)
    #expect(view.interactionSnapshot().snapKind == .midpoint)
    #expect(editor.canvasPresentation.draftStartPoint == midpoint)

    editor.canvasPresentation.setDraftStartPoint(ModelPoint(xMM: -3, yMM: 2))
    let draftView = makeCanvas(editor)
    let intersectionOnCanvas = draftView.canvasPoint(for: intersection, in: pageRect)
    draftView.pointerMoved(
      to: intersectionOnCanvas, modifiers: CanvasPlacementModifiers(forceAxis: true), timestamp: nil
    )
    #expect(draftView.interactionSnapshot().snapKind == .intersection)
    #expect(editor.canvasPresentation.draftCurrentPoint == intersection)

    let extensionOnCanvas = view.canvasPoint(for: ModelPoint(xMM: -16, yMM: 3), in: pageRect)
    draftView.pointerMoved(
      to: extensionOnCanvas, modifiers: CanvasPlacementModifiers(), timestamp: nil)
    #expect(draftView.interactionSnapshot().snapKind != .intersection)

    draftView.pointerMoved(
      to: intersectionOnCanvas, modifiers: CanvasPlacementModifiers(suppressesSnap: true),
      timestamp: nil)
    #expect(draftView.interactionSnapshot().snapIndicatorPoint == nil)

    editor.actions.canvas.activateTool(.arc)
    editor.canvasPresentation.setDraftStartPoint(ModelPoint(xMM: -10, yMM: -11))
    let arcView = makeCanvas(editor)
    arcView.pointerMoved(
      to: midpointOnCanvas, modifiers: CanvasPlacementModifiers(), timestamp: nil)
    #expect(arcView.interactionSnapshot().snapKind == .midpoint)
    #expect(editor.canvasPresentation.draftCurrentPoint == midpoint)
    arcView.mouseDown(with: midpointClick)
    #expect(editor.canvasPresentation.draftArcStartPoint == midpoint)
  }

  @Test("キャンバスを離れるとポインタ座標を消す")
  func leavingCanvasClearsPointerLocation() {
    let editor = makeEditor()
    let view = makeCanvas(editor)
    editor.canvasPresentation.setCursor(
      modelPoint: ModelPoint(xMM: 12, yMM: 8), canvasPoint: CGPoint(x: 180, y: 140))

    view.pointerExited()

    #expect(editor.canvasPresentation.cursorModelPoint == nil)
    #expect(editor.canvasPresentation.cursorCanvasPoint == nil)
  }

  @Test("狭い画面で拘束ツールに切り替えると重ね表示のインスペクタを閉じる")
  func constraintToolDismissesOverlayInspector() {
    let editor = makeEditor()
    editor.workspaceLayout.setWindowLayoutMode(.compact)
    editor.workspaceLayout.setOverlayInspectorVisible(true)

    editor.actions.canvas.activateTool(.segmentLength)

    #expect(!editor.workspaceLayout.overlayInspectorVisible)
  }

  @Test("無効な丸穴の直径を拒否して最後に確定した値を保持する")
  func rejectedRoundHoleDiameterKeepsAcceptedValue() {
    let editor = makeEditor()
    #expect(editor.actions.document.setActiveRoundHoleDiameter(8))
    #expect(!editor.actions.document.setActiveRoundHoleDiameter(0))
    #expect(editor.canvasPresentation.activeRoundHoleDiameterMM == 8)
  }

  @Test("数値欄が確定を拒否した場合は終了を取り消す")
  func invalidFocusedFieldCancelsApplicationQuit() {
    let editor = makeEditor()
    let id = UUID()
    FocusedSyncedTextField.register(id: id, commit: { false })
    defer { FocusedSyncedTextField.unregister(id: id) }

    let lifecycle = DocumentLifecycleController()
    lifecycle.requestApplicationQuit = { editor.actions.document.requestApplicationQuit() }
    #expect(lifecycle.applicationShouldTerminate() == .terminateCancel)
    #expect(editor.documentPresentation.saveConfirmation == nil)
  }

  private func makeEditor() -> AppCoordinator {
    AppCoordinator(
      documentAdapter: DocumentSessionAdapter(backend: UnavailableDocumentBackend()),
      coreStatusProvider: { .unavailable("Unit test") })
  }

  private func makeCanvas(_ editor: AppCoordinator) -> LeatherCanvasView {
    let canvas = editor.actions.canvas
    return LeatherCanvasView(
      frame: CGRect(x: 0, y: 0, width: 800, height: 560),
      renderInput: canvas.canvasRenderInput,
      interactionInput: canvas.canvasInteractionInput,
      actionGroups: canvas.canvasActionGroups)
  }
}

private struct UnavailableDocumentBackend: DocumentSessionAdapterBackend {
  func createDocument() -> LeatherCoreResult<any LeatherDocumentSessionManaging> {
    .failure("Unit test")
  }

  func readDocument(from url: URL) -> LeatherCoreResult<any LeatherDocumentSessionManaging> {
    .failure("Unit test")
  }
}

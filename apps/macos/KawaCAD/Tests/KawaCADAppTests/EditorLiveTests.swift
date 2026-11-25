import AppKit
import PDFKit
import SwiftUI
import Testing

@testable import KawaCADApp

@Suite(.serialized)
@MainActor
struct EditorLiveTests {
  @Test("キャンバスで線分を作図し、選択して寸法を確定・取消・再適用できる")
  func drawAndConstrainALine() throws {
    let editor = makeEditor()
    let menu = editor.actions.uiBindings.menu
    let origin = ModelPoint(xMM: 0, yMM: 0)
    let end = ModelPoint(xMM: 40, yMM: 0)

    menu.activateTool(.line)
    try click(origin, in: editor)
    #expect(editor.actions.document.entities.isEmpty)
    menu.cancelCurrentInteraction()
    #expect(editor.actions.canvas.draftStartPoint == nil)
    #expect(!editor.cadSession.canUndo)

    try click(origin, in: editor)
    try click(end, in: editor)
    #expect(editor.actions.document.entities.count == 1)

    menu.activateTool(.select)
    try click(ModelPoint(xMM: 20, yMM: 0), in: editor)
    let line = try #require(editor.actions.document.entities.first)
    #expect(editor.canvasPresentation.selectedEntityID == line.id)

    menu.activateTool(.segmentLength)
    try click(ModelPoint(xMM: 20, yMM: 0), in: editor)
    let input = workspace(editor).constraintEntryHUDActions
    #expect(editor.canvasPresentation.pendingConstraintValueDraft != nil)
    input.updateValueText("0")
    input.commit()
    #expect(editor.actions.document.constraints.allSatisfy { $0.valueMM == nil })
    #expect(editor.canvasPresentation.pendingConstraintValueDraft != nil)

    input.updateValueText("55")
    input.commit()
    #expect(editor.actions.document.constraints.contains { $0.valueMM == 55 })
    menu.undo()
    #expect(editor.actions.document.constraints.allSatisfy { $0.valueMM != 55 })
    menu.redo()
    #expect(editor.actions.document.constraints.contains { $0.valueMM == 55 })
  }

  @Test("矩形は途中でキャンセルでき、確定すると1回のUndoで4辺が消える")
  func rectangleCommitsAsOneEdit() throws {
    let editor = makeEditor()
    let menu = editor.actions.uiBindings.menu
    let origin = ModelPoint(xMM: -20, yMM: -10)
    let corner = ModelPoint(xMM: 20, yMM: 10)
    menu.activateTool(.rectangle)
    try click(origin, in: editor)
    menu.cancelCurrentInteraction()
    #expect(editor.actions.document.entities.isEmpty)

    try click(origin, in: editor)
    try click(corner, in: editor)
    #expect(editor.actions.document.entities.count == 4)
    menu.undo()
    #expect(editor.actions.document.entities.isEmpty)
    menu.redo()
    #expect(editor.actions.document.entities.count == 4)
  }

  @Test("既存の.kawaを開いて別名保存でき、PDFの用紙はA4になる")
  func openLegacyDocumentAndExportActualSize() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("KawaCAD-Editor-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let source = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("tests/fixtures/generic-minimal.kawa")
    let saved = directory.appendingPathComponent("再保存.kawa")
    let pdf = directory.appendingPathComponent("出力.pdf")
    let editor = makeEditor(desktop: TestDesktop(openURL: source, saveURL: saved, pdfURL: pdf))
    editor.actions.uiBindings.menu.openProjectPanel()
    #expect(editor.cadSession.documentURL == source)
    let originalIDs = editor.actions.document.entities.map(\.id)
    #expect(!originalIDs.isEmpty)
    #expect(editor.actions.document.saveProjectAsPanel())

    editor.actions.document.openProject(at: saved)
    #expect(editor.actions.document.entities.map(\.id) == originalIDs)
    editor.actions.uiBindings.menu.exportPDFPanel()
    editor.actions.output.confirmOutputRequest(saveURL: pdf)

    let document = try #require(PDFDocument(url: pdf))
    let page = try #require(document.page(at: 0))
    let media = page.bounds(for: .mediaBox)
    #expect(abs(media.width - 210 * 72 / 25.4) < 1)
    #expect(abs(media.height - 297 * 72 / 25.4) < 1)
  }

  @Test("保存確認をキャンセルすると編集中のドキュメントへ戻れる")
  func cancellingSaveConfirmationPreservesChanges() throws {
    let editor = makeEditor()
    editor.actions.uiBindings.menu.activateTool(.point)
    try click(ModelPoint(xMM: 25, yMM: -15), in: editor)
    let id = try #require(editor.actions.document.entities.first?.id)

    editor.actions.uiBindings.menu.createNewProject()
    #expect(editor.documentPresentation.saveConfirmation != nil)
    workspace(editor).documentSaveConfirmationActions.cancel()

    #expect(editor.documentPresentation.saveConfirmation == nil)
    #expect(editor.actions.document.entities.map(\.id) == [id])
    #expect(editor.cadSession.isDocumentDirty)
  }

  @Test("型紙の外形を選び、インスペクタからパーツを作成できる")
  func createPartFromSelectedPattern() throws {
    let editor = makeEditor()
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.rectangle)
    try click(ModelPoint(xMM: -30, yMM: -15), in: editor)
    try click(ModelPoint(xMM: 30, yMM: 15), in: editor)
    menu.activateTool(.select)
    menu.selectAllEntities()
    editor.actions.inspector.setInspectorTab(.parts)
    let model = WorkspaceViewPropsFactory(
      actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation
    ).workspaceViewState.inspectorPanelModel
    #expect(model.inspectorTab == .parts)
    model.parts.actions.createPartFromSelection()
    let part = try #require(editor.actions.parts.parts.first)
    #expect(part.outlineEntityIDs.count == 4)
  }

  @Test("次回起動時の復旧候補から未保存の図面を開ける")
  func recoverUncommittedDocumentAfterRestart() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("KawaCAD-Recovery-Test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let configuration = DocumentRecoveryConfiguration(
      baseDirectoryURL: directory, saveDelay: 0, maxDirtyDelay: 0,
      retentionInterval: 3600, maxDocuments: 4)
    let original = AppCoordinator(documentRecoveryConfiguration: configuration)
    original.actions.uiBindings.menu.activateTool(.point)
    try click(ModelPoint(xMM: 10, yMM: 10), in: original)
    original.actions.recovery.handleApplicationWillResignActive()

    let next = AppCoordinator(documentRecoveryConfiguration: configuration)
    next.actions.recovery.handleApplicationLaunch()
    let candidate = try #require(next.recoverySnapshotState.chooser?.candidates.first)
    #expect(candidate.isRecoverable)
    workspace(next).recoveryChooserActions.recover(candidate)

    #expect(
      next.actions.document.entities.map(\.id) == original.actions.document.entities.map(\.id))
    #expect(next.recoverySnapshotState.chooser == nil)
    #expect(next.cadSession.isDocumentDirty)
    #expect(next.cadSession.documentURL == nil)
  }

  @Test("狭い画面で拘束ツールを選ぶと、インスペクタの背後にあった線分を指定できる")
  func compactInspectorReleasesCanvasForConstraintInput() throws {
    let editor = makeEditor()
    let originalVisibility = editor.workspacePreferences.inspectorPanelVisible
    editor.workspacePreferences.setInspectorPanelVisible(true)
    defer { editor.workspacePreferences.setInspectorPanelVisible(originalVisibility) }

    let menu = editor.actions.uiBindings.menu
    let target = ModelPoint(xMM: 65, yMM: 0)
    menu.activateTool(.line)
    editor.actions.canvas.handleCanvasPlacement(ModelPoint(xMM: 45, yMM: 0))
    editor.actions.canvas.handleCanvasPlacement(ModelPoint(xMM: 85, yMM: 0))
    menu.activateTool(.select)

    let bounds = CGRect(x: 0, y: 0, width: 1024, height: 740)
    let host = NSHostingView(rootView: MainWindowView().environmentObject(editor))
    host.frame = bounds
    let window = NSWindow(
      contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    func layout() {
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.04))
      host.layoutSubtreeIfNeeded()
    }
    layout()

    let canvas = try #require(findCanvas(in: host))
    let point = canvas.canvasPoint(for: target, in: canvas.pageRect(in: canvas.bounds))
    let inWindow = canvas.convert(point, to: nil)
    func hitView() -> NSView? {
      host.hitTest(host.superview?.convert(inWindow, from: nil) ?? inWindow)
    }
    func clickThroughWindow() throws {
      let receiver = try #require(hitView() as? LeatherCanvasView)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(
          NSEvent.mouseEvent(
            with: type, location: inWindow, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        if type == .leftMouseDown {
          receiver.mouseDown(with: event)
        } else {
          receiver.mouseUp(with: event)
        }
      }
    }

    try clickThroughWindow()
    layout()
    #expect(editor.workspaceLayout.overlayInspectorVisible)
    #expect(!(hitView() is LeatherCanvasView))
    menu.activateTool(.segmentLength)
    layout()
    #expect(!editor.workspaceLayout.overlayInspectorVisible)
    try clickThroughWindow()
    #expect(editor.canvasPresentation.pendingConstraintValueDraft != nil)
    let input = workspace(editor).constraintEntryHUDActions
    input.updateValueText("50")
    input.commit()
    #expect(editor.actions.document.constraints.contains { $0.valueMM == 50 })
  }

  @Test("直径の変更が拒否された後も確定済みの直径で丸穴を作図できる")
  func rejectedRoundHoleDiameterDoesNotBlockPlacement() throws {
    let editor = makeEditor()
    let actions = workspace(editor).toolPaletteActions
    #expect(actions.setActiveRoundHoleDiameter(8))
    #expect(!actions.setActiveRoundHoleDiameter(0))
    actions.activateTool(.roundHole)
    try click(ModelPoint(xMM: 10, yMM: 10), in: editor)
    let hole = try #require(editor.actions.document.roundHoles.first)
    let geometry = editor.actions.document.entities.first { $0.id == hole.entityID }?.geometry
    #expect(geometry == .circle(center: ModelPoint(xMM: 10, yMM: 10), radiusMM: 4))
  }

  private func makeEditor(desktop: TestDesktop = TestDesktop()) -> AppCoordinator {
    AppCoordinator(desktopEnvironment: desktop)
  }

  private func workspace(_ editor: AppCoordinator) -> WorkspaceViewActions {
    WorkspaceViewPropsFactory(
      actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation
    ).workspaceViewActions
  }

  private func click(_ target: ModelPoint, in editor: AppCoordinator) throws {
    let props = WorkspaceViewPropsFactory(
      actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation)
    let state = props.workspaceViewState
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 560)
    let hosted = NSHostingView(
      rootView: CADCanvas(
        renderInput: state.canvasRenderInput, interactionInput: state.canvasInteractionInput,
        actions: props.workspaceViewActions.canvasActionGroups))
    hosted.frame = bounds
    let window = NSWindow(
      contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = hosted
    defer { window.close() }
    hosted.layoutSubtreeIfNeeded()

    let canvas = try #require(findCanvas(in: hosted))
    let point = canvas.canvasPoint(for: target, in: canvas.pageRect(in: canvas.bounds))
    let inWindow = canvas.convert(point, to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(
        NSEvent.mouseEvent(
          with: type, location: inWindow, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
          pressure: 1))
      switch type {
      case .leftMouseDown: canvas.mouseDown(with: event)
      default: canvas.mouseUp(with: event)
      }
    }
  }

  private func findCanvas(in view: NSView) -> LeatherCanvasView? {
    if let canvas = view as? LeatherCanvasView { return canvas }
    return view.subviews.lazy.compactMap { self.findCanvas(in: $0) }.first
  }
}

private struct TestDesktop: DesktopEnvironmentAdapting {
  var openURL: URL?
  var saveURL: URL?
  var pdfURL: URL?
  let appVersion = "test"
  func promptForOpenProjectURL() -> URL? { openURL }
  func promptForSaveProjectURL(documentName: String) -> URL? { saveURL }
  func promptForSavePDFURL(documentName: String) -> URL? { pdfURL }
  func revealInFinder(_ url: URL) {}
}

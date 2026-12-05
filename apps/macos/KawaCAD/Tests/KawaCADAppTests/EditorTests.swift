import AppKit
import KawaCADOutput
import Testing

@testable import KawaCADApp

@Test("狭いウィンドウでは作図ツール列の幅を含めてインスペクタを重ねる")
func inspectorLayoutFollowsAvailableCanvasWidth() {
  let narrow = WindowLayoutPolicy(contentWidth: 1120, inspectorWidth: 500, toolPaletteVisible: true)
  let withoutPalette = WindowLayoutPolicy(
    contentWidth: 1120, inspectorWidth: 500, toolPaletteVisible: false)
  let wide = WindowLayoutPolicy(contentWidth: 1440, inspectorWidth: 500, toolPaletteVisible: true)

  #expect(narrow.mode == .compact)
  #expect(withoutPalette.mode == .wide)
  #expect(wide.mode == .wide)
  #expect(wide.inspectorWidth == 500)
}

@Test("スクロールのジェスチャーと慣性はパン、ホイールはズームになる")
func scrollWheelPolicySeparatesGesturePanFromMouseZoom() {
  let delta = CGSize(width: 1.5, height: 2.5)
  #expect(
    CanvasScrollWheelPolicy.action(delta: delta, wheelDelta: 1, phase: .changed, momentumPhase: [])
      == .pan(delta))
  #expect(
    CanvasScrollWheelPolicy.action(delta: delta, wheelDelta: 1, phase: [], momentumPhase: .changed)
      == .pan(delta))

  let horizontal = CGSize(width: 2, height: 0)
  #expect(
    CanvasScrollWheelPolicy.action(delta: horizontal, wheelDelta: 0, phase: [], momentumPhase: [])
      == .pan(horizontal))

  let up = CanvasScrollWheelPolicy.action(
    delta: CGSize(width: 0, height: 13), wheelDelta: 1, phase: [], momentumPhase: [])
  guard case .zoom(let zoomIn) = up else {
    Issue.record("1目盛りのホイールはズーム操作になる必要があります")
    return
  }
  #expect(abs(zoomIn - 0.12) < 1e-9)

  let down = CanvasScrollWheelPolicy.action(
    delta: CGSize(width: 0, height: -12), wheelDelta: -1, phase: [], momentumPhase: [])
  guard case .zoom(let zoomOut) = down else {
    Issue.record("下向きのホイールもズーム操作になる必要があります")
    return
  }
  #expect(abs((1 + zoomIn) * (1 + zoomOut) - 1) < 1e-9)

  let pixelOnly = CanvasScrollWheelPolicy.action(
    delta: CGSize(width: 0, height: 0.5), wheelDelta: 0, phase: [], momentumPhase: [])
  guard case .zoom(let pixelZoom) = pixelOnly else {
    Issue.record("ホイールの目盛りが取得できないときはスクロール量でズームします")
    return
  }
  #expect(pixelZoom > 0 && pixelZoom < zoomIn)
}

@Test("インラインの自由テキストは確定まで一時状態として保持する")
@MainActor
func inlineTextCommitsOnlyTheAcceptedDraft() throws {
  let controller = CanvasInlineTextEditorController()
  let text = ProjectFreeText(
    id: "note", content: "縫い代", positionMM: ModelPoint(xMM: 20, yMM: 10), fontSizeMM: 3)
  var committed: [ProjectFreeText] = []
  var handled: [String] = []
  let context = CanvasInlineTextEditorContext(
    freeTexts: [text], isOutputPreviewMode: false, requestedFreeTextID: text.id,
    editorFrame: { _ in CGRect(x: 150, y: 170, width: 200, height: 36) },
    fontSize: { _ in 13 },
    updateFreeText: {
      guard !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return false
      }
      committed.append($0)
      return true
    },
    requestHandled: { handled.append($0) })

  controller.sync(context: context)
  #expect(handled == [text.id])
  #expect(controller.draft?.frame.origin == CGPoint(x: 150, y: 170))

  controller.setText("変更途中")
  #expect(committed.isEmpty)
  controller.endEditing(commit: false)
  #expect(controller.draft == nil)
  #expect(committed.isEmpty)

  controller.beginEditing(text, context: context)
  controller.setText("  ")
  #expect(!controller.endEditing(commit: true))
  #expect(controller.draft?.text == "  ")
  #expect(controller.draft?.error != nil)
  #expect(committed.isEmpty)

  controller.setText("縫い代 4 mm")
  #expect(controller.draft?.error == nil)
  controller.endEditing(commit: true)
  #expect(committed == [text.withContent("縫い代 4 mm")])
}

@Test("保存や終了の前に編集中の注記を確定し、入力エラーなら処理を止める")
@MainActor
func documentActionCommitsActiveInlineTextBeforeContinuing() {
  let controller = CanvasInlineTextEditorController()
  let text = ProjectFreeText(
    id: "note", content: "旧文言", positionMM: ModelPoint(xMM: 10, yMM: 20), fontSizeMM: 4)
  var committed: [ProjectFreeText] = []
  let context = CanvasInlineTextEditorContext(
    freeTexts: [text], isOutputPreviewMode: false, requestedFreeTextID: text.id,
    editorFrame: { _ in .zero }, fontSize: { _ in 12 },
    updateFreeText: {
      guard !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return false
      }
      committed.append($0)
      return true
    }, requestHandled: { _ in })

  controller.beginEditing(text, context: context)
  controller.setText("新しい文言")
  #expect(CanvasInlineTextEditorController.commitActiveEditing())
  #expect(committed == [text.withContent("新しい文言")])
  #expect(controller.draft == nil)

  controller.beginEditing(text, context: context)
  controller.setText("  ")
  #expect(!CanvasInlineTextEditorController.commitActiveEditing())
  #expect(controller.draft?.error != nil)
  #expect(committed.count == 1)
}

@Test("グリッドの作業設定は新しいレイアウトのリセット後も保持する")
func resettingLayoutKeepsGridSpacing() throws {
  let name = "KawaCAD.EditorTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  WorkspacePreferencesAdapter.setGridSpacingMM(2.5, userDefaults: defaults)
  WorkspacePreferencesAdapter.setInspectorPanelVisible(false, userDefaults: defaults)
  WorkspacePreferencesAdapter.resetLayoutPreferences(userDefaults: defaults)

  #expect(WorkspacePreferencesAdapter.inspectorPanelVisible(userDefaults: defaults))
  #expect(WorkspacePreferencesAdapter.gridSpacingMM(userDefaults: defaults) == 2.5)
}

@Test("ファイルパネルの対象はKawaCADプロジェクトで、拡張子を補完する")
func documentPanelAcceptsKawaProjects() {
  #expect(
    ProjectFileDialogConfiguration.contentTypes.compactMap(\.preferredFilenameExtension)
      == ["kawa"])
  let path = URL(fileURLWithPath: "/tmp/型紙")
  #expect(ProjectFileDialogConfiguration.normalizedSaveURL(path).pathExtension == "kawa")
}

@Test("アクティブな数値欄は保存前に同期確定し、無効値は拒否する")
func syncedTextFieldCommitReturnsTheAcceptedValueSynchronously() {
  var field = SyncedTextFieldState(sourceValue: "10")
  var savedValue: Double?
  field.edit("67.25")
  #expect(
    field.commit { text in
      guard let value = Double(text) else {
        return .failure(.init(kind: .syntax, text: "invalid"))
      }
      savedValue = value
      return .success(canonicalValue: text)
    })
  #expect(savedValue == 67.25)
  #expect(field.sourceValue == "67.25")
  #expect(!field.hasUncommittedEdit)

  field.edit("nope")
  #expect(
    !field.commit { text in
      guard Double(text) != nil else {
        return .failure(.init(kind: .syntax, text: "invalid"))
      }
      Issue.record("invalid input unexpectedly reached persistence")
      return .success(canonicalValue: text)
    })
  #expect(field.sourceValue == "67.25")
  #expect(field.draftValue == "nope")
}

@Test("入力エラー時はアプリ終了を取消し、保存確認中だけ終了応答を保留する")
func applicationTerminationReplyDistinguishesCancelFromWaiting() {
  let invalid = DocumentLifecycleController()
  invalid.requestApplicationQuit = { .cancel }
  #expect(invalid.applicationShouldTerminate() == .terminateCancel)

  let awaitingConfirmation = DocumentLifecycleController()
  awaitingConfirmation.requestApplicationQuit = { .waitingForDecision }
  #expect(awaitingConfirmation.applicationShouldTerminate() == .terminateLater)
}

@Test("出力プレビューの全体表示範囲は描画と同じページ中心・寸法を使う")
func outputPreviewFitBoundsUsePageRectsCenteredOnTheGrid() throws {
  let page = OutputPage(
    widthMm: 210, heightMm: 297, gridColumn: 0, gridRow: 0, rotationDeg: 0,
    printableAreaMm: OutputPrintableAreaMm(leftMm: 0, rightMm: 0, topMm: 0, bottomMm: 0),
    graphics: [], texts: [], guide: nil)
  let bounds = try #require(CanvasLayout.outputPreviewModelBounds([page]))

  #expect(bounds.minX == -105)
  #expect(bounds.maxX == 105)
  #expect(bounds.minY == -148.5)
  #expect(bounds.maxY == 148.5)
}

@Test("フィレット由来の線分は元線分に戻して線分長計測の候補にする")
func inspectorMeasurementCandidateUsesRuntimeFilletNormalization() {
  let source = CanvasEntity(
    id: "source", label: "元線分", kind: .lineSegment, layerID: "layer",
    geometry: .line(
      start: ModelPoint(xMM: 0, yMM: 0), end: ModelPoint(xMM: 20, yMM: 0), centerLine: false))
  let trimmed = CanvasEntity(
    id: "trimmed", label: "フィレット線分", kind: .lineSegment, layerID: "layer",
    geometry: .line(
      start: ModelPoint(xMM: 1, yMM: 0), end: ModelPoint(xMM: 19, yMM: 0), centerLine: false),
    derivedElementID: "fillet", sourceEntityID: source.id)

  let preflight = InspectorSelectionToolPreflight(
    selection: [trimmed], entities: [source, trimmed], selectedDerivedElement: nil)
  #expect(preflight.targets(for: .measureSegmentLength)?.map(\.entityID) == [trimmed.id])
  #expect(preflight.targets(for: .segmentLength) == nil)

  let duplicateSource = InspectorSelectionToolPreflight(
    selection: [source, trimmed], entities: [source, trimmed], selectedDerivedElement: nil)
  #expect(duplicateSource.targets(for: .measureAngle) == nil)
}

import AppKit
import Testing

@testable import KawaCADApp

@Test("狭いウィンドウでは作図ツール列の幅を含めてインスペクタを重ねる")
func inspectorLayoutFollowsAvailableCanvasWidth() {
  let narrow = WindowLayoutPolicy(contentWidth: 1024, inspectorWidth: 500, toolPaletteVisible: true)
  let boundary = WindowLayoutPolicy(
    contentWidth: 1141, inspectorWidth: 500, toolPaletteVisible: true)
  let wide = WindowLayoutPolicy(contentWidth: 1440, inspectorWidth: 500, toolPaletteVisible: true)

  #expect(narrow.mode == .compact)
  #expect(narrow.inspectorWidth == 440)
  #expect(boundary.mode == .wide)
  #expect(boundary.inspectorWidth == 440)
  #expect(wide.mode == .wide)
  #expect(wide.inspectorWidth == 500)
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

@Test("グリッドの作業設定は新しいレイアウトのリセット後も保持する")
func resettingLayoutKeepsGridSpacing() throws {
  let name = "KawaCAD.EditorTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  defaults.set(false, forKey: "leather.layout.toolPaletteVisible")
  #expect(WorkspacePreferencesAdapter.toolPaletteVisible(userDefaults: defaults))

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

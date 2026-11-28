import SwiftUI

struct CanvasInlineTextEditorContext {
  let freeTexts: [ProjectFreeText]
  let isOutputPreviewMode: Bool
  let requestedFreeTextID: String?
  let editorFrame: (ProjectFreeText) -> CGRect
  let fontSize: (ProjectFreeText) -> CGFloat
  let updateFreeText: (ProjectFreeText) -> Bool
  let requestHandled: (String) -> Void
}

final class CanvasInlineTextEditorController: ObservableObject {
  nonisolated(unsafe) private(set) static weak var activeEditor: CanvasInlineTextEditorController?

  static func commitActiveEditing() -> Bool {
    activeEditor?.endEditing(commit: true) ?? true
  }

  struct Draft {
    let id: String
    var text: String
    var frame: CGRect
    let fontSize: CGFloat
    var error: String?
  }

  @Published private(set) var draft: Draft?
  var onEditingChanged: () -> Void = {}
  private var context: CanvasInlineTextEditorContext?

  var editingID: String? { draft?.id }
  var isEditing: Bool { draft != nil }

  func sync(context: CanvasInlineTextEditorContext) {
    self.context = context
    guard !context.isOutputPreviewMode,
      let requestedID = context.requestedFreeTextID,
      editingID != requestedID,
      let freeText = context.freeTexts.first(where: { $0.id == requestedID })
    else { return }

    beginEditing(freeText, context: context)
    context.requestHandled(requestedID)
  }

  func reconcile(context: CanvasInlineTextEditorContext) {
    self.context = context
    guard let editingID else { return }
    if !context.freeTexts.contains(where: { $0.id == editingID }) {
      endEditing(commit: false)
    } else if context.isOutputPreviewMode, draft?.error == nil {
      endEditing(commit: true)
    }
  }

  func beginEditing(_ freeText: ProjectFreeText, context: CanvasInlineTextEditorContext) {
    if editingID == freeText.id { return }
    guard endEditing(commit: true) else { return }
    self.context = context
    draft = Draft(
      id: freeText.id, text: freeText.content, frame: context.editorFrame(freeText),
      fontSize: context.fontSize(freeText))
    Self.activeEditor = self
    onEditingChanged()
  }

  func setText(_ text: String) {
    guard var draft, let context,
      let freeText = context.freeTexts.first(where: { $0.id == draft.id })
    else { return }
    draft.text = text
    draft.error = nil
    draft.frame = context.editorFrame(freeText.withContent(text))
    self.draft = draft
  }

  @discardableResult
  func endEditing(commit: Bool) -> Bool {
    guard var draft else { return true }
    if commit, let context,
      let freeText = context.freeTexts.first(where: { $0.id == draft.id }),
      draft.text != freeText.content,
      !context.updateFreeText(freeText.withContent(draft.text))
    {
      if draft.error == nil {
        draft.error = AppStrings.tr("field.error.invalid_value")
        self.draft = draft
      }
      return false
    }
    self.draft = nil
    if Self.activeEditor === self {
      Self.activeEditor = nil
    }
    onEditingChanged()
    return true
  }
}

struct CanvasInlineTextEditor: View {
  @ObservedObject var controller: CanvasInlineTextEditorController
  @FocusState private var isFocused: Bool
  @State private var selection: TextSelection?

  var body: some View {
    if let draft = controller.draft {
      TextEditor(
        text: Binding(get: { controller.draft?.text ?? "" }, set: controller.setText),
        selection: $selection
      )
      .font(.system(size: draft.fontSize))
      .textEditorStyle(.plain)
      .padding(3)
      .background(.background, in: .rect(cornerRadius: 5))
      .overlay {
        RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor)
      }
      .focused($isFocused)
      .task(id: draft.id) {
        isFocused = true
        selection = TextSelection(range: draft.text.startIndex..<draft.text.endIndex)
      }
      .onChange(of: isFocused) { _, focused in
        if !focused, !controller.endEditing(commit: true) { isFocused = true }
      }
      .onKeyPress(.escape) {
        controller.endEditing(commit: false)
        return .handled
      }
      .frame(width: draft.frame.width, height: draft.frame.height)
      .overlay(alignment: .bottomLeading) {
        if let error = draft.error {
          Text(error)
            .font(.callout)
            .foregroundStyle(LeatherColors.destructive)
            .padding(4)
            .background(.regularMaterial, in: .rect(cornerRadius: 4))
            .alignmentGuide(.bottom) { $0[.top] - 4 }
            .allowsHitTesting(false)
        }
      }
      .position(x: draft.frame.midX, y: draft.frame.midY)
    }
  }
}

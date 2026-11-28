import SwiftUI

struct RectangleDimensionEntry: View {
  enum Field: Hashable {
    case width
    case height
  }

  let draft: RectangleDimensionEntryDraft
  let actions: LeatherCanvasEditingActions
  @FocusState private var focusedField: Field?

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 6) {
        dimensionField(
          label: AppStrings.tr("canvas.rectangle_width"),
          text: draft.widthText,
          field: .width,
          update: actions.updateRectangleWidth
        ) {
          focusedField = .height
        }
        Text("×")
          .foregroundStyle(LeatherColors.secondaryInk)
        dimensionField(
          label: AppStrings.tr("canvas.rectangle_height"),
          text: draft.heightText,
          field: .height,
          update: actions.updateRectangleHeight,
          submit: { _ = actions.commitRectangleDimensionEntry() }
        )
        Text("mm")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(LeatherColors.secondaryInk)
      }

      if let error = draft.error {
        Text(error)
          .font(.system(size: 10))
          .foregroundStyle(LeatherColors.warning)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack {
        Text(AppStrings.tr("canvas.rectangle_dimension_shortcut"))
          .font(.system(size: 10))
          .foregroundStyle(LeatherColors.secondaryInk)
        Spacer(minLength: 4)
        Button(AppStrings.tr("common.cancel"), action: actions.cancelRectangleDimensionEntry)
          .buttonStyle(.plain)
        Button(AppStrings.tr("common.apply")) {
          _ = actions.commitRectangleDimensionEntry()
        }
        .buttonStyle(.plain)
        .foregroundStyle(LeatherColors.accent)
      }
    }
    .padding(9)
    .frame(width: 250)
    .canvasPanelGlass(in: .rect(cornerRadius: 10))
    .contentShape(Rectangle())
    .onAppear { focusedField = .width }
    .onKeyPress(.escape) {
      actions.cancelRectangleDimensionEntry()
      return .handled
    }
  }

  private func dimensionField(
    label: String,
    text: String,
    field: Field,
    update: @escaping (String) -> Void,
    submit: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 4) {
      Text(label)
        .font(.system(size: 10, weight: .medium))
        .fixedSize()
        .foregroundStyle(LeatherColors.secondaryInk)
      TextField(label, text: Binding(get: { text }, set: update))
        .textFieldStyle(.roundedBorder)
        .font(.system(size: 11, design: .monospaced))
        .frame(width: 62)
        .focused($focusedField, equals: field)
        .onSubmit(submit)
    }
  }
}

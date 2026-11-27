import SwiftUI

struct InspectorStylesTab: View {
  let appState: StyleInspectorModel

  var body: some View {
    InspectorSection(title: AppStrings.tr("inspector.shared_styles"), symbolName: "paintbrush") {
      if appState.data.shouldShowSharedStyleInspectorSearch {
        TextField(
          AppStrings.tr("inspector.search_placeholder"),
          text: Binding(
            get: { appState.data.inspectorSharedStyleSearchQuery },
            set: appState.actions.setInspectorSharedStyleSearchQuery
          )
        )
        .textFieldStyle(.roundedBorder)
        .leatherControlHeight()
      }

      if appState.data.filteredInspectorSharedStyles.isEmpty {
        Text(AppStrings.tr("inspector.no_shared_styles"))
          .font(.system(size: 12))
          .foregroundStyle(LeatherColors.secondaryInk)
      } else {
        ForEach(appState.data.filteredInspectorSharedStyles) { style in
          InspectorDisclosureRow(
            title: style.name,
            subtitle: style.linePattern.displayName,
            metadata: style.colorHex,
            isSelected: appState.data.inspectorSelectedSharedStyleID == style.id,
            onSelect: { appState.actions.setInspectorSelectedSharedStyleID(style.id) },
            accessory: AnyView(
              LinePatternPreview(
                pattern: style.linePattern,
                colorHex: style.colorHex,
                strokeWidth: max(1, min(4, CGFloat(style.strokeWidthMM) * 5))
              )
              .frame(width: 42, height: 12)
            )
          ) {
            StyleEditorRow(
              style: style,
              namePlaceholder: AppStrings.tr("inspector.shared_style_name_placeholder"),
              onChange: { appState.actions.updateSharedStyle($0) },
              accessoryButtons: EmptyView(),
              deleteButton: Button(action: { appState.actions.deleteSharedStyle(style) }) {
                Image(systemName: "trash")
                  .frame(
                    width: LeatherDesignMetrics.Control.height,
                    height: LeatherDesignMetrics.Control.height
                  )
              }
              .buttonStyle(.borderless)
              .foregroundStyle(LeatherColors.destructive)
            )
          }
        }
      }

      Button {
        appState.actions.addSharedStyle()
      } label: {
        Label(AppStrings.tr("inspector.add_shared_style"), systemImage: "plus")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.bordered)
      .font(.system(size: 12, weight: .semibold))
      .leatherControlHeight()
    }
  }
}

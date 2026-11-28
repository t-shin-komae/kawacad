import SwiftUI

struct OutputPreviewSummaryPanel: View {
  let state: OutputPreviewPanelState

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        InspectorSection(
          title: AppStrings.tr("inspector.output_preview"), symbolName: "doc.on.doc"
        ) {
          if let pageCount = state.pageCount {
            DetailRow(
              label: AppStrings.tr("inspector.output_page_count"), value: "\(pageCount)")

            if state.warnings.isEmpty {
              Label(
                AppStrings.tr("inspector.output_no_warnings"),
                systemImage: "checkmark.circle.fill"
              )
              .font(.system(size: 12))
              .foregroundStyle(Color.green)
            } else {
              VStack(alignment: .leading, spacing: 8) {
                Text(AppStrings.tr("inspector.output_warnings"))
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(LeatherColors.warning)
                ForEach(Array(state.warnings.enumerated()), id: \.offset) { _, warning in
                  Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(LeatherColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                }
              }
            }
          } else {
            Text(AppStrings.tr("status_item.output_preview_pending"))
              .font(.system(size: 12))
              .foregroundStyle(LeatherColors.secondaryInk)
          }
        }
      }
      .padding(16)
    }
  }
}

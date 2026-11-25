import AppKit
import SwiftUI

struct ToolPalette: View {
  struct ToolGroup: Equatable {
    let id: String
    let title: String
    let tools: [CanvasTool]
  }

  static let railWidth: CGFloat = 52
  private static let frequentTools: [CanvasTool] = [
    .select, .point, .line, .rectangle, .circle, .arc, .centerLine,
  ]

  let state: ToolPaletteState
  let actions: ToolPaletteActions
  var width: CGFloat = Self.railWidth
  @State private var showsSettings = false

  static let allToolGroups: [ToolGroup] = [
    ToolGroup(
      id: "drawing",
      title: AppStrings.tr("tool.group.drawing"),
      tools: [
        .select, .point, .line, .rectangle, .circle, .roundHole, .arc, .freeText, .stitchStartPoint,
        .centerLine,
      ]
    ),
    ToolGroup(
      id: "derived",
      title: AppStrings.tr("sidebar.group.derived"),
      tools: [.offset, .fillet]
    ),
    ToolGroup(
      id: "constraint",
      title: AppStrings.tr("tool.group.constraint"),
      tools: [
        .coincident, .horizontal, .vertical, .parallel, .perpendicular, .tangent, .equalLength,
        .angle, .symmetric, .pointOnLine, .fixed,
      ]
    ),
    ToolGroup(
      id: "dimension",
      title: AppStrings.tr("sidebar.group.dimension"),
      tools: [
        .distance, .horizontalDistance, .verticalDistance, .lineLineDistance, .segmentLength,
        .diameter, .radius,
      ]
    ),
    ToolGroup(
      id: "measurement",
      title: AppStrings.tr("tool.group.measurement"),
      tools: [
        .measureDistance, .measureSegmentLength, .measureAngle, .measureRadius, .measureDiameter,
        .measureArcSweepAngle,
      ]
    ),
  ]

  static var toolGroups: [(title: String, tools: [CanvasTool])] {
    allToolGroups.map { ($0.title, $0.tools) }
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 6) {
        ForEach(Self.frequentTools) { tool in
          toolButton(tool)
        }
        if !Self.frequentTools.contains(state.selectedTool) {
          toolButton(state.selectedTool)
        }

        Divider().padding(.vertical, 3)

        Menu {
          ForEach(Self.allToolGroups, id: \.id) { group in
            Menu(group.title) {
              ForEach(group.tools) { tool in
                Button(tool.displayName) { actions.activateTool(tool) }
              }
            }
          }
        } label: {
          Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help(AppStrings.tr("sidebar.tools"))
        .frame(width: 34, height: 32)

        Button {
          showsSettings.toggle()
        } label: {
          Image(systemName: "slider.horizontal.3")
            .frame(width: 32, height: 30)
        }
        .buttonStyle(.borderless)
        .help(AppStrings.tr("sidebar.tool_settings"))
        .popover(isPresented: $showsSettings, arrowEdge: .trailing) {
          toolSettings
        }
      }
      .padding(8)
    }
    .scrollIndicators(.never)
    .frame(width: width)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(.bar)
  }

  private func toolButton(_ tool: CanvasTool) -> some View {
    let selected = state.selectedTool == tool
    return Button {
      actions.activateTool(tool)
    } label: {
      ToolIcon(tool: tool, size: 18, color: .primary)
        .frame(width: 34, height: 32)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 8))
        .overlay {
          if selected {
            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor)
          }
        }
    }
    .buttonStyle(.borderless)
    .help(tool.displayName)
    .accessibilityLabel(tool.displayName)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var toolSettings: some View {
    Form {
      Section(AppStrings.tr("sidebar.pattern_line_style")) {
        Picker(
          AppStrings.tr("sidebar.pattern_line_style"),
          selection: Binding(
            get: { state.activePatternLineStyleID }, set: actions.setActivePatternLineStyle)
        ) {
          ForEach(state.sharedStyles) { style in
            Text(style.name).tag(style.id)
          }
        }
        .disabled(state.sharedStyles.isEmpty)
        Button(
          AppStrings.tr("sidebar.pattern_line_style_apply"),
          action: actions.applyActivePatternLineStyleToSelection
        )
        .disabled(state.selectedEntityCount == 0 || state.sharedStyles.isEmpty)
      }

      Section(AppStrings.tr("sidebar.round_hole")) {
        Picker(
          AppStrings.tr("sidebar.round_hole_kind"),
          selection: Binding(
            get: { state.activeRoundHoleKind }, set: actions.setActiveRoundHoleKind)
        ) {
          ForEach(ProjectRoundHoleKind.allCases, id: \.self) { kind in
            Text(kind.displayName).tag(kind)
          }
        }
        SyncedTextField(
          placeholder: AppStrings.tr("sidebar.round_hole_diameter_mm"),
          sourceValue: CommonFieldParsers.displayString(
            for: state.activeRoundHoleDiameterMM,
            maximumFractionDigits: 2
          ),
          onCommitResult: { text in
            switch CommonFieldValidators.positiveNumber(text, maximumFractionDigits: 2) {
            case .success(let canonicalValue):
              let value = CommonFieldParsers.decimalValue(canonicalValue ?? text)
              guard case .success(let parsed) = value,
                actions.setActiveRoundHoleDiameter(parsed)
              else {
                return .failure(
                  .init(kind: .domain, text: AppStrings.tr("field.error.positive_required")))
              }
              return .success(canonicalValue: canonicalValue)
            case .failure(let message):
              return .failure(message)
            }
          },
          font: .system(size: 12, weight: .medium),
          onValidate: CommonFieldValidators.optionalDecimalSyntax,
          onDraftValueChange: { text in
            switch CommonFieldParsers.decimalValue(text) {
            case .success(let value):
              actions.setActiveRoundHoleDiameterInputValid(value > 0)
            case .failure:
              actions.setActiveRoundHoleDiameterInputValid(false)
            }
          }
        )
      }
    }
    .formStyle(.grouped)
    .frame(width: 300)
    .fixedSize(horizontal: false, vertical: true)
  }
}

struct SelectionTools: View {
  let document: LeatherCanvasDocumentDisplay
  let selection: LeatherCanvasSelectionDisplay
  let selectedTool: CanvasTool
  let activate: (CanvasTool) -> Void

  private var availableTools: [CanvasTool] {
    let selectedEntities = document.entities.filter { selection.selectedEntityIDs.contains($0.id) }
    return CanvasTool.allCases.filter { tool in
      guard tool.isConstraintTool || tool.isMeasurementTool else { return false }
      return selectedEntities.contains { entity in
        let targets = [entity.entitySelectionTarget] + entity.pointSelectionTargets.map(\.target)
        return targets.contains {
          tool.acceptsSelectionTarget($0, entity: entity, pendingTargetCount: 0)
        }
      }
    }
  }

  var body: some View {
    let tools = availableTools
    if !tools.isEmpty {
      HStack {
        toolMenu(AppStrings.tr("tool.group.constraint"), tools: tools.filter(\.isConstraintTool))
        toolMenu(AppStrings.tr("tool.group.measurement"), tools: tools.filter(\.isMeasurementTool))
      }
      .padding(8)
      Divider()
    }
  }

  @ViewBuilder
  private func toolMenu(_ title: String, tools: [CanvasTool]) -> some View {
    if !tools.isEmpty {
      Menu(title) {
        ForEach(tools) { tool in
          Button {
            activate(tool)
          } label: {
            if selectedTool == tool {
              Label(tool.displayName, systemImage: "checkmark")
            } else {
              Text(tool.displayName)
            }
          }
        }
      }
    }
  }
}

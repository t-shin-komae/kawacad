import AppKit
import SwiftUI

struct ToolPalette: View {
  struct ToolGroup: Equatable {
    let id: String
    let title: String
    let tools: [CanvasTool]
  }

  static let railWidth: CGFloat = 180
  private static let primaryDrawingTools: [CanvasTool] = [
    .point, .line, .rectangle, .circle, .roundHole, .arc, .bezier, .ellipse,
  ]

  let state: ToolPaletteState
  let actions: ToolPaletteActions
  var width: CGFloat = Self.railWidth
  @State private var expandedGroupID: String?

  static let allToolGroups: [ToolGroup] = [
    ToolGroup(
      id: "regular-polygon",
      title: AppStrings.tr("tool.regular_polygon"),
      tools: [.regularPentagon, .regularHexagon, .regularOctagon]
    ),
    ToolGroup(
      id: "derived",
      title: AppStrings.tr("sidebar.group.derived"),
      tools: [.offset, .fillet, .mirrorCopy, .trimLine, .extendLine, .pointOnCirclePlacement]
    ),
    ToolGroup(
      id: "constraint",
      title: AppStrings.tr("tool.group.constraint"),
      tools: [
        .coincident, .concentric, .horizontal, .vertical, .parallel, .perpendicular, .tangent,
        .equalLength,
        .angle, .symmetric, .pointOnLine, .midpoint, .pointOnCircle, .fixed,
      ]
    ),
    ToolGroup(
      id: "dimension",
      title: AppStrings.tr("sidebar.group.dimension"),
      tools: [
        .distance, .horizontalDistance, .verticalDistance, .lineLineDistance, .segmentLength,
        .diameter, .radius, .ellipseFirstAxis, .ellipseSecondAxis, .ellipseAngle,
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
    ToolGroup(
      id: "additional-drawing",
      title: AppStrings.tr("sidebar.group.additional_drawing"),
      tools: [
        .freeText, .stitchStartPoint, .centerLine, .horizontalCenterLine, .verticalCenterLine,
      ]
    ),
  ]

  static var toolGroups: [(title: String, tools: [CanvasTool])] {
    allToolGroups.map { ($0.title, $0.tools) }
  }

  var body: some View {
    Group {
      if state.viewMode == .outputPreview {
        VStack(alignment: .leading, spacing: 10) {
          Label(AppStrings.tr("view_mode.output_preview"), systemImage: "doc.on.doc")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
        .padding(12)
      } else {
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 3) {
            toolButton(.select)
            Divider().padding(.vertical, 3)
            Text(AppStrings.tr("tool.group.drawing"))
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 8)
            ForEach(Self.primaryDrawingTools) { tool in
              toolButton(tool)
            }
            if state.selectedTool == .roundHole {
              roundHoleSettings.padding(.top, 5)
            }
            styleSettings.padding(.top, 5)
          }
          .padding(8)

          Divider()

          ScrollView {
            VStack(alignment: .leading, spacing: 1) {
              ForEach(Self.allToolGroups, id: \.id) { group in
                VStack(alignment: .leading, spacing: 3) {
                  Button {
                    expandedGroupID = expandedGroupID == group.id ? nil : group.id
                  } label: {
                    HStack(spacing: 7) {
                      Image(
                        systemName: expandedGroupID == group.id
                          ? "chevron.down" : "chevron.right"
                      )
                      .font(.system(size: 9, weight: .semibold))
                      .frame(width: 10)
                      Text(group.title)
                        .font(.system(size: 11, weight: .semibold))
                      Spacer(minLength: 0)
                      if group.tools.contains(state.selectedTool) {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                      }
                    }
                    .foregroundStyle(
                      group.tools.contains(state.selectedTool) ? Color.accentColor : .primary
                    )
                    .padding(.horizontal, 8)
                    .frame(height: 27)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .accessibilityAddTraits(
                    group.tools.contains(state.selectedTool) ? .isSelected : [])

                  if expandedGroupID == group.id {
                    VStack(spacing: 3) {
                      ForEach(group.tools) { tool in
                        toolButton(tool)
                      }
                    }
                    .padding(.leading, 16)
                  }
                }
              }
            }
            .padding(8)
          }
          .scrollIndicators(.visible)
        }
      }
    }
    .frame(width: width)
    .frame(maxHeight: .infinity, alignment: .top)
    .glassEffect(.regular, in: .rect(cornerRadius: 12))
    .onAppear(perform: expandGroupForSelectedTool)
    .onChange(of: state.selectedTool) { _, _ in expandGroupForSelectedTool() }
  }

  private func expandGroupForSelectedTool() {
    expandedGroupID = Self.allToolGroups.first(where: { $0.tools.contains(state.selectedTool) })?.id
  }

  private func toolButton(_ tool: CanvasTool) -> some View {
    let selected = state.selectedTool == tool
    return Button {
      actions.activateTool(tool)
    } label: {
      HStack(spacing: 9) {
        ToolIcon(
          tool: tool, size: LeatherDesignMetrics.Icon.palette,
          color: selected ? .accentColor : .primary)
        Text(tool.displayName)
          .font(.system(size: 13, weight: selected ? .semibold : .regular))
          .lineLimit(1)
          .minimumScaleFactor(0.85)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8)
      .frame(height: 30)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 7))
      .overlay {
        if selected {
          RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor)
        }
      }
    }
    .buttonStyle(.borderless)
    .accessibilityLabel(tool.displayName)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var roundHoleSettings: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(AppStrings.tr("sidebar.next_round_hole"))
        .font(.system(size: 11, weight: .semibold))
      Text(AppStrings.tr("sidebar.round_hole_kind"))
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
      Menu {
        ForEach(ProjectRoundHoleKind.allCases, id: \.self) { kind in
          Button(kind.displayName) { actions.setActiveRoundHoleKind(kind) }
        }
      } label: {
        valueMenuLabel(state.activeRoundHoleKind.displayName)
      }
      HStack(spacing: 5) {
        Text(AppStrings.tr("sidebar.diameter"))
          .font(.system(size: 11))
        SyncedTextField(
          placeholder: "",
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
          font: .system(size: 11, weight: .medium),
          onValidate: CommonFieldValidators.optionalDecimalSyntax
        )
        .frame(maxWidth: .infinity)
        Text("mm")
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
      }
    }
    .padding(8)
    .background(Color.primary.opacity(0.035), in: .rect(cornerRadius: 8))
  }

  private var styleSettings: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(AppStrings.tr("sidebar.pattern_line_style"))
        .font(.system(size: 11, weight: .semibold))
      Menu {
        ForEach(state.sharedStyles) { style in
          Button(style.name) { actions.setActivePatternLineStyle(style.id) }
        }
      } label: {
        valueMenuLabel(activeStyleName)
      }
      .disabled(state.sharedStyles.isEmpty)
      Button(
        AppStrings.tr("sidebar.pattern_line_style_apply"),
        action: actions.applyActivePatternLineStyleToSelection
      )
      .font(.system(size: 11))
      .disabled(state.selectedEntityCount == 0 || state.sharedStyles.isEmpty)
    }
    .padding(8)
  }

  private var activeStyleName: String {
    state.sharedStyles.first(where: { $0.id == state.activePatternLineStyleID })?.name
      ?? state.sharedStyles.first?.name
      ?? AppStrings.tr("inspector.shared_style_none")
  }

  private func valueMenuLabel(_ value: String) -> some View {
    HStack(spacing: 6) {
      Text(value)
        .font(.system(size: 11, weight: .medium))
        .lineLimit(2)
        .minimumScaleFactor(0.9)
        .frame(maxWidth: .infinity, alignment: .leading)
      Image(systemName: "chevron.up.chevron.down")
        .font(.system(size: 9, weight: .medium))
        .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 5)
    .frame(maxWidth: .infinity, minHeight: 28)
    .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 5))
  }
}

struct SelectionTools: View {
  let document: LeatherCanvasDocumentDisplay
  let selection: LeatherCanvasSelectionDisplay
  let selectedTool: CanvasTool
  let activate: (CanvasTool) -> Void

  private var availableTools: [CanvasTool] {
    let selectedEntities = document.entities.filter { selection.selectedEntityIDs.contains($0.id) }
    let selectedDerivedElement = WorkspaceViewStateFactory.selectedDerivedElement(
      selectedEntities: selectedEntities, derivedElements: document.derivedElements)
    return CanvasTool.allCases.filter { tool in
      guard tool.isConstraintTool || tool.isMeasurementTool else { return false }
      return selectedEntities.contains { entity in
        let targets = [entity.entitySelectionTarget] + entity.pointSelectionTargets.map(\.target)
        return targets.contains {
          if tool.isMeasurementTool {
            return ConstraintTargetPreflight.acceptsMeasurementTarget(
              $0, entity: entity, entities: document.entities, tool: tool)
          }
          return ConstraintTargetPreflight.acceptsTarget(
            $0, tool: tool, entity: entity, pendingTargetCount: 0,
            selectedDerivedElement: selectedDerivedElement)
        }
      }
    }
  }

  var body: some View {
    let tools = availableTools
    if !tools.isEmpty {
      VStack(spacing: 6) {
        HStack {
          toolMenu(
            AppStrings.tr("sidebar.group.derived"),
            tools: tools.filter { $0 == .offset || $0 == .fillet })
          toolMenu(AppStrings.tr("sidebar.group.dimension"), tools: tools.filter(\.isDimensionTool))
        }
        HStack {
          toolMenu(
            AppStrings.tr("tool.group.constraint"),
            tools: tools.filter {
              $0.isConstraintTool && !$0.isDimensionTool && $0 != .offset && $0 != .fillet
            })
          toolMenu(
            AppStrings.tr("tool.group.measurement"), tools: tools.filter(\.isMeasurementTool))
        }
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

struct InspectorSelectionToolPreflight {
  private let selection: [CanvasEntity]
  private let selectionTargets: [CanvasSelectionTarget]
  private let measurementTargets: [(target: CanvasSelectionTarget, entity: CanvasEntity)]
  private let selectedDerivedElement: ProjectDerivedElement?

  init(
    selection: [CanvasEntity],
    entities: [CanvasEntity],
    selectedDerivedElement: ProjectDerivedElement?
  ) {
    let targets = selection.map(\.entitySelectionTarget)
    self.selection = selection
    self.selectionTargets = targets
    self.measurementTargets = zip(targets, selection).map { target, entity in
      ConstraintTargetPreflight.measurementSelection(
        target: target, entity: entity, entities: entities)
    }
    self.selectedDerivedElement = selectedDerivedElement
  }

  func targets(for tool: CanvasTool) -> [CanvasSelectionTarget]? {
    switch tool {
    case .horizontal, .vertical:
      guard selectionTargets.count == 1, selectionTargets[0].isLineTarget else { return nil }
    case .fixed, .offset, .measureSegmentLength, .measureRadius, .measureDiameter,
      .measureArcSweepAngle:
      guard selectionTargets.count == 1 else { return nil }
    case _ where tool.isDimensionTool && tool.requiredTargetCount == 1:
      guard selectionTargets.count == 1 else { return nil }
    case .parallel, .perpendicular, .equalLength, .concentric, .lineLineDistance, .measureAngle:
      guard selectionTargets.count == 2 else { return nil }
    case .fillet:
      guard selectionTargets.count >= 2,
        selectionTargets.allSatisfy(ConstraintTargetPreflight.supportsFilletTarget)
      else { return nil }
      return selectionTargets
    default:
      return nil
    }

    if tool.isMeasurementTool {
      guard Set(measurementTargets.map { $0.target.entityID }).count == selectionTargets.count,
        measurementTargets.allSatisfy({
          ConstraintTargetPreflight.acceptsMeasurementTarget(
            $0.target, entity: $0.entity, tool: tool)
        })
      else { return nil }
    } else {
      guard
        zip(selectionTargets, selection).allSatisfy({ target, entity in
          ConstraintTargetPreflight.acceptsTarget(
            target, tool: tool, entity: entity, pendingTargetCount: 0,
            selectedDerivedElement: selectedDerivedElement)
        })
      else { return nil }
    }
    return selectionTargets
  }
}

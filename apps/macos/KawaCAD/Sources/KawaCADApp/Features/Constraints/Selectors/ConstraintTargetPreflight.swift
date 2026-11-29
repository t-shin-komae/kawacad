struct ConstraintTargetPreflight {
  static func measurementSelection(
    target: CanvasSelectionTarget,
    entity: CanvasEntity,
    entities: [CanvasEntity]
  ) -> (target: CanvasSelectionTarget, entity: CanvasEntity) {
    guard target.isLineTarget,
      let sourceID = entity.sourceEntityID,
      let sourceEntity = entities.first(where: { $0.id == sourceID })
    else {
      return (target, entity)
    }
    return (
      CanvasSelectionTarget(
        entityID: sourceEntity.id,
        entityLabel: sourceEntity.label,
        entityKind: sourceEntity.kind,
        controlPoint: nil,
        point: target.point
      ),
      sourceEntity
    )
  }

  static func acceptsMeasurementTarget(
    _ target: CanvasSelectionTarget,
    entity: CanvasEntity,
    entities: [CanvasEntity],
    tool: CanvasTool
  ) -> Bool {
    let normalized = measurementSelection(target: target, entity: entity, entities: entities)
    return normalized.entity.derivedElementID == nil
      && tool.acceptsSelectionTarget(
        normalized.target, entity: normalized.entity, pendingTargetCount: 0)
  }

  static func acceptsTarget(
    _ target: CanvasSelectionTarget,
    tool: CanvasTool,
    entity: CanvasEntity,
    pendingTargetCount: Int,
    selectedDerivedElement: ProjectDerivedElement?
  ) -> Bool {
    tool.acceptsSelectionTarget(target, entity: entity, pendingTargetCount: pendingTargetCount)
      && (entity.derivedElementID == nil
        || allowsDerivedTarget(
          tool: tool, entity: entity, selectedDerivedElement: selectedDerivedElement))
  }

  static func supportsOffsetTarget(_ target: CanvasSelectionTarget) -> Bool {
    target.isLineTarget
      || target.entityKind == .circle
      || target.entityKind == .arc
      || target.entityKind == .cubicBezier
      || target.entityKind == .centerLine
  }

  static func supportsFilletTarget(_ target: CanvasSelectionTarget) -> Bool {
    target.isLineTarget || target.entityKind == .arc
  }

  static func pointTarget(
    from target: CanvasSelectionTarget,
    fallbackEntity entity: CanvasEntity
  ) -> CanvasSelectionTarget? {
    _ = entity
    return target
  }

  static func pointOrLineTarget(
    from target: CanvasSelectionTarget,
    fallbackEntity entity: CanvasEntity
  ) -> CanvasSelectionTarget? {
    pointTarget(from: target, fallbackEntity: entity)
  }

  static func allowsDerivedTarget(
    tool: CanvasTool,
    entity: CanvasEntity,
    selectedDerivedElement: ProjectDerivedElement?
  ) -> Bool {
    tool.targetSelectionSpec.derivedTargetPolicy == .allow
      || allowsFilletRadiusEdit(
        tool: tool,
        entity: entity,
        selectedDerivedElement: selectedDerivedElement
      )
  }

  static func shouldEditSelectedFilletRadius(
    tool: CanvasTool,
    entity: CanvasEntity,
    selectedDerivedElement: ProjectDerivedElement?
  ) -> Bool {
    allowsFilletRadiusEdit(
      tool: tool,
      entity: entity,
      selectedDerivedElement: selectedDerivedElement
    )
  }

  private static func allowsFilletRadiusEdit(
    tool: CanvasTool,
    entity: CanvasEntity,
    selectedDerivedElement: ProjectDerivedElement?
  ) -> Bool {
    guard tool == .radius,
      selectedDerivedElement?.kind == .fillet,
      case .arc = entity.geometry
    else {
      return false
    }
    return true
  }
}

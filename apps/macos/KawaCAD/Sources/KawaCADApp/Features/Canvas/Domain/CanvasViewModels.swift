import AppKit
import Foundation

struct CanvasPlacementModifiers: Hashable {
  var forceAxis: Bool = false
  var suppressesSnap: Bool = false
  var duplicatesOnDrag: Bool = false
  var keepsGeometricSnapPosition: Bool = false
  var pointSnapTarget: CanvasSelectionTarget?
  var leatherHitToleranceMM: Double = 2

  init(forceAxis: Bool = false, suppressesSnap: Bool = false, duplicatesOnDrag: Bool = false) {
    self.forceAxis = forceAxis
    self.suppressesSnap = suppressesSnap
    self.duplicatesOnDrag = duplicatesOnDrag
  }

  init(event: NSEvent) {
    self.init(flags: event.modifierFlags)
  }

  init(flags: NSEvent.ModifierFlags) {
    self.forceAxis = flags.contains(.shift)
    self.suppressesSnap = flags.contains(.control)
    self.duplicatesOnDrag = flags.contains(.option)
  }
}

struct ArcPlacementResult: Hashable {
  let point: ModelPoint
  let sweepAngleRad: Double
}

enum LinePlacementOrientation: Hashable {
  case horizontal
  case vertical

  var constraintKind: String {
    switch self {
    case .horizontal: return "horizontal"
    case .vertical: return "vertical"
    }
  }

  var displayName: String {
    switch self {
    case .horizontal: return AppStrings.tr("line_orientation.horizontal")
    case .vertical: return AppStrings.tr("line_orientation.vertical")
    }
  }
}

struct LinePlacementEnd: Hashable {
  let point: ModelPoint
  let target: CanvasSelectionTarget?
  let orientation: LinePlacementOrientation?
}

enum CanvasControlPoint: Hashable {
  case start
  case end
  case center
  case radius
  case arcStart
  case arcEnd
  case startHandle
  case endHandle

  var displayName: String {
    switch self {
    case .start: return AppStrings.tr("control_point.start")
    case .end: return AppStrings.tr("control_point.end")
    case .center: return AppStrings.tr("control_point.center")
    case .radius: return AppStrings.tr("control_point.radius")
    case .arcStart: return AppStrings.tr("control_point.arc_start")
    case .arcEnd: return AppStrings.tr("control_point.arc_end")
    case .startHandle: return AppStrings.tr("control_point.start_handle")
    case .endHandle: return AppStrings.tr("control_point.end_handle")
    }
  }

  var jsonObject: Any {
    switch self {
    case .start: return "start"
    case .end: return "end"
    case .center: return "center"
    case .radius: return "radius"
    case .arcStart: return "start"
    case .arcEnd: return "end"
    case .startHandle: return "startHandle"
    case .endHandle: return "endHandle"
    }
  }

  var isConstraintCompatible: Bool {
    switch self {
    case .start, .end, .center, .arcStart, .arcEnd:
      return true
    case .radius, .startHandle, .endHandle:
      return false
    }
  }
}

struct CanvasSelectionTarget: Hashable {
  let entityID: String
  let entityLabel: String
  let entityKind: EntityKind
  let controlPoint: CanvasControlPoint?
  let point: ModelPoint?

  var displayName: String {
    guard let controlPoint else {
      return entityLabel
    }
    return "\(entityLabel) \(controlPoint.displayName)"
  }

  var isPointTarget: Bool {
    guard point != nil else {
      return false
    }
    if let controlPoint {
      return controlPoint.isConstraintCompatible
    }
    return entityKind == .point
  }

  var isLineTarget: Bool {
    controlPoint == nil && (entityKind == .lineSegment || entityKind == .centerLine)
  }

  var isLineEndpointTarget: Bool {
    (entityKind == .lineSegment || entityKind == .centerLine)
      && (controlPoint == .start || controlPoint == .end)
  }

  var isArcEndpointTarget: Bool {
    entityKind == .arc
      && (controlPoint == .arcStart || controlPoint == .arcEnd)
  }

  var constraintJSON: [String: Any] {
    wireTarget.jsonObject
  }

  var wireTarget: CoreConstraintTarget {
    guard let controlPoint else {
      return .entity(entityID)
    }
    return .controlPoint(entityID: entityID, point: controlPoint.wirePoint)
  }
}

struct CanvasStitchGuideAnchor: Hashable {
  let targetID: String
  var resolvedIndex: Int? = nil
  let positionRatio: Double
}

enum CanvasGeometry: Hashable {
  case point(ModelPoint)
  case stitchGuide([ModelPoint], anchors: [CanvasStitchGuideAnchor?])
  case line(start: ModelPoint, end: ModelPoint, centerLine: Bool)
  case circle(center: ModelPoint, radiusMM: Double)
  case arc(center: ModelPoint, radiusMM: Double, startAngleRad: Double, sweepAngleRad: Double)
  case ellipse(CanvasEllipse)
  case cubicBezier(CanvasBezier)
  case unsupported

  func translatedBy(dxMM: Double, dyMM: Double) -> CanvasGeometry {
    switch self {
    case .point(let point): return .point(point.translatedBy(dxMM: dxMM, dyMM: dyMM))
    case .stitchGuide(let points, let anchors):
      return .stitchGuide(
        points.map { $0.translatedBy(dxMM: dxMM, dyMM: dyMM) }, anchors: anchors)
    case .line(let start, let end, let centerLine):
      return .line(
        start: start.translatedBy(dxMM: dxMM, dyMM: dyMM),
        end: end.translatedBy(dxMM: dxMM, dyMM: dyMM), centerLine: centerLine)
    case .circle(let center, let radiusMM):
      return .circle(center: center.translatedBy(dxMM: dxMM, dyMM: dyMM), radiusMM: radiusMM)
    case .arc(let center, let radiusMM, let startAngleRad, let sweepAngleRad):
      return .arc(
        center: center.translatedBy(dxMM: dxMM, dyMM: dyMM), radiusMM: radiusMM,
        startAngleRad: startAngleRad, sweepAngleRad: sweepAngleRad)
    case .ellipse(var ellipse):
      ellipse.center = ellipse.center.translatedBy(dxMM: dxMM, dyMM: dyMM)
      return .ellipse(ellipse)
    case .cubicBezier(let curve):
      return .cubicBezier(curve.mapPoints { $0.translatedBy(dxMM: dxMM, dyMM: dyMM) })
    case .unsupported: return self
    }
  }

  var controlPointLabels: [String] {
    switch self {
    case .point:
      return [AppStrings.tr("geometry.control_point.point")]
    case .line:
      return [
        AppStrings.tr("geometry.control_point.start"), AppStrings.tr("geometry.control_point.end"),
      ]
    case .circle, .arc, .ellipse:
      return [AppStrings.tr("geometry.control_point.center")]
    case .cubicBezier:
      return [
        AppStrings.tr("geometry.control_point.start"), AppStrings.tr("geometry.control_point.end"),
      ]
    case .stitchGuide, .unsupported:
      return []
    }
  }

}
struct CoincidentPointGroup: Identifiable, Hashable {
  let id: String
  let representative: ModelPoint
  let targetsJSON: String
}

struct CanvasEntity: Identifiable, Hashable {
  let id: String
  let label: String
  let kind: EntityKind
  let layerID: String?
  let styleID: String?
  let geometry: CanvasGeometry
  let constraintStatus: ConstraintStatus
  let remainingDof: Int?
  let isSuppressedByFillet: Bool
  let derivedElementID: String?
  let derivedResolvedIndex: Int?
  let sourceEntityID: String?

  func translatedBy(dxMM: Double, dyMM: Double) -> CanvasEntity {
    CanvasEntity(
      id: id, label: label, kind: kind, layerID: layerID, styleID: styleID,
      geometry: geometry.translatedBy(dxMM: dxMM, dyMM: dyMM), constraintStatus: constraintStatus,
      remainingDof: remainingDof, isSuppressedByFillet: isSuppressedByFillet,
      derivedElementID: derivedElementID, derivedResolvedIndex: derivedResolvedIndex,
      sourceEntityID: sourceEntityID)
  }

  init(
    id: String,
    label: String,
    kind: EntityKind,
    layerID: String?,
    styleID: String? = nil,
    geometry: CanvasGeometry,
    constraintStatus: ConstraintStatus = .unknown,
    remainingDof: Int? = nil,
    isSuppressedByFillet: Bool = false,
    derivedElementID: String? = nil,
    derivedResolvedIndex: Int? = nil,
    sourceEntityID: String? = nil
  ) {
    self.id = id
    self.label = label
    self.kind = kind
    self.layerID = layerID
    self.styleID = styleID
    self.geometry = geometry
    self.constraintStatus = constraintStatus
    self.remainingDof = remainingDof
    self.isSuppressedByFillet = isSuppressedByFillet
    self.derivedElementID = derivedElementID
    self.derivedResolvedIndex = derivedResolvedIndex
    self.sourceEntityID = sourceEntityID
  }

  func pointOnCircle(toward point: ModelPoint) -> ModelPoint? {
    guard case .circle(let center, let radius) = geometry else { return nil }
    let dx = point.xMM - center.xMM
    let dy = point.yMM - center.yMM
    let length = hypot(dx, dy)
    guard length > 0.0001 else { return nil }
    return ModelPoint(
      xMM: center.xMM + radius * dx / length, yMM: center.yMM + radius * dy / length)
  }

  func editedLine(to boundary: CanvasEntity, at click: ModelPoint, extending: Bool) -> CanvasEntity?
  {
    guard id != boundary.id, derivedElementID == nil, boundary.derivedElementID == nil,
      case .line(let start, let end, false) = geometry,
      case .line(let boundaryStart, let boundaryEnd, false) = boundary.geometry
    else { return nil }

    let dx = end.xMM - start.xMM
    let dy = end.yMM - start.yMM
    let length = hypot(dx, dy)
    let bx = boundaryEnd.xMM - boundaryStart.xMM
    let by = boundaryEnd.yMM - boundaryStart.yMM
    let boundaryLength = hypot(bx, by)
    let tolerance = 0.0001
    guard length > tolerance, boundaryLength > tolerance else { return nil }
    let ux = dx / length
    let uy = dy / length
    let vx = bx / boundaryLength
    let vy = by / boundaryLength
    let cross = ux * vy - uy * vx
    guard abs(cross) > 1e-12 else { return nil }
    let offsetX = boundaryStart.xMM - start.xMM
    let offsetY = boundaryStart.yMM - start.yMM
    let distanceAlongLine = (offsetX * vy - offsetY * vx) / cross
    let distanceAlongBoundary = (offsetX * uy - offsetY * ux) / cross
    guard (-tolerance...boundaryLength + tolerance).contains(distanceAlongBoundary) else {
      return nil
    }
    let clickDistance = (click.xMM - start.xMM) * ux + (click.yMM - start.yMM) * uy
    let replaceStart: Bool
    if extending {
      replaceStart = clickDistance < length / 2
      guard replaceStart ? distanceAlongLine < -tolerance : distanceAlongLine > length + tolerance
      else { return nil }
    } else {
      guard distanceAlongLine > tolerance, distanceAlongLine < length - tolerance,
        abs(clickDistance - distanceAlongLine) > tolerance
      else { return nil }
      replaceStart = clickDistance < distanceAlongLine
    }
    let intersection = ModelPoint(
      xMM: start.xMM + distanceAlongLine * ux, yMM: start.yMM + distanceAlongLine * uy)
    return CanvasEntity(
      id: id, label: label, kind: kind, layerID: layerID, styleID: styleID,
      geometry: .line(
        start: replaceStart ? intersection : start, end: replaceStart ? end : intersection,
        centerLine: false))
  }

  var supportsMirrorCopy: Bool {
    derivedElementID == nil && (kind == .lineSegment || kind == .circle || kind == .arc)
  }

  func mirroredCopy(across axis: CanvasEntity, id: String) -> CanvasEntity? {
    guard supportsMirrorCopy, axis.kind == .centerLine, axis.derivedElementID == nil,
      case .line(let origin, let end, _) = axis.geometry
    else { return nil }
    let deltaX = end.xMM - origin.xMM
    let deltaY = end.yMM - origin.yMM
    let length = hypot(deltaX, deltaY)
    guard length.isFinite, length > 0 else { return nil }
    let unitX = deltaX / length
    let unitY = deltaY / length

    func reflect(_ point: ModelPoint) -> ModelPoint {
      let normalDistance = (point.yMM - origin.yMM) * unitX - (point.xMM - origin.xMM) * unitY
      return ModelPoint(
        xMM: point.xMM + 2 * normalDistance * unitY,
        yMM: point.yMM - 2 * normalDistance * unitX)
    }

    let reflected: CanvasGeometry
    switch geometry {
    case .line(let start, let end, _):
      reflected = .line(start: reflect(start), end: reflect(end), centerLine: false)
    case .circle(let center, let radius):
      reflected = .circle(center: reflect(center), radiusMM: radius)
    case .arc(let center, let radius, let start, let sweep):
      let startAngle = 2 * atan2(unitY, unitX) - start
      reflected = .arc(
        center: reflect(center), radiusMM: radius,
        startAngleRad: atan2(sin(startAngle), cos(startAngle)),
        sweepAngleRad: -sweep)
    default:
      return nil
    }
    return CanvasEntity(
      id: id, label: label, kind: kind, layerID: layerID, styleID: styleID, geometry: reflected)
  }

  func withConstraintStatus(_ status: ConstraintStatus, remainingDof: Int) -> CanvasEntity {
    CanvasEntity(
      id: id,
      label: label,
      kind: kind,
      layerID: layerID,
      styleID: styleID,
      geometry: geometry,
      constraintStatus: status,
      remainingDof: remainingDof,
      isSuppressedByFillet: isSuppressedByFillet,
      derivedElementID: derivedElementID,
      derivedResolvedIndex: derivedResolvedIndex,
      sourceEntityID: sourceEntityID
    )
  }

  func withFilletSuppressedStyle() -> CanvasEntity {
    CanvasEntity(
      id: id,
      label: label,
      kind: kind,
      layerID: layerID,
      styleID: styleID,
      geometry: geometry,
      constraintStatus: constraintStatus,
      remainingDof: remainingDof,
      isSuppressedByFillet: true,
      derivedElementID: derivedElementID,
      derivedResolvedIndex: derivedResolvedIndex,
      sourceEntityID: sourceEntityID
    )
  }

  func withCoreMetadata(
    derivedElementID: String?,
    derivedResolvedIndex: Int?,
    sourceEntityID: String?,
    isSuppressedByFillet: Bool
  ) -> CanvasEntity {
    CanvasEntity(
      id: id,
      label: label,
      kind: kind,
      layerID: layerID,
      styleID: styleID,
      geometry: geometry,
      constraintStatus: constraintStatus,
      remainingDof: remainingDof,
      isSuppressedByFillet: isSuppressedByFillet,
      derivedElementID: derivedElementID,
      derivedResolvedIndex: derivedResolvedIndex,
      sourceEntityID: sourceEntityID
    )
  }

  var controlPoints: [String] {
    geometry.controlPointLabels
  }

  var supportsLinearConstraint: Bool {
    switch geometry {
    case .line(_, _, let centerLine):
      return centerLine || kind == .lineSegment
    default:
      return false
    }
  }

  var isCenterLine: Bool {
    if case .line(_, _, let centerLine) = geometry {
      return centerLine || kind == .centerLine
    }
    return false
  }

  var supportsDiameterConstraint: Bool {
    if case .circle = geometry {
      return true
    }
    return false
  }

  var supportsDiameterMeasurement: Bool {
    switch geometry {
    case .circle, .arc:
      return true
    default:
      return false
    }
  }

  var diameterConstraintValue: Double? {
    if case .circle(_, let radiusMM) = geometry {
      return radiusMM * 2.0
    }
    return nil
  }

  var supportsRadiusConstraint: Bool {
    switch geometry {
    case .circle, .arc:
      return true
    default:
      return false
    }
  }

  var radiusConstraintValue: Double? {
    switch geometry {
    case .circle(_, let radiusMM), .arc(_, let radiusMM, _, _):
      return radiusMM
    default:
      return nil
    }
  }

  var arcSweepAngleDegrees: Double? {
    if case .arc(_, _, _, let sweepAngleRad) = geometry {
      return radiansToDegrees(sweepAngleRad)
    }
    return nil
  }

  var entitySelectionTarget: CanvasSelectionTarget {
    CanvasSelectionTarget(
      entityID: id,
      entityLabel: label,
      entityKind: kind,
      controlPoint: nil,
      point: entityPointTarget
    )
  }

  var entityPoint: ModelPoint? {
    entityPointTarget
  }

  var pointSelectionTargets: [(target: CanvasSelectionTarget, point: ModelPoint)] {
    switch geometry {
    case .point(let point):
      return [(entitySelectionTarget, point)]
    case .line(let start, let end, _):
      return [
        (controlPointSelectionTarget(.start, point: start), start),
        (controlPointSelectionTarget(.end, point: end), end),
      ]
    case .circle(let center, _):
      return [(controlPointSelectionTarget(.center, point: center), center)]
    case .arc(let center, let radiusMM, let startAngleRad, let sweepAngleRad):
      let start = ModelPoint(
        xMM: center.xMM + radiusMM * cos(startAngleRad),
        yMM: center.yMM + radiusMM * sin(startAngleRad)
      )
      let endAngle = startAngleRad + sweepAngleRad
      let end = ModelPoint(
        xMM: center.xMM + radiusMM * cos(endAngle),
        yMM: center.yMM + radiusMM * sin(endAngle)
      )
      return [
        (controlPointSelectionTarget(.center, point: center), center),
        (controlPointSelectionTarget(.arcStart, point: start), start),
        (controlPointSelectionTarget(.arcEnd, point: end), end),
      ]
    case .ellipse(let ellipse):
      return [(controlPointSelectionTarget(.center, point: ellipse.center), ellipse.center)]
    case .cubicBezier(let curve):
      return [
        (controlPointSelectionTarget(.start, point: curve.start), curve.start),
        (controlPointSelectionTarget(.end, point: curve.end), curve.end),
      ]
    case .stitchGuide, .unsupported:
      return []
    }
  }

  var editPointTargets: [(target: CanvasSelectionTarget, point: ModelPoint)] {
    switch geometry {
    case .cubicBezier(let curve):
      return pointSelectionTargets + [
        (controlPointSelectionTarget(.startHandle, point: curve.startHandle), curve.startHandle),
        (controlPointSelectionTarget(.endHandle, point: curve.endHandle), curve.endHandle),
      ]
    case .circle(let center, let radiusMM):
      let radiusHandle = ModelPoint(xMM: center.xMM + radiusMM, yMM: center.yMM)
      return pointSelectionTargets + [
        (controlPointSelectionTarget(.radius, point: radiusHandle), radiusHandle)
      ]
    case .arc(let center, let radiusMM, let startAngleRad, let sweepAngleRad):
      let radiusAngle = startAngleRad + sweepAngleRad / 2.0
      let radiusHandle = ModelPoint(
        xMM: center.xMM + radiusMM * cos(radiusAngle),
        yMM: center.yMM + radiusMM * sin(radiusAngle)
      )
      return pointSelectionTargets + [
        (controlPointSelectionTarget(.radius, point: radiusHandle), radiusHandle)
      ]
    default:
      return pointSelectionTargets
    }
  }

  var snapPointTargets: [(target: CanvasSelectionTarget?, point: ModelPoint)] {
    let selectablePoints = pointSelectionTargets.map { item in
      (target: Optional(item.target), point: item.point)
    }

    switch geometry {
    case .line(let start, let end, _):
      return selectablePoints + [(target: nil, point: midpoint(start, end))]
    case .stitchGuide(let points, _):
      return points.map { (target: nil, point: $0) }
    default:
      return selectablePoints
    }
  }

  var lineSelectionTargets: [(target: CanvasSelectionTarget, start: ModelPoint, end: ModelPoint)] {
    switch geometry {
    case .line(let start, let end, _):
      return [(entitySelectionTarget, start, end)]
    default:
      return []
    }
  }

  var defaultPointSelectionTarget: CanvasSelectionTarget? {
    switch geometry {
    case .point:
      return entitySelectionTarget
    case .circle(let center, _):
      return controlPointSelectionTarget(.center, point: center)
    case .arc(let center, _, _, _):
      return controlPointSelectionTarget(.center, point: center)
    default:
      return nil
    }
  }

  var defaultPointConstraintTarget: [String: Any]? {
    defaultPointSelectionTarget?.constraintJSON
  }

  var documentCommandPayload: [String: Any]? {
    guard derivedElementID == nil else {
      return nil
    }
    let kindPayload: [String: Any]
    switch geometry {
    case .point(let point):
      kindPayload = ["point": point.jsonObject]
    case .line(let start, let end, let centerLine):
      kindPayload = [
        centerLine ? "centerLine" : "lineSegment": [
          "start": start.jsonObject,
          "end": end.jsonObject,
        ]
      ]
    case .circle(let center, let radiusMM):
      kindPayload = [
        "circle": [
          "center": center.jsonObject,
          "radiusMm": radiusMM,
        ]
      ]
    case .arc(let center, let radiusMM, let startAngleRad, let sweepAngleRad):
      kindPayload = [
        "arc": [
          "center": center.jsonObject,
          "radiusMm": radiusMM,
          "startAngleRad": startAngleRad,
          "sweepAngleRad": sweepAngleRad,
        ]
      ]
    case .ellipse(let ellipse):
      kindPayload = ["ellipse": ellipse.jsonObject]
    case .cubicBezier(let curve):
      kindPayload = ["cubicBezier": curve.jsonObject]
    case .stitchGuide, .unsupported:
      return nil
    }

    return [
      "id": id,
      "layerId": layerID ?? NSNull(),
      "styleId": styleID ?? NSNull(),
      "kind": kindPayload,
    ]
  }

  func withLayer(_ layerID: String) -> CanvasEntity {
    CanvasEntity(
      id: id,
      label: label,
      kind: kind,
      layerID: layerID,
      styleID: styleID,
      geometry: geometry,
      constraintStatus: constraintStatus,
      remainingDof: remainingDof,
      isSuppressedByFillet: isSuppressedByFillet,
      derivedElementID: derivedElementID,
      derivedResolvedIndex: derivedResolvedIndex,
      sourceEntityID: sourceEntityID
    )
  }

  func withSharedStyle(_ styleID: String?) -> CanvasEntity {
    CanvasEntity(
      id: id,
      label: label,
      kind: kind,
      layerID: layerID,
      styleID: styleID,
      geometry: geometry,
      constraintStatus: constraintStatus,
      remainingDof: remainingDof,
      isSuppressedByFillet: isSuppressedByFillet,
      derivedElementID: derivedElementID,
      derivedResolvedIndex: derivedResolvedIndex,
      sourceEntityID: sourceEntityID
    )
  }

  func withGeometry(_ geometry: CanvasGeometry) -> CanvasEntity {
    CanvasEntity(
      id: id,
      label: label,
      kind: kind,
      layerID: layerID,
      styleID: styleID,
      geometry: geometry,
      constraintStatus: constraintStatus,
      remainingDof: remainingDof,
      isSuppressedByFillet: isSuppressedByFillet,
      derivedElementID: derivedElementID,
      derivedResolvedIndex: derivedResolvedIndex,
      sourceEntityID: sourceEntityID
    )
  }

  private var entityPointTarget: ModelPoint? {
    if case .point(let point) = geometry {
      return point
    }
    return nil
  }

  private func controlPointSelectionTarget(_ controlPoint: CanvasControlPoint, point: ModelPoint)
    -> CanvasSelectionTarget
  {
    CanvasSelectionTarget(
      entityID: id,
      entityLabel: label,
      entityKind: kind,
      controlPoint: controlPoint,
      point: point
    )
  }

  func point(for jsonValue: Any) -> ModelPoint? {
    if let value = jsonValue as? String {
      switch value {
      case "start":
        if case .cubicBezier(let curve) = geometry { return curve.start }
        if case .line(let start, _, _) = geometry {
          return start
        }
        if case .arc(let center, let radiusMM, let startAngleRad, _) = geometry {
          return ModelPoint(
            xMM: center.xMM + radiusMM * cos(startAngleRad),
            yMM: center.yMM + radiusMM * sin(startAngleRad)
          )
        }
      case "end":
        if case .cubicBezier(let curve) = geometry { return curve.end }
        if case .line(_, let end, _) = geometry {
          return end
        }
        if case .arc(let center, let radiusMM, let startAngleRad, let sweepAngleRad) = geometry {
          let endAngleRad = startAngleRad + sweepAngleRad
          return ModelPoint(
            xMM: center.xMM + radiusMM * cos(endAngleRad),
            yMM: center.yMM + radiusMM * sin(endAngleRad)
          )
        }
      case "center":
        if case .ellipse(let ellipse) = geometry { return ellipse.center }
        switch geometry {
        case .circle(let center, _),
          .arc(let center, _, _, _):
          return center
        default:
          return nil
        }
      default:
        return nil
      }
    }
    return nil
  }

  private func midpoint(_ first: ModelPoint, _ second: ModelPoint) -> ModelPoint {
    ModelPoint(
      xMM: (first.xMM + second.xMM) / 2.0,
      yMM: (first.yMM + second.yMM) / 2.0
    )
  }
}

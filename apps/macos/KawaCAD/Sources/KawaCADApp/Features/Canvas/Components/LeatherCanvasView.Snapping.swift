import AppKit
import KawaCADOutput
import SwiftUI

enum CanvasSnapKind {
  case point
  case midpoint
  case intersection

  var priority: Int {
    switch self {
    case .point: return 0
    case .intersection: return 1
    case .midpoint: return 2
    }
  }
}

extension LeatherCanvasView {
  func snappedModelPoint(
    for point: CGPoint,
    in pageRect: CGRect,
    excluding excludedTarget: CanvasSelectionTarget? = nil,
    stitchGuideStartPath: StitchGuidePath? = nil
  ) -> ModelPoint {
    let rawPoint = modelPoint(for: point, in: pageRect)
    if pointSnapEnabled,
      let nearest = nearestSnapPoint(
        to: rawPoint, in: pageRect, excluding: excludedTarget, on: stitchGuideStartPath)
    {
      interactionController.updateSnap(
        indicator: nearest.point, kind: nearest.kind, suppression: nil, target: nearest.target)
      return nearest.point
    }
    guard gridSnapEnabled else {
      interactionController.clearSnap()
      return rawPoint
    }
    var snapped = ModelPoint(
      xMM: (rawPoint.xMM / gridSpacingMM).rounded() * gridSpacingMM,
      yMM: (rawPoint.yMM / gridSpacingMM).rounded() * gridSpacingMM
    )
    if let curve = stitchGuideStartPath {
      guard let rawFraction = curve.fraction(near: rawPoint),
        distance(curve.point(at: rawFraction), rawPoint) <= leatherHitTolerance(in: pageRect),
        let snappedFraction = curve.fraction(near: snapped)
      else {
        interactionController.clearSnap()
        return rawPoint
      }
      snapped = curve.point(at: snappedFraction)
    }
    interactionController.updateSnap(indicator: snapped, suppression: nil)
    return snapped
  }

  func placementModelPoint(
    for point: CGPoint,
    in pageRect: CGRect,
    modifiers: CanvasPlacementModifiers,
    excluding excludedTarget: CanvasSelectionTarget? = nil,
    stitchGuideStartPath: StitchGuidePath? = nil
  ) -> ModelPoint {
    guard !modifiers.suppressesSnap else {
      let rawPoint = modelPoint(for: point, in: pageRect)
      interactionController.updateSnap(indicator: nil, suppression: rawPoint)
      return rawPoint
    }
    return snappedModelPoint(
      for: point, in: pageRect, excluding: excludedTarget,
      stitchGuideStartPath: stitchGuideStartPath)
  }

  func leatherHitTolerance(in pageRect: CGRect) -> Double {
    7 / Double(canvasScale(in: pageRect))
  }

  private func nearestSnapPoint(
    to point: ModelPoint,
    in pageRect: CGRect,
    excluding excludedTarget: CanvasSelectionTarget?,
    on curve: StitchGuidePath?
  ) -> (point: ModelPoint, kind: CanvasSnapKind, target: CanvasSelectionTarget?)? {
    let thresholdMM = 10.0 / canvasScale(in: pageRect)
    let entities = visibleEntities
    let entitySnapPoints = entities.flatMap(\.snapPointTargets).compactMap {
      item
        -> (
          point: ModelPoint, kind: CanvasSnapKind, distanceMM: Double,
          target: CanvasSelectionTarget?
        )? in
      let distanceMM = distance(item.point, point)
      guard distanceMM <= thresholdMM, item.target == nil || item.target != excludedTarget else {
        return nil
      }
      return (item.point, item.target == nil ? .midpoint : .point, distanceMM, item.target)
    }
    let intersections = lineIntersectionSnapPoints(
      near: point, radiusMM: thresholdMM, entities: entities
    )
    .compactMap {
      candidate -> (
        point: ModelPoint, kind: CanvasSnapKind, distanceMM: Double, target: CanvasSelectionTarget?
      )? in
      let distanceMM = distance(candidate, point)
      guard distanceMM <= thresholdMM else { return nil }
      return (candidate, .intersection, distanceMM, nil)
    }
    let candidates = (entitySnapPoints + intersections).filter { candidate in
      guard let curve else { return true }
      guard let fraction = curve.fraction(near: candidate.point) else { return false }
      return distance(curve.point(at: fraction), candidate.point) <= 1e-6
    }
    guard let closest = candidates.map(\.distanceMM).min() else { return nil }
    return
      candidates
      .filter { $0.distanceMM <= closest + thresholdMM * 0.25 }
      .min { first, second in
        if first.kind == second.kind { return first.distanceMM < second.distanceMM }
        return first.kind.priority < second.kind.priority
      }
      .map { ($0.point, $0.kind, $0.target) }
  }

  private func lineIntersectionSnapPoints(
    near point: ModelPoint, radiusMM: Double, entities: [CanvasEntity]
  ) -> [ModelPoint] {
    let segments = entities.flatMap(\.lineSelectionTargets).filter { segment in
      let (start, end) = (segment.start, segment.end)
      return point.xMM + radiusMM >= min(start.xMM, end.xMM)
        && point.xMM - radiusMM <= max(start.xMM, end.xMM)
        && point.yMM + radiusMM >= min(start.yMM, end.yMM)
        && point.yMM - radiusMM <= max(start.yMM, end.yMM)
    }
    var points: [ModelPoint] = []
    for firstIndex in segments.indices {
      let first = segments[firstIndex]
      for second in segments.dropFirst(firstIndex + 1) {
        guard first.target.entityID != second.target.entityID,
          let point = segmentIntersection(
            firstStart: first.start,
            firstEnd: first.end,
            secondStart: second.start,
            secondEnd: second.end
          )
        else { continue }
        points.append(point)
      }
    }
    return points
  }

  func segmentIntersection(
    firstStart: ModelPoint,
    firstEnd: ModelPoint,
    secondStart: ModelPoint,
    secondEnd: ModelPoint
  ) -> ModelPoint? {
    let firstDX = firstEnd.xMM - firstStart.xMM
    let firstDY = firstEnd.yMM - firstStart.yMM
    let secondDX = secondEnd.xMM - secondStart.xMM
    let secondDY = secondEnd.yMM - secondStart.yMM
    let denominator = firstDX * secondDY - firstDY * secondDX
    guard abs(denominator) > 0.000001 else {
      return nil
    }

    let deltaX = secondStart.xMM - firstStart.xMM
    let deltaY = secondStart.yMM - firstStart.yMM
    let firstT = (deltaX * secondDY - deltaY * secondDX) / denominator
    let secondT = (deltaX * firstDY - deltaY * firstDX) / denominator
    guard (-0.000001...1.000001).contains(firstT),
      (-0.000001...1.000001).contains(secondT)
    else {
      return nil
    }

    return ModelPoint(
      xMM: firstStart.xMM + firstT * firstDX,
      yMM: firstStart.yMM + firstT * firstDY
    )
  }

  func distance(_ first: ModelPoint, _ second: ModelPoint) -> Double {
    hypot(first.xMM - second.xMM, first.yMM - second.yMM)
  }

}

extension CanvasGeometrySource {
  var visibleEntities: [CanvasEntity] {
    entities.filter { entity in
      guard let layerID = entity.layerID,
        let layer = layers.first(where: { $0.id == layerID })
      else {
        return true
      }
      return layer.visible
    }
  }

  var isOutputPreviewMode: Bool {
    viewMode == .outputPreview
  }

  func pageRect(in rect: CGRect) -> CGRect {
    pageRect(in: rect, zoomScale: zoomScale, panOffset: panOffset)
  }

  func pageRect(in rect: CGRect, zoomScale: Double, panOffset: CGSize) -> CGRect {
    CanvasLayout.pageRect(
      in: rect,
      zoomScale: zoomScale,
      panOffset: panOffset,
      orientation: a4ReferenceOrientation
    )
  }

  func basePageSizeForA4ReferenceOrientation() -> CGSize {
    CanvasCoordinateSpace.referencePageSize(for: a4ReferenceOrientation)
  }

  func canvasBoundsRect(in pageRect: CGRect) -> CGRect {
    coordinateSpace(in: pageRect).canvasBoundsRect
  }

  func canvasPoint(for point: ModelPoint, in pageRect: CGRect) -> CGPoint {
    coordinateSpace(in: pageRect).canvasPoint(for: point)
  }

  func modelPoint(for point: CGPoint, in pageRect: CGRect) -> ModelPoint {
    coordinateSpace(in: pageRect).modelPoint(for: point)
  }
}

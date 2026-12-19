import Foundation

struct StitchGuideSpacing {
  enum Measure {
    case alongSeam, shorterSeam, straight
  }

  let minimumMM: Double
  let maximumMM: Double
  let measure: Measure

  init?(_ guide: CanvasEntity, in entities: [CanvasEntity]) {
    guard case .stitchGuide(let holes, let anchors) = guide.geometry, holes.count >= 2 else {
      return nil
    }
    let attached = anchors.compactMap { $0 }
    let distances: [Double]
    if attached.count == holes.count,
      let (path, positions) = Self.locate(attached, in: entities)
    {
      distances = path.distancesBetweenSuccessivePositions(positions)
      measure = path.closed && holes.count == 2 ? .shorterSeam : .alongSeam
    } else {
      distances = zip(holes, holes.dropFirst()).map { CanvasInteractionFeature.distance($0, $1) }
      measure = .straight
    }
    guard let minimum = distances.min(), let maximum = distances.max() else { return nil }
    minimumMM = minimum
    maximumMM = maximum
  }

  private static func locate(_ anchors: [CanvasStitchGuideAnchor], in entities: [CanvasEntity])
    -> (StitchGuidePath, [Double])?
  {
    let ids = Set(anchors.map(\.targetID))
    if ids.count == 1, let id = ids.first {
      let resolved = entities.filter { $0.derivedElementID == id }
        .sorted { ($0.derivedResolvedIndex ?? -1) < ($1.derivedResolvedIndex ?? -1) }
      if !resolved.isEmpty {
        let curves = resolved.compactMap(LeatherCurve.init(stitchTarget:))
        guard curves.count == resolved.count, let path = StitchGuidePath(curves) else { return nil }
        let indices = resolved.enumerated().reduce(into: [Int: Int]()) { indices, piece in
          if let index = piece.element.derivedResolvedIndex { indices[index] = piece.offset }
        }
        let positions = anchors.compactMap { anchor in
          indices[anchor.resolvedIndex ?? 0].flatMap {
            path.fraction(onSegment: $0, at: anchor.positionRatio)
          }
        }
        return positions.count == anchors.count ? (path, positions) : nil
      }
    }
    let targets = entities.filter { ids.contains($0.id) }
    let curves = targets.compactMap(LeatherCurve.init(stitchTarget:))
    guard curves.count == ids.count, curves.count == targets.count,
      let order = StitchGuidePath.connectedOrder(curves),
      let path = StitchGuidePath(
        order.map { $0.reversed ? curves[$0.index].reversed : curves[$0.index] })
    else { return nil }
    let segments = Dictionary(
      uniqueKeysWithValues: order.enumerated().map { index, piece in
        (targets[piece.index].id, (index: index, reversed: piece.reversed))
      })
    let positions = anchors.compactMap { anchor in
      segments[anchor.targetID].flatMap {
        path.fraction(
          onSegment: $0.index, at: $0.reversed ? 1 - anchor.positionRatio : anchor.positionRatio)
      }
    }
    return positions.count == anchors.count ? (path, positions) : nil
  }

  var label: String {
    switch measure {
    case .alongSeam: return AppStrings.tr("leather.guide_spacing")
    case .shorterSeam: return AppStrings.tr("leather.guide_spacing_shorter")
    case .straight: return AppStrings.tr("leather.guide_spacing_straight")
    }
  }

  var formatted: String {
    let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
    let minimum = minimumMM.formatted(format)
    let maximum = maximumMM.formatted(format)
    if minimum == maximum {
      return AppStrings.tr("leather.guide_spacing_mm", minimum)
    }
    return AppStrings.tr("leather.guide_spacing_range_mm", minimum, maximum)
  }
}

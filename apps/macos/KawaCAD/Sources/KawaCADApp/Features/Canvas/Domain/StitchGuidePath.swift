import Foundation

struct StitchGuidePath {
  private let curves: [LeatherCurve]
  private let segmentEnds: [Double]
  private let length: Double
  private let closed: Bool

  var requiresDirection: Bool { !closed }

  init?(_ curves: [LeatherCurve]) {
    guard let first = curves.first, let last = curves.last else { return nil }

    func connects(_ before: LeatherCurve, _ after: LeatherCurve) -> Bool {
      CanvasInteractionFeature.distance(before.point(at: 1), after.point(at: 0)) <= 0.001
    }

    guard zip(curves, curves.dropFirst()).allSatisfy({ connects($0.0, $0.1) })
    else { return nil }

    var distance = 0.0
    let ends = curves.map { curve in
      distance += curve.length
      return distance
    }
    guard distance.isFinite, distance > 0 else { return nil }

    self.curves = curves
    segmentEnds = ends
    length = distance
    if curves.count == 1, case .circular(_, _, _, let sweep) = first,
      abs(sweep) == 2 * Double.pi
    {
      closed = true
    } else {
      closed = curves.count > 1 && connects(last, first)
    }
  }

  func fraction(near point: ModelPoint) -> Double? {
    var closestDistance = Double.infinity
    var closestFraction: Double?
    for (index, curve) in curves.enumerated() {
      guard let fraction = curve.fraction(near: point) else { continue }
      let distance = CanvasInteractionFeature.distance(curve.point(at: fraction), point)
      if distance < closestDistance {
        closestDistance = distance
        let start = index == 0 ? 0 : segmentEnds[index - 1]
        closestFraction = (start + fraction * curve.length) / length
      }
    }
    return closestFraction
  }

  func point(at fraction: Double) -> ModelPoint {
    let distance = min(max(fraction, 0), 1) * length
    let index = segmentEnds.firstIndex(where: { $0 >= distance }) ?? (curves.count - 1)
    let start = index == 0 ? 0 : segmentEnds[index - 1]
    return curves[index].point(at: (distance - start) / curves[index].length)
  }

  func stitches(from start: Double, forward: Bool, pitch: Double) -> (
    points: [ModelPoint], spacing: Double
  )? {
    guard pitch.isFinite, pitch > 0 else { return nil }

    let spacing: Double
    let count: Double
    if closed {
      count = max(2, (length / pitch).rounded())
      spacing = length / count
    } else {
      let available = (forward ? 1 - start : start) * length
      count = floor(available / pitch + 1e-10) + 1
      spacing = pitch
    }
    guard count >= 2, count <= 1000 else { return nil }

    let increment = (forward ? spacing : -spacing) / length
    let points = (0..<Int(count)).map { index in
      let fraction = start + Double(index) * increment
      return point(at: closed ? fraction - floor(fraction) : fraction)
    }
    return (points, spacing)
  }
}

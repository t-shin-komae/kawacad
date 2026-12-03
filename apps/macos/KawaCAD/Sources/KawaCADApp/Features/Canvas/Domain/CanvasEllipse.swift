import CoreGraphics
import Foundation

struct CanvasEllipse: Hashable {
  var center: ModelPoint
  let firstRadiusMM: Double
  let secondRadiusMM: Double
  let angleRad: Double

  init(center: ModelPoint, firstRadiusMM: Double, secondRadiusMM: Double, angleRad: Double) {
    self.center = center
    self.firstRadiusMM = firstRadiusMM
    self.secondRadiusMM = secondRadiusMM
    self.angleRad = angleRad
  }

  init?(center: ModelPoint, first: ModelPoint, second: ModelPoint) {
    let dx = first.xMM - center.xMM
    let dy = first.yMM - center.yMM
    let firstRadius = hypot(dx, dy)
    guard firstRadius.isFinite, firstRadius > 0.000001 else { return nil }
    let secondRadius = abs(
      (second.yMM - center.yMM) * (dx / firstRadius)
        - (second.xMM - center.xMM) * (dy / firstRadius))
    guard secondRadius.isFinite, secondRadius > 0.000001 else { return nil }
    self.init(
      center: center, firstRadiusMM: firstRadius, secondRadiusMM: secondRadius,
      angleRad: atan2(dy, dx))
  }

  var jsonObject: [String: Any] {
    [
      "center": ["xMm": center.xMM, "yMm": center.yMM],
      "firstRadiusMm": firstRadiusMM, "secondRadiusMm": secondRadiusMM, "angleRad": angleRad,
    ]
  }

  func point(at phase: Double) -> ModelPoint {
    let u = firstRadiusMM * cos(phase)
    let v = secondRadiusMM * sin(phase)
    return ModelPoint(
      xMM: center.xMM + u * cos(angleRad) - v * sin(angleRad),
      yMM: center.yMM + u * sin(angleRad) + v * cos(angleRad))
  }

  var bounds: CGRect {
    let halfWidth = hypot(firstRadiusMM * cos(angleRad), secondRadiusMM * sin(angleRad))
    let halfHeight = hypot(firstRadiusMM * sin(angleRad), secondRadiusMM * cos(angleRad))
    return CGRect(
      x: center.xMM - halfWidth, y: center.yMM - halfHeight,
      width: 2 * halfWidth, height: 2 * halfHeight)
  }

  func path(transform: (ModelPoint) -> CGPoint) -> CGPath {
    let origin = transform(center)
    let first = transform(point(at: 0))
    let second = transform(point(at: .pi / 2))
    var axes = CGAffineTransform(
      a: first.x - origin.x, b: first.y - origin.y,
      c: second.x - origin.x, d: second.y - origin.y,
      tx: origin.x, ty: origin.y)
    return CGPath(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2), transform: &axes)
  }

  // Use the extrema of the quadratic on the rectangle edges. A crossing exists
  // when the minimum and maximum normalized squared distances straddle 1.
  func intersects(minX: Double, maxX: Double, minY: Double, maxY: Double) -> Bool {
    let left = minX - center.xMM
    let right = maxX - center.xMM
    let bottom = minY - center.yMM
    let top = maxY - center.yMM
    let cosAngle = cos(angleRad)
    let sinAngle = sin(angleRad)
    func squared(_ x: Double, _ y: Double) -> Double {
      let u = (x * cosAngle + y * sinAngle) / firstRadiusMM
      let v = (-x * sinAngle + y * cosAngle) / secondRadiusMM
      return u * u + v * v
    }
    let corners = [
      squared(left, bottom), squared(left, top), squared(right, bottom), squared(right, top),
    ]
    guard corners.max() ?? 0 >= 1 else { return false }
    if left <= 0, right >= 0, bottom <= 0, top >= 0 { return true }
    let ratio = min(firstRadiusMM, secondRadiusMM)
    let u = pow(ratio / firstRadiusMM, 2)
    let v = pow(ratio / secondRadiusMM, 2)
    let xx = cosAngle * cosAngle * u + sinAngle * sinAngle * v
    let yy = sinAngle * sinAngle * u + cosAngle * cosAngle * v
    let xy = cosAngle * sinAngle * (u - v)
    let onVertical = [left, right].map { x in squared(x, min(top, max(bottom, -xy * x / yy))) }
    let onHorizontal = [bottom, top].map { y in squared(min(right, max(left, -xy * y / xx)), y) }
    return (onVertical + onHorizontal).contains { $0 <= 1 }
  }
}

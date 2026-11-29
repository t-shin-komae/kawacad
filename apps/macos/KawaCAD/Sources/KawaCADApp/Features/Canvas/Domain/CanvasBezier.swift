import AppKit

struct CanvasBezier: Hashable {
  let start: ModelPoint
  let startHandle: ModelPoint
  let endHandle: ModelPoint
  let end: ModelPoint

  var jsonObject: [String: Any] {
    [
      "start": start.jsonObject, "startHandle": startHandle.jsonObject,
      "endHandle": endHandle.jsonObject, "end": end.jsonObject,
    ]
  }

  func mapPoints(_ transform: (ModelPoint) -> ModelPoint) -> Self {
    Self(
      start: transform(start), startHandle: transform(startHandle),
      endHandle: transform(endHandle), end: transform(end))
  }

  func sampledPoints() -> [ModelPoint] {
    (0...64).map { index in
      let t = Double(index) / 64
      let u = 1 - t
      let a = u * u * u
      let b = 3 * u * u * t
      let c = 3 * u * t * t
      let d = t * t * t
      return ModelPoint(
        xMM: a * start.xMM + b * startHandle.xMM + c * endHandle.xMM + d * end.xMM,
        yMM: a * start.yMM + b * startHandle.yMM + c * endHandle.yMM + d * end.yMM)
    }
  }

  func path(transform: (ModelPoint) -> CGPoint) -> CGPath {
    let path = CGMutablePath()
    path.move(to: transform(start))
    path.addCurve(
      to: transform(end), control1: transform(startHandle), control2: transform(endHandle))
    return path
  }
}

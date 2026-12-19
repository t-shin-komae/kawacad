import AppKit
import KawaCADOutput
import SwiftUI

struct CanvasDrawing: CanvasGeometrySource, CanvasRenderPassDrawing {
  let renderInput: LeatherCanvasRenderInput
  let viewportBounds: CGRect
  let interaction: CanvasInteractionSnapshot
  let editingFreeTextID: String?
  let isSettingPartOrigin: Bool

  func interactionSnapshot() -> CanvasInteractionSnapshot { interaction }

  func draw() {
    CanvasRenderer().draw(
      plan: CanvasRenderPlan(gridVisible: gridVisible, outputPreview: isOutputPreviewMode),
      pageRect: pageRect(in: viewportBounds),
      dirtyRect: viewportBounds,
      canvasBounds: viewportBounds,
      on: self
    )
  }
}

/// Drawing commands for the Canvas render passes.
extension CanvasDrawing {
  func drawDraftPreview(in pageRect: CGRect) {
    drawLeatherPatternPreview(in: pageRect)
    guard let draftStartPoint else {
      return
    }
    let start = canvasPoint(for: draftStartPoint, in: pageRect)
    let markerRect = CGRect(x: start.x - 5, y: start.y - 5, width: 10, height: 10)
    NSColor(calibratedRed: 0.231, green: 0.510, blue: 0.964, alpha: 0.85).setStroke()
    let marker = NSBezierPath(ovalIn: markerRect)
    marker.lineWidth = 2
    marker.stroke()

    if selectedTool == .bezier {
      drawBezierDraft(in: pageRect)
      return
    }

    guard let draftCurrentPoint, draftCurrentPoint != draftStartPoint else {
      return
    }

    let end = canvasPoint(for: draftCurrentPoint, in: pageRect)
    NSColor(calibratedRed: 0.231, green: 0.510, blue: 0.964, alpha: 0.60).setStroke()
    switch selectedTool {
    case .regularPentagon, .regularHexagon, .regularOctagon:
      guard let count = selectedTool.regularPolygonSideCount else { return }
      let vertices = CanvasInteractionFeature.regularPolygonVertices(
        center: draftStartPoint, firstVertex: draftCurrentPoint, count: count)
      let path = NSBezierPath()
      path.move(to: end)
      for vertex in vertices.dropFirst() {
        path.line(to: canvasPoint(for: vertex, in: pageRect))
      }
      path.close()
      path.lineWidth = 2
      path.setLineDash([6, 4], count: 2, phase: 0)
      path.stroke()
    case .rectangle:
      let path = NSBezierPath(
        rect: CGRect(
          x: min(start.x, end.x), y: min(start.y, end.y),
          width: abs(end.x - start.x), height: abs(end.y - start.y)))
      path.lineWidth = 2
      path.setLineDash([6, 4], count: 2, phase: 0)
      path.stroke()
      drawArcDraftAngleLabel(
        String(
          format: "%.1f × %.1f mm",
          abs(draftCurrentPoint.xMM - draftStartPoint.xMM),
          abs(draftCurrentPoint.yMM - draftStartPoint.yMM)), at: end)
    case .line, .centerLine, .horizontalCenterLine, .verticalCenterLine:
      let previewEnd: CGPoint
      switch selectedTool {
      case .horizontalCenterLine:
        previewEnd = CGPoint(x: end.x, y: start.y)
      case .verticalCenterLine:
        previewEnd = CGPoint(x: start.x, y: end.y)
      default:
        previewEnd = end
      }
      let path = NSBezierPath()
      path.move(to: start)
      path.line(to: previewEnd)
      path.lineWidth = 2
      path.setLineDash([6, 4], count: 2, phase: 0)
      path.stroke()
    case .ellipse:
      let path: NSBezierPath
      if let first = renderInput.draft.draftEllipseAxisPoint {
        guard
          let ellipse = CanvasEllipse(
            center: draftStartPoint, first: first, second: draftCurrentPoint)
        else { return }
        path = NSBezierPath(cgPath: ellipse.path { canvasPoint(for: $0, in: pageRect) })
      } else {
        path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
      }
      path.lineWidth = 2
      path.setLineDash([6, 4], count: 2, phase: 0)
      path.stroke()
    case .circle:
      let radius = hypot(
        draftCurrentPoint.xMM - draftStartPoint.xMM,
        draftCurrentPoint.yMM - draftStartPoint.yMM
      )
      let path = NSBezierPath(
        ovalIn: rect(forCircleAt: draftStartPoint, radiusMM: radius, in: pageRect))
      path.lineWidth = 2
      path.setLineDash([6, 4], count: 2, phase: 0)
      path.stroke()
    case .arc:
      for connection in connectedArc?.connections ?? [] {
        let position = canvasPoint(for: connection, in: pageRect)
        let marker = NSBezierPath(
          rect: CGRect(
            x: position.x - 6, y: position.y - 6, width: 12, height: 12))
        marker.lineWidth = 1.5
        marker.stroke()
      }
      if let arcStartPoint = connectedArc?.start ?? draftArcStartPoint {
        let center = connectedArc?.center ?? draftStartPoint
        let startPoint = canvasPoint(for: arcStartPoint, in: pageRect)
        let startMarkerRect = CGRect(x: startPoint.x - 4, y: startPoint.y - 4, width: 8, height: 8)
        let startMarker = NSBezierPath(ovalIn: startMarkerRect)
        startMarker.lineWidth = 2
        startMarker.stroke()

        guard
          let preview = draftArcPreview(
            center: center,
            start: arcStartPoint,
            end: draftCurrentPoint,
            sweepAngleRad: draftArcSweepAngleRad,
            in: pageRect
          )
        else {
          return
        }
        let path = NSBezierPath()
        path.appendArc(
          withCenter: canvasPoint(for: center, in: pageRect),
          radius: preview.radius,
          startAngle: preview.startAngleDeg,
          endAngle: preview.endAngleDeg,
          clockwise: preview.clockwise
        )
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        path.stroke()
        drawArcDraftAngleLabel(preview.angleLabel, at: preview.labelPoint)
      } else {
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        path.stroke()

        let markerRect = CGRect(x: end.x - 5, y: end.y - 5, width: 10, height: 10)
        let marker = NSBezierPath(ovalIn: markerRect)
        marker.lineWidth = 2
        marker.stroke()
      }
    case .pointOnCirclePlacement:
      CanvasVisualHierarchy.targetHoveredStroke.setFill()
      NSBezierPath(ovalIn: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)).fill()
    case .stitchGuide, .seamCompare, .registrationMarks, .pointOnCircle, .select, .point, .bezier,
      .roundHole, .stitchStartPoint, .freeText,
      .mirrorCopy,
      .trimLine,
      .extendLine, .offset, .fillet,
      .coincident,
      .concentric,
      .horizontal, .vertical, .parallel, .perpendicular, .tangent,
      .symmetric, .pointOnLine, .midpoint, .equalLength, .angle, .distance, .horizontalDistance,
      .verticalDistance, .lineLineDistance, .segmentLength, .diameter, .radius, .ellipseFirstAxis,
      .ellipseSecondAxis, .ellipseAngle, .fixed,
      .measureDistance, .measureSegmentLength, .measureAngle, .measureRadius, .measureDiameter,
      .measureArcSweepAngle:
      break
    }
  }

  func draftArcPreview(
    center: ModelPoint,
    start: ModelPoint,
    end: ModelPoint?,
    sweepAngleRad: Double?,
    in pageRect: CGRect
  ) -> (
    radius: CGFloat, startAngleDeg: Double, endAngleDeg: Double, clockwise: Bool,
    labelPoint: CGPoint, angleLabel: String
  )? {
    guard let end else {
      return nil
    }
    let radiusMM = hypot(start.xMM - center.xMM, start.yMM - center.yMM)
    let radius = CGFloat(radiusMM * canvasScale(in: pageRect))
    guard radius > 0.0001 else {
      return nil
    }
    let startAngle = angleRadians(from: center, to: start)
    let sweepAngle =
      sweepAngleRad
      ?? normalizedSignedSweepAngle(
        startAngleRad: startAngle,
        endAngleRad: angleRadians(from: center, to: end)
      )
    guard abs(sweepAngle) > 0.0001 else {
      return nil
    }

    let labelAngle = startAngle + sweepAngle / 2.0
    let labelRadiusMM = radiusMM + 8.0
    let labelPoint = canvasPoint(
      for: ModelPoint(
        xMM: center.xMM + labelRadiusMM * cos(labelAngle),
        yMM: center.yMM + labelRadiusMM * sin(labelAngle)
      ),
      in: pageRect
    )
    let angleLabel = String(format: "%.0f°", abs(radiansToDegrees(sweepAngle)))
    let pathParameters = canvasArcPathParameters(
      startAngleRad: startAngle, sweepAngleRad: sweepAngle)
    return (
      radius: radius,
      startAngleDeg: pathParameters.startAngleDeg,
      endAngleDeg: pathParameters.endAngleDeg,
      clockwise: pathParameters.clockwise,
      labelPoint: labelPoint,
      angleLabel: angleLabel
    )
  }

  func drawArcDraftAngleLabel(_ text: String, at point: CGPoint) {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
      .foregroundColor: NSColor(calibratedRed: 0.090, green: 0.125, blue: 0.165, alpha: 1.0),
      .backgroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.9),
    ]
    NSAttributedString(string: text, attributes: attributes)
      .draw(at: CGPoint(x: point.x + 6, y: point.y - 6))
  }

  func drawSelectionMarquee() {
    guard case .marquee(let startPoint, let currentPoint, _) = interactionSnapshot().dragState
    else {
      return
    }
    let rect = CanvasInteractionState.normalizedRect(from: startPoint, to: currentPoint)
    guard rect.width > 3 || rect.height > 3 else {
      return
    }

    let mode = CanvasMarqueeSelectionMode(startPoint: startPoint, currentPoint: currentPoint)
    let color: NSColor =
      mode == .contained
      ? CanvasVisualHierarchy.marqueeContainedStroke
      : CanvasVisualHierarchy.marqueeCrossingStroke
    (mode == .contained
      ? CanvasVisualHierarchy.marqueeContainedFill
      : CanvasVisualHierarchy.marqueeCrossingFill).setFill()
    color.withAlphaComponent(0.85).setStroke()
    let path = NSBezierPath(rect: rect)
    path.lineWidth = CanvasVisualHierarchy.marqueeLineWidth
    if mode == .crossing {
      path.setLineDash(
        CanvasVisualHierarchy.marqueeCrossingDash,
        count: CanvasVisualHierarchy.marqueeCrossingDash.count,
        phase: 0
      )
    }
    path.fill()
    path.stroke()

    let candidateIDs = marqueeCandidateIDs(startPoint: startPoint, currentPoint: currentPoint)
    let currentPageRect = pageRect(in: viewportBounds)
    for entity in visibleEntities where candidateIDs.contains(entity.id) {
      let entityRect = hitRect(for: entity, in: currentPageRect)
      drawMarqueeCandidateHighlight(around: entityRect, color: color)
    }
    let text =
      mode == .contained
      ? AppStrings.tr("canvas.marquee.contained", candidateIDs.count)
      : AppStrings.tr("canvas.marquee.crossing", candidateIDs.count)
    drawMarqueeBadge(text, near: rect, color: color)
  }

  func drawMarqueeCandidateHighlight(around rect: CGRect, color: NSColor) {
    color.withAlphaComponent(0.58).setStroke()
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: -3, dy: -3), xRadius: 6, yRadius: 6)
    path.lineWidth = CanvasVisualHierarchy.marqueeCandidateLineWidth
    path.setLineDash(
      CanvasVisualHierarchy.marqueeCandidateDash,
      count: CanvasVisualHierarchy.marqueeCandidateDash.count,
      phase: 0
    )
    path.stroke()
  }

  func drawMarqueeBadge(_ text: String, near rect: CGRect, color: NSColor) {
    let attributedText = NSAttributedString(
      string: text,
      attributes: [
        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: NSColor.white,
      ]
    )
    let size = attributedText.size()
    let badgeRect = CGRect(
      x: rect.minX + 4,
      y: max(0, rect.minY - size.height - 10),
      width: size.width + 12,
      height: size.height + 6
    )
    color.withAlphaComponent(0.94).setFill()
    NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
    attributedText.draw(at: CGPoint(x: badgeRect.minX + 6, y: badgeRect.minY + 3))
  }

  func drawDragFeedback() {
    guard
      case .entities(let entityIDs, _, _, let currentPoint, let duplicating) = interactionSnapshot()
        .dragState
    else {
      return
    }
    let label =
      entityIDs.count == 1
      ? (duplicating ? AppStrings.tr("canvas.drag.copy") : AppStrings.tr("canvas.drag.move"))
      : AppStrings.tr(
        duplicating ? "canvas.drag.copy_count" : "canvas.drag.move_count",
        entityIDs.count
      )
    drawDragBadge(label, near: currentPoint, duplicating: duplicating)
  }

  func drawDragBadge(_ label: String, near modelPoint: ModelPoint, duplicating: Bool) {
    let pageRect = pageRect(in: viewportBounds)
    let point = canvasPoint(for: modelPoint, in: pageRect)
    let text = NSAttributedString(
      string: label,
      attributes: [
        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: NSColor.white,
      ]
    )
    let size = text.size()
    let rect = CGRect(
      x: point.x + 12,
      y: point.y - 28,
      width: size.width + 18,
      height: size.height + 8
    )
    let fill =
      duplicating
      ? NSColor(calibratedRed: 0.016, green: 0.506, blue: 0.455, alpha: 0.92)
      : NSColor(calibratedRed: 0.125, green: 0.290, blue: 0.675, alpha: 0.90)
    fill.setFill()
    NSColor.white.withAlphaComponent(0.84).setStroke()
    let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
    path.lineWidth = 1
    path.fill()
    path.stroke()
    text.draw(at: CGPoint(x: rect.minX + 9, y: rect.minY + 4))
  }

  func drawEntities(in pageRect: CGRect) {
    for entity in visibleEntities {
      drawEntity(entity, in: pageRect)
    }
  }

  func drawFreeTexts(in pageRect: CGRect) {
    guard !isOutputPreviewMode else {
      return
    }
    for freeText in freeTexts {
      if freeText.id == editingFreeTextID {
        continue
      }
      let displayFreeText = displayFreeText(freeText)
      drawText(
        displayFreeText.content,
        at: displayFreeText.positionMM,
        fontSizeMM: displayFreeText.fontSizeMM,
        color: LeatherColors.ink,
        highlighted: displayFreeText.id == selectedFreeTextID
          || highlightedPartFreeTextIDs.contains(displayFreeText.id),
        in: pageRect
      )
    }
  }

  func drawStitchStartPoints(in pageRect: CGRect) {
    for stitchStartPoint in stitchStartPoints {
      guard let position = stitchStartPointPosition(stitchStartPoint) else {
        continue
      }
      let canvasPoint = canvasPoint(for: position, in: pageRect)
      let selected =
        stitchStartPoint.id == selectedStitchStartPointID
        || highlightedPartStitchStartPointIDs.contains(stitchStartPoint.id)
      let size: CGFloat = selected ? 13 : 10
      let rect = CGRect(
        x: canvasPoint.x - size / 2,
        y: canvasPoint.y - size / 2,
        width: size,
        height: size
      )
      NSColor(calibratedRed: 0.090, green: 0.125, blue: 0.165, alpha: 0.96).setFill()
      NSBezierPath(ovalIn: rect).fill()
      NSColor.white.setStroke()
      let path = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
      path.lineWidth = selected ? 2 : 1.4
      path.stroke()
    }
  }

  func drawOutputPreviewTexts(in pageRect: CGRect) {
    guard isOutputPreviewMode,
      let outputPreviewModel
    else {
      return
    }
    for page in outputPreviewModel.pages {
      let pageCenter = ModelPoint(
        xMM: Double(page.gridColumn) * page.widthMm,
        yMM: Double(page.gridRow) * page.heightMm
      )
      for text in page.texts {
        let modelPoint = ModelPoint(
          xMM: pageCenter.xMM + text.positionMm.xMm,
          yMM: pageCenter.yMM + text.positionMm.yMm
        )
        drawText(
          text.content,
          at: modelPoint,
          fontSizeMM: text.fontSizeMm,
          color: text.kind == .freeText ? LeatherColors.ink : LeatherColors.secondaryInk,
          highlighted: false,
          in: pageRect
        )
      }
    }
  }

  func drawText(
    _ content: String,
    at positionMM: ModelPoint,
    fontSizeMM: Double,
    color: Color,
    highlighted: Bool,
    in pageRect: CGRect
  ) {
    let coordinateSpace = coordinateSpace(in: pageRect)
    let point = coordinateSpace.canvasPoint(for: positionMM)
    let fontSize = max(9.0, fontSizeMM * coordinateSpace.scale)
    let attributed = NSAttributedString(
      string: content,
      attributes: [
        .font: NSFont.systemFont(ofSize: fontSize),
        .foregroundColor: NSColor(color),
      ]
    )
    let size = attributed.size()
    if highlighted {
      let rect = CGRect(
        x: point.x - 4,
        y: point.y - 3,
        width: size.width + 8,
        height: size.height + 6
      )
      NSColor.systemBlue.withAlphaComponent(0.12).setFill()
      NSColor.systemBlue.withAlphaComponent(0.75).setStroke()
      let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
      path.lineWidth = 1
      path.fill()
      path.stroke()
    }
    attributed.draw(at: point)
  }

  func drawOutputPreviewPages() {
    guard isOutputPreviewMode,
      let outputPreviewModel,
      !outputPreviewModel.pages.isEmpty
    else {
      return
    }

    let pageRects = outputPreviewPageRects(in: viewportBounds)
    let borderColor = NSColor.systemBlue.withAlphaComponent(0.78)
    let fillColor = NSColor.systemBlue.withAlphaComponent(0.045)
    let labelAttributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
      .foregroundColor: NSColor.white,
    ]

    for (index, rect) in pageRects.enumerated() {
      fillColor.setFill()
      NSBezierPath(rect: rect).fill()

      borderColor.setStroke()
      let border = NSBezierPath(rect: rect)
      border.lineWidth = 1.4
      border.setLineDash([7, 4], count: 2, phase: 0)
      border.stroke()

      let label = "\(index + 1)"
      let attributedLabel = NSAttributedString(string: label, attributes: labelAttributes)
      let labelSize = attributedLabel.size()
      let badgeRect = CGRect(
        x: rect.minX + 8,
        y: rect.minY + 8,
        width: max(24, labelSize.width + 14),
        height: labelSize.height + 8
      )
      NSColor.systemBlue.withAlphaComponent(0.92).setFill()
      let badge = NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5)
      badge.fill()
      attributedLabel.draw(
        at: CGPoint(
          x: badgeRect.midX - labelSize.width / 2.0,
          y: badgeRect.midY - labelSize.height / 2.0
        ))
    }
  }

  private func drawPointMarkers(
    _ points: [ModelPoint], style: CanvasLineStyle, selected: Bool = false, in pageRect: CGRect
  ) {
    let markers = NSBezierPath()
    let markerSize = max(6, style.lineWidth * 2.5)
    for point in points {
      let center = canvasPoint(for: point, in: pageRect)
      markers.appendOval(
        in: CGRect(
          x: center.x - markerSize / 2, y: center.y - markerSize / 2,
          width: markerSize, height: markerSize))
    }
    (selected ? NSColor.systemBlue : style.color).setFill()
    markers.fill()
  }

  func drawEntity(_ entity: CanvasEntity, in pageRect: CGRect) {
    let style = lineStyle(for: entity, in: pageRect)
    let stroke = style.color

    switch entity.geometry {
    case .point(let point):
      drawPointMarkers([point], style: style, in: pageRect)

    case .stitchGuide(let points, _):
      drawPointMarkers(
        points, style: style, selected: !isOutputPreviewMode && isEntitySelected(entity),
        in: pageRect)

    case .line(let start, let end, _):
      let startPoint = canvasPoint(for: start, in: pageRect)
      let endPoint = canvasPoint(for: end, in: pageRect)
      let path = NSBezierPath()
      path.move(to: startPoint)
      path.line(to: endPoint)
      let lineStyle = style.distinguished(for: entity)
      apply(style: lineStyle, to: path)
      if !isOutputPreviewMode, isEntitySelected(entity) {
        let selectedPath = NSBezierPath()
        selectedPath.move(to: startPoint)
        selectedPath.line(to: endPoint)
        selectedPath.lineCapStyle = .round
        apply(style: lineStyle, to: selectedPath)
        selectedPath.lineWidth = lineStyle.lineWidth + 3
        CanvasVisualHierarchy.selectionStroke.withAlphaComponent(0.36).setStroke()
        selectedPath.stroke()
      }
      lineStyle.color.setStroke()
      path.stroke()

    case .circle(let center, let radiusMM):
      stroke.setStroke()
      let rect = rect(forCircleAt: center, radiusMM: radiusMM, in: pageRect)
      let path = NSBezierPath(ovalIn: rect)
      apply(style: style, to: path)
      path.stroke()

    case .arc(let center, let radiusMM, let startAngleRad, let sweepAngleRad):
      stroke.setStroke()
      drawArc(
        center: center,
        radiusMM: radiusMM,
        startAngleRad: startAngleRad,
        sweepAngleRad: sweepAngleRad,
        style: style,
        in: pageRect
      )

    case .ellipse(let ellipse):
      let path = NSBezierPath(cgPath: ellipse.path { canvasPoint(for: $0, in: pageRect) })
      apply(style: style, to: path)
      stroke.setStroke()
      path.stroke()
    case .cubicBezier(let curve):
      let path = NSBezierPath(cgPath: curve.path { canvasPoint(for: $0, in: pageRect) })
      apply(style: style, to: path)
      stroke.setStroke()
      path.stroke()
    case .unsupported:
      break
    }

    if !isOutputPreviewMode {
      if filletDraftEntityIDs.contains(entity.id) {
        drawFilletDraftHighlight(around: hitRect(for: entity, in: pageRect))
      } else if isEntitySelected(entity) {
        drawSelectionHighlight(around: hitRect(for: entity, in: pageRect))
      } else if highlightedPartEntityIDs.contains(entity.id) {
        drawPartHighlight(around: hitRect(for: entity, in: pageRect))
      }
    }
    if !isOutputPreviewMode,
      isEntitySelected(entity) || selectedTool.isConstraintTool || selectedTool.isMeasurementTool
    {
      drawControlPointHandles(for: entity, in: pageRect)
    }
    if !isOutputPreviewMode, showsUnderConstrained,
      entity.constraintStatus == .underConstrained
    {
      drawUnderConstrainedMarker(for: entity, in: pageRect)
    }
  }

  func drawUnderConstrainedMarker(for entity: CanvasEntity, in pageRect: CGRect) {
    let color = NSColor.systemOrange
    color.withAlphaComponent(0.85).setStroke()
    let outline = NSBezierPath(
      roundedRect: hitRect(for: entity, in: pageRect).insetBy(dx: -7, dy: -7),
      xRadius: 7, yRadius: 7)
    outline.lineWidth = 1.5
    outline.setLineDash([3, 3], count: 2, phase: 0)
    outline.stroke()

    let fixedControls = Set(
      documentConstraints.filter { $0.rawKind == "fixed" }
        .flatMap { CoreConstraintTarget.decodeList(from: $0.targetsJSON) ?? [] }
        .compactMap { target -> String? in
          if case .controlPoint(let entityID, let point) = target, entityID == entity.id {
            return point.rawValue
          }
          return nil
        })
    let radiusConstrained = documentConstraints.contains { constraint in
      guard constraint.rawKind == "radius" || constraint.rawKind == "diameter" else {
        return false
      }
      return (CoreConstraintTarget.decodeList(from: constraint.targetsJSON) ?? [])
        .contains(.entity(entity.id))
    }
    let controls: [(ModelPoint, String)]
    switch entity.geometry {
    case .point(let point): controls = [(point, "center")]
    case .line(let start, let end, _): controls = [(start, "start"), (end, "end")]
    case .circle(let center, let radiusMM):
      controls = [
        (center, "center"),
        (ModelPoint(xMM: center.xMM + radiusMM, yMM: center.yMM), "radius"),
      ]
    case .arc(let center, let radiusMM, let startAngleRad, let sweepAngleRad):
      controls = [
        (center, "center"),
        (
          ModelPoint(
            xMM: center.xMM + radiusMM * cos(startAngleRad),
            yMM: center.yMM + radiusMM * sin(startAngleRad)), "start"
        ),
        (
          ModelPoint(
            xMM: center.xMM + radiusMM * cos(startAngleRad + sweepAngleRad),
            yMM: center.yMM + radiusMM * sin(startAngleRad + sweepAngleRad)), "end"
        ),
      ]
    case .ellipse(let ellipse):
      controls = [(ellipse.center, "center")]
    case .cubicBezier(let curve):
      if isEntitySelected(entity) {
        drawBezierHandleGuides(curve, in: pageRect)
        controls = [
          (curve.start, "start"), (curve.end, "end"),
          (curve.startHandle, "startHandle"), (curve.endHandle, "endHandle"),
        ]
      } else {
        controls = [(curve.start, "start"), (curve.end, "end")]
      }
    case .stitchGuide, .unsupported: controls = []
    }
    for (control, kind) in controls
    where !fixedControls.contains(kind)
      && !(kind == "radius" && radiusConstrained)
    {
      let position = canvasPoint(for: control, in: pageRect)
      let diamond = NSBezierPath()
      diamond.move(to: CGPoint(x: position.x, y: position.y + 5))
      diamond.line(to: CGPoint(x: position.x + 5, y: position.y))
      diamond.line(to: CGPoint(x: position.x, y: position.y - 5))
      diamond.line(to: CGPoint(x: position.x - 5, y: position.y))
      diamond.close()
      NSColor.white.setFill()
      diamond.fill()
      color.setStroke()
      diamond.lineWidth = 1.5
      diamond.stroke()
    }
  }

  private func drawBezierDraft(in pageRect: CGRect) {
    let points = renderInput.draft.draftBezierPoints
    guard let start = points.first, let cursor = draftCurrentPoint else { return }
    let path: NSBezierPath
    switch points.count {
    case 1:
      path = NSBezierPath()
      path.move(to: canvasPoint(for: start, in: pageRect))
      path.line(to: canvasPoint(for: cursor, in: pageRect))
    case 2, 3:
      let end = points.count == 3 ? points[2] : cursor
      let curve = CanvasBezier(start: start, startHandle: points[1], endHandle: cursor, end: end)
      path = NSBezierPath(cgPath: curve.path { canvasPoint(for: $0, in: pageRect) })
      drawBezierHandleGuides(curve, in: pageRect)
    default:
      return
    }
    CanvasVisualHierarchy.selectionStroke.setStroke()
    path.lineWidth = 2
    path.setLineDash([6, 4], count: 2, phase: 0)
    path.stroke()
  }

  private func drawBezierHandleGuides(_ curve: CanvasBezier, in pageRect: CGRect) {
    let path = NSBezierPath()
    for (point, handle) in [(curve.start, curve.startHandle), (curve.end, curve.endHandle)] {
      path.move(to: canvasPoint(for: point, in: pageRect))
      path.line(to: canvasPoint(for: handle, in: pageRect))
    }
    path.setLineDash([4, 3], count: 2, phase: 0)
    CanvasVisualHierarchy.selectionStroke.setStroke()
    path.stroke()
  }

  func drawSelectionHighlight(around rect: CGRect) {
    CanvasVisualHierarchy.selectionStroke.setStroke()
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: -4, dy: -4), xRadius: 8, yRadius: 8)
    path.lineWidth = CanvasVisualHierarchy.selectionLineWidth
    path.setLineDash(
      CanvasVisualHierarchy.selectionDash,
      count: CanvasVisualHierarchy.selectionDash.count,
      phase: 0
    )
    path.stroke()
  }

  func drawFilletDraftHighlight(around rect: CGRect) {
    NSColor.systemPurple.withAlphaComponent(0.76).setStroke()
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: -5, dy: -5), xRadius: 8, yRadius: 8)
    path.lineWidth = 3
    path.setLineDash([6, 3], count: 2, phase: 0)
    path.stroke()
  }

  func drawPartHighlight(around rect: CGRect) {
    NSColor.systemOrange.withAlphaComponent(0.55).setStroke()
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: -3, dy: -3), xRadius: 7, yRadius: 7)
    path.lineWidth = 2
    path.stroke()
  }

  func drawConstraintTargetFeedback(in pageRect: CGRect) {
    guard !isOutputPreviewMode else {
      return
    }
    guard selectedTool.isConstraintTool || selectedTool.isMeasurementTool else {
      return
    }

    for target in pendingConstraintTargets {
      drawConstraintTarget(target, selected: true, in: pageRect)
    }

    if let hoveredConstraintTarget = interactionSnapshot().hoveredConstraintTarget,
      !pendingConstraintTargets.contains(hoveredConstraintTarget)
    {
      drawConstraintTarget(hoveredConstraintTarget, selected: false, in: pageRect)
    }

    if selectedTool == .mirrorCopy,
      let axisID = interactionSnapshot().hoveredConstraintTarget?.entityID,
      let axis = visibleEntities.first(where: { $0.id == axisID })
    {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current?.cgContext.setAlpha(0.48)
      for entity in visibleEntities where selectedEntityIDs.contains(entity.id) {
        if let copy = entity.mirroredCopy(across: axis, id: "mirror-preview:\(entity.id)") {
          drawEntity(copy, in: pageRect)
        }
      }
      NSGraphicsContext.restoreGraphicsState()
    }

    if selectedTool == .trimLine || selectedTool == .extendLine,
      let boundaryID = pendingConstraintTargets.first?.entityID,
      let boundary = visibleEntities.first(where: { $0.id == boundaryID }),
      let target = interactionSnapshot().hoveredConstraintTarget,
      let entity = visibleEntities.first(where: { $0.id == target.entityID }),
      let click = target.point,
      let edit = entity.editedLine(to: boundary, at: click, extending: selectedTool == .extendLine),
      case .line(let start, let end, _) = edit.geometry
    {
      let path = NSBezierPath()
      path.move(to: canvasPoint(for: start, in: pageRect))
      path.line(to: canvasPoint(for: end, in: pageRect))
      path.lineWidth = 2
      CanvasVisualHierarchy.targetHoveredStroke.setStroke()
      path.stroke()
    }

    if let constraintHoverPoint = interactionSnapshot().constraintHoverPoint {
      drawConstraintGuidanceBadge(near: constraintHoverPoint)
    }
  }

  func drawSelectedConstraintTargets(in pageRect: CGRect) {
    guard !isOutputPreviewMode else {
      return
    }
    guard selectedTool == .select,
      let selectedConstraintID,
      let constraint = documentConstraints.first(where: { $0.id == selectedConstraintID }),
      let targets = constraintTargetObjects(constraint)
    else {
      return
    }

    for target in targets {
      if case .entity = target,
        let entity = visibleEntities.first(where: { $0.id == target.entityID }),
        !entity.supportsLinearConstraint,
        entity.kind != .point
      {
        drawEntityConstraintTarget(entity, in: pageRect)
        continue
      }
      guard let selectionTarget = canvasSelectionTarget(for: target) else {
        continue
      }
      drawConstraintTarget(selectionTarget, selected: true, in: pageRect)
    }
  }

  func drawEntityConstraintTarget(_ entity: CanvasEntity, in pageRect: CGRect) {
    let stroke = CanvasVisualHierarchy.targetPendingStroke
    let fill = CanvasVisualHierarchy.targetPendingFill
    let rect = hitRect(for: entity, in: pageRect).insetBy(dx: -5, dy: -5)
    let path: NSBezierPath
    switch entity.geometry {
    case .circle, .arc:
      path = NSBezierPath(ovalIn: rect)
    default:
      path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
    }
    fill.setFill()
    stroke.setStroke()
    path.lineWidth = CanvasVisualHierarchy.targetPendingLineWidth
    path.setLineDash(
      CanvasVisualHierarchy.targetPendingDash,
      count: CanvasVisualHierarchy.targetPendingDash.count,
      phase: 0
    )
    path.fill()
    path.stroke()
  }

  func drawConstraintTarget(_ target: CanvasSelectionTarget, selected: Bool, in pageRect: CGRect) {
    let stroke =
      selected
      ? CanvasVisualHierarchy.targetPendingStroke
      : CanvasVisualHierarchy.targetHoveredStroke
    let fill =
      selected
      ? CanvasVisualHierarchy.targetPendingFill
      : CanvasVisualHierarchy.targetHoveredFill
    let lineWidth =
      selected
      ? CanvasVisualHierarchy.targetPendingLineWidth
      : CanvasVisualHierarchy.targetHoveredLineWidth
    let dash =
      selected
      ? CanvasVisualHierarchy.targetPendingDash
      : CanvasVisualHierarchy.targetHoveredDash

    if target.isLineTarget,
      let line =
        visibleEntities
        .first(where: { $0.id == target.entityID })?
        .lineSelectionTargets
        .first(where: {
          $0.target.entityID == target.entityID && $0.target.controlPoint == target.controlPoint
        })
    {
      let path = NSBezierPath()
      path.move(to: canvasPoint(for: line.start, in: pageRect))
      path.line(to: canvasPoint(for: line.end, in: pageRect))
      path.lineWidth = lineWidth
      path.lineCapStyle = .round
      path.setLineDash(dash, count: dash.count, phase: 0)
      stroke.setStroke()
      path.stroke()
      return
    }

    if let point = target.point {
      let canvasPoint = canvasPoint(for: point, in: pageRect)
      let diameter = CanvasVisualHierarchy.targetFeedbackRadius * 2
      let rect = CGRect(
        x: canvasPoint.x - CanvasVisualHierarchy.targetFeedbackRadius,
        y: canvasPoint.y - CanvasVisualHierarchy.targetFeedbackRadius,
        width: diameter,
        height: diameter
      )
      fill.setFill()
      stroke.setStroke()
      let path = NSBezierPath(ovalIn: rect)
      path.lineWidth = lineWidth
      path.setLineDash(dash, count: dash.count, phase: 0)
      path.fill()
      path.stroke()
      return
    }

    guard let entity = visibleEntities.first(where: { $0.id == target.entityID }) else {
      return
    }
    fill.setFill()
    stroke.setStroke()
    let rect = hitRect(for: entity, in: pageRect).insetBy(dx: -5, dy: -5)
    let path: NSBezierPath
    switch entity.geometry {
    case .circle, .arc:
      path = NSBezierPath(ovalIn: rect)
    default:
      path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
    }
    path.lineWidth = lineWidth
    path.setLineDash(dash, count: dash.count, phase: 0)
    path.fill()
    path.stroke()
  }

  func drawConstraintGuidanceBadge(near point: CGPoint) {
    let text = NSAttributedString(
      string: constraintGuidanceText(),
      attributes: [
        .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
        .foregroundColor: CanvasVisualHierarchy.targetHoveredStroke,
      ]
    )
    let textSize = text.size()
    let rect = CGRect(
      x: point.x + 12,
      y: point.y + 12,
      width: textSize.width + 14,
      height: textSize.height + 7
    )
    NSColor(calibratedWhite: 1.0, alpha: 0.92).setFill()
    CanvasVisualHierarchy.targetHoveredStroke.withAlphaComponent(0.58).setStroke()
    let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
    path.lineWidth = 1
    path.fill()
    path.stroke()
    text.draw(at: CGPoint(x: rect.minX + 7, y: rect.minY + 3.5))
  }

  func constraintGuidanceText() -> String {
    switch selectedTool {
    case .distance, .measureDistance:
      return pendingConstraintTargets.isEmpty
        ? AppStrings.tr("canvas.constraint_hint.point_or_line")
        : AppStrings.tr("canvas.constraint_hint.next_point_or_line")
    case .horizontal, .vertical:
      return pendingConstraintTargets.isEmpty
        ? AppStrings.tr("canvas.constraint_hint.point_or_line")
        : AppStrings.tr("canvas.constraint_hint.next_point_or_line")
    case .horizontalDistance, .verticalDistance:
      return pendingConstraintTargets.isEmpty
        ? AppStrings.tr("canvas.constraint_hint.point")
        : AppStrings.tr("canvas.constraint_hint.next_point")
    case .mirrorCopy:
      return AppStrings.tr("canvas.constraint_hint.next_axis")
    case .trimLine, .extendLine:
      if pendingConstraintTargets.isEmpty { return AppStrings.tr("tool.idle.line_edit") }
      return AppStrings.tr(
        selectedTool == .trimLine ? "status.trim_line_select_side" : "status.extend_line_select_end"
      )
    case .pointOnCircle:
      return AppStrings.tr(
        pendingConstraintTargets.isEmpty
          ? "status.point_on_circle_select_point" : "status.point_on_circle_select_circle")
    case .pointOnCirclePlacement:
      return AppStrings.tr(
        pendingConstraintTargets.isEmpty
          ? "status.point_on_circle_select_circle" : "status.point_on_circle_select_position")
    case .midpoint:
      guard let pending = pendingConstraintTargets.first else {
        return AppStrings.tr("canvas.constraint_hint.point_or_line")
      }
      return pending.isPointTarget
        ? AppStrings.tr("canvas.constraint_hint.line")
        : AppStrings.tr("canvas.constraint_hint.point")
    case .concentric:
      return pendingConstraintTargets.isEmpty
        ? AppStrings.tr("canvas.constraint_hint.circle_or_arc")
        : AppStrings.tr("canvas.constraint_hint.next_circle_or_arc")
    case .coincident:
      return pendingConstraintTargets.isEmpty
        ? AppStrings.tr("canvas.constraint_hint.point")
        : AppStrings.tr("canvas.constraint_hint.next_point")
    case .parallel, .perpendicular, .equalLength, .angle, .segmentLength, .fillet,
      .measureSegmentLength, .measureAngle:
      return pendingConstraintTargets.isEmpty
        ? AppStrings.tr("canvas.constraint_hint.line")
        : AppStrings.tr("canvas.constraint_hint.next_line")
    case .diameter, .measureDiameter:
      return AppStrings.tr("canvas.constraint_hint.circle")
    case .radius, .measureRadius:
      return AppStrings.tr("canvas.constraint_hint.circle_or_arc")
    case .measureArcSweepAngle:
      return AppStrings.tr("canvas.constraint_hint.circle_or_arc")
    case .fixed:
      return AppStrings.tr("canvas.constraint_hint.point_or_center")
    case .symmetric:
      return pendingConstraintTargets.count < 2
        ? AppStrings.tr("canvas.constraint_hint.point")
        : AppStrings.tr("canvas.constraint_hint.next_axis")
    default:
      return AppStrings.tr("canvas.constraint_hint.target")
    }
  }

  func drawCoincidentPointGroups(in pageRect: CGRect) {
    guard selectedTool == .select || selectedTool.isConstraintTool || selectedTool.isMeasurementTool
    else {
      return
    }
    let visibleEntityIDs = Set(visibleEntities.map(\.id))
    for group in coincidentPointGroups
    where coincidentGroupIsVisible(group, visibleEntityIDs: visibleEntityIDs) {
      let point = canvasPoint(for: group.representative, in: pageRect)
      let rect = CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)
      NSColor(calibratedRed: 0.949, green: 0.322, blue: 0.137, alpha: 0.92).setStroke()
      NSColor(calibratedRed: 1.0, green: 0.949, blue: 0.882, alpha: 0.86).setFill()
      let path = NSBezierPath(ovalIn: rect)
      path.lineWidth = 2
      path.fill()
      path.stroke()
    }
  }

  func coincidentGroupIsVisible(_ group: CoincidentPointGroup, visibleEntityIDs: Set<String>)
    -> Bool
  {
    guard let targets = CoreConstraintTarget.decodeList(from: group.targetsJSON) else {
      return false
    }
    let targetEntityIDs = targets.map(\.entityID)
    return !targetEntityIDs.isEmpty && targetEntityIDs.allSatisfy { visibleEntityIDs.contains($0) }
  }

  func drawControlPointHandles(for entity: CanvasEntity, in pageRect: CGRect) {
    let targets =
      selectedTool == .select && selectedEntityID == entity.id
      ? entity.editPointTargets
      : entity.pointSelectionTargets
    for item in targets {
      let point = canvasPoint(for: item.point, in: pageRect)
      let rect = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
      let selected = pendingConstraintTargets.contains(item.target)
      let isEditOnlyHandle = item.target.controlPoint?.isConstraintCompatible == false
      let fill =
        selected
        ? NSColor(calibratedRed: 0.231, green: 0.510, blue: 0.964, alpha: 1.0)
        : isEditOnlyHandle
          ? NSColor(calibratedRed: 1.0, green: 0.969, blue: 0.863, alpha: 0.98)
          : NSColor(calibratedWhite: 1.0, alpha: 0.96)
      let stroke =
        selected
        ? NSColor(calibratedRed: 0.125, green: 0.290, blue: 0.675, alpha: 1.0)
        : isEditOnlyHandle
          ? NSColor(calibratedRed: 0.635, green: 0.361, blue: 0.000, alpha: 0.95)
          : NSColor(calibratedRed: 0.090, green: 0.125, blue: 0.165, alpha: 0.82)

      fill.setFill()
      stroke.setStroke()
      let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
      path.lineWidth = selected ? 2 : 1
      path.fill()
      path.stroke()
    }
  }

  func layerStyle(for layerID: String?, in pageRect: CGRect) -> CanvasLineStyle {
    guard let layerID,
      let layer = layers.first(where: { $0.id == layerID })
    else {
      return CanvasLineStyle(
        color: NSColor(calibratedRed: 0.067, green: 0.094, blue: 0.153, alpha: 1.0),
        lineWidth: 2,
        pattern: .solid
      )
    }
    let lineWidth = max(1, CGFloat(layer.strokeWidthMM) * canvasScale(in: pageRect))
    return CanvasLineStyle(
      color: NSColor(hex: layer.colorHex),
      lineWidth: lineWidth,
      pattern: layer.linePattern
    )
  }

  func lineStyle(for entity: CanvasEntity, in pageRect: CGRect) -> CanvasLineStyle {
    if let styleID = entity.styleID,
      let sharedStyle = sharedStyles.first(where: { $0.id == styleID })
    {
      return CanvasLineStyle(
        color: NSColor(hex: sharedStyle.colorHex),
        lineWidth: max(1, CGFloat(sharedStyle.strokeWidthMM) * canvasScale(in: pageRect)),
        pattern: sharedStyle.linePattern
      )
    }
    return layerStyle(for: entity.layerID, in: pageRect)
  }

  func apply(style: CanvasLineStyle, to path: NSBezierPath) {
    path.lineWidth = style.lineWidth
    if let dashPattern = style.dashPattern {
      path.setLineDash(dashPattern, count: dashPattern.count, phase: 0)
      return
    }
    switch style.pattern {
    case .solid:
      path.setLineDash(nil, count: 0, phase: 0)
    case .dashed, .construction:
      path.setLineDash([style.lineWidth * 4, style.lineWidth * 2.5], count: 2, phase: 0)
    case .dotted:
      path.setLineDash([style.lineWidth, style.lineWidth * 2], count: 2, phase: 0)
    }
  }

  func drawArc(
    center: ModelPoint,
    radiusMM: Double,
    startAngleRad: Double,
    sweepAngleRad: Double,
    style: CanvasLineStyle,
    in pageRect: CGRect
  ) {
    let centerPoint = canvasPoint(for: center, in: pageRect)
    let pathParameters = canvasArcPathParameters(
      startAngleRad: startAngleRad, sweepAngleRad: sweepAngleRad)
    let path = NSBezierPath()
    path.appendArc(
      withCenter: centerPoint,
      radius: radiusMM * canvasScale(in: pageRect),
      startAngle: CGFloat(pathParameters.startAngleDeg),
      endAngle: CGFloat(pathParameters.endAngleDeg),
      clockwise: pathParameters.clockwise
    )
    apply(style: style, to: path)
    path.stroke()
  }
}

extension CanvasDrawing {
  func outputPreviewPageRects(in rect: CGRect) -> [CGRect] {
    guard isOutputPreviewMode,
      let outputPreviewModel
    else {
      return []
    }
    let pageRect = pageRect(in: rect)
    let coordinateSpace = coordinateSpace(in: pageRect)
    return outputPreviewModel.pages.map { page in
      let modelRect = CanvasLayout.outputPreviewPageModelRect(page)
      let topLeft = coordinateSpace.canvasPoint(
        for: ModelPoint(
          xMM: Double(modelRect.minX), yMM: Double(modelRect.maxY)))
      return CGRect(
        x: topLeft.x,
        y: topLeft.y,
        width: modelRect.width * coordinateSpace.scale,
        height: modelRect.height * coordinateSpace.scale
      )
    }
  }

  func drawSelectedPartOrigin(in pageRect: CGRect) {
    guard !isOutputPreviewMode, let selectedPartOrigin else { return }
    let point = coordinateSpace(in: pageRect).canvasPoint(for: selectedPartOrigin)
    let radius =
      isSettingPartOrigin
      ? CanvasVisualHierarchy.originRadius
      : CanvasVisualHierarchy.originRadius - 2
    let marker = NSBezierPath(
      ovalIn: CGRect(
        x: point.x - radius,
        y: point.y - radius,
        width: radius * 2,
        height: radius * 2
      ))
    CanvasVisualHierarchy.originFill.setFill()
    marker.fill()
    CanvasVisualHierarchy.originStroke.setStroke()
    marker.lineWidth = CanvasVisualHierarchy.originLineWidth
    marker.stroke()
    let path = NSBezierPath()
    path.move(to: CGPoint(x: point.x - radius, y: point.y))
    path.line(to: CGPoint(x: point.x + radius, y: point.y))
    path.move(to: CGPoint(x: point.x, y: point.y - radius))
    path.line(to: CGPoint(x: point.x, y: point.y + radius))
    path.lineWidth =
      isSettingPartOrigin
      ? CanvasVisualHierarchy.originLineWidth + 1
      : CanvasVisualHierarchy.originLineWidth
    CanvasVisualHierarchy.originStroke.setStroke()
    path.stroke()

    let ring = NSBezierPath(
      ovalIn: CGRect(
        x: point.x - radius / 2,
        y: point.y - radius / 2,
        width: radius,
        height: radius
      ))
    CanvasVisualHierarchy.originStroke.setStroke()
    ring.lineWidth = CanvasVisualHierarchy.originLineWidth
    ring.stroke()
  }

  func drawCanvasBackground(dirtyRect: CGRect, canvasBounds: CGRect) {
    LeatherColors.canvasBackground.setFill()
    dirtyRect.fill()
    drawA4Page(in: canvasBounds)
  }

  func displayFreeText(_ freeText: ProjectFreeText) -> ProjectFreeText {
    guard let dragState = interactionSnapshot().freeTextDragState,
      dragState.freeTextID == freeText.id
    else {
      return freeText
    }
    let delta = CanvasInteractionState.delta(from: dragState.startPoint, to: dragState.currentPoint)
    return freeText.withPosition(freeText.positionMM.translatedBy(dxMM: delta.xMM, dyMM: delta.yMM))
  }

  func drawSnapIndicator(in pageRect: CGRect) {
    if let snapSuppressionPoint = interactionSnapshot().snapSuppressionPoint,
      gridSnapEnabled || pointSnapEnabled
    {
      drawSnapSuppressionBadge(at: snapSuppressionPoint, in: pageRect)
      return
    }
    guard let snapIndicatorPoint = interactionSnapshot().snapIndicatorPoint,
      gridSnapEnabled || pointSnapEnabled
    else {
      return
    }
    let point = canvasPoint(for: snapIndicatorPoint, in: pageRect)
    CanvasVisualHierarchy.snapStroke.setStroke()
    let path = NSBezierPath()
    let size = CanvasVisualHierarchy.snapCrossSize
    switch interactionSnapshot().snapKind {
    case .midpoint:
      path.move(to: CGPoint(x: point.x, y: point.y + size))
      path.line(to: CGPoint(x: point.x - size, y: point.y - size))
      path.line(to: CGPoint(x: point.x + size, y: point.y - size))
      path.close()
    case .intersection:
      path.move(to: CGPoint(x: point.x - size, y: point.y - size))
      path.line(to: CGPoint(x: point.x + size, y: point.y + size))
      path.move(to: CGPoint(x: point.x - size, y: point.y + size))
      path.line(to: CGPoint(x: point.x + size, y: point.y - size))
    case .point:
      path.move(to: CGPoint(x: point.x - size, y: point.y))
      path.line(to: CGPoint(x: point.x + size, y: point.y))
      path.move(to: CGPoint(x: point.x, y: point.y - size))
      path.line(to: CGPoint(x: point.x, y: point.y + size))
      let radius = CanvasVisualHierarchy.snapRingRadius
      path.appendOval(
        in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
    }
    path.lineWidth = CanvasVisualHierarchy.snapLineWidth
    path.stroke()
  }

  func drawSnapSuppressionBadge(at modelPoint: ModelPoint, in pageRect: CGRect) {
    let point = canvasPoint(for: modelPoint, in: pageRect)
    let text = NSAttributedString(
      string: "SNAP OFF",
      attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold),
        .foregroundColor: NSColor(calibratedRed: 0.984, green: 0.961, blue: 0.894, alpha: 1.0),
      ]
    )
    let size = text.size()
    let rect = CGRect(
      x: point.x + 10,
      y: point.y + 10,
      width: size.width + 12,
      height: size.height + 7
    )
    NSColor(calibratedRed: 0.290, green: 0.322, blue: 0.365, alpha: 0.88).setFill()
    NSColor(calibratedRed: 0.984, green: 0.961, blue: 0.894, alpha: 0.92).setStroke()
    let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
    path.lineWidth = 1.0
    path.fill()
    path.stroke()
    text.draw(at: CGPoint(x: rect.minX + 6, y: rect.minY + 3))
  }
}

extension CanvasGeometrySource {
  func stitchStartPointPosition(_ stitchStartPoint: ProjectStitchStartPoint) -> ModelPoint? {
    canvasProjection.stitchStartPoints.first {
      $0.id == stitchStartPoint.id && $0.visible
    }?.positionMM
  }

  func stitchStartPoint(at point: CGPoint, in pageRect: CGRect) -> ProjectStitchStartPoint? {
    stitchStartPoints.reversed().first { stitchStartPoint in
      guard let position = stitchStartPointPosition(stitchStartPoint) else {
        return false
      }
      let canvasPoint = canvasPoint(for: position, in: pageRect)
      let tolerance = CanvasMetrics.stitchStartPointHitTolerancePx
      return CGRect(
        x: canvasPoint.x - tolerance,
        y: canvasPoint.y - tolerance,
        width: tolerance * 2,
        height: tolerance * 2
      ).contains(point)
    }
  }
}

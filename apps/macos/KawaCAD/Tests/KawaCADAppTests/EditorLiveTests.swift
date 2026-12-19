import AppKit
import PDFKit
import SwiftUI
import Testing

@testable import KawaCADApp

@Suite(.serialized)
@MainActor
struct EditorLiveTests {
  @Test("右インスペクタの操作に選択済みの線分を引き継ぐ")
  func appliesInspectorToolsToSelectedLines() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let canvas = editor.actions.canvas
    let inspector = {
      InspectorFeatureModelFactory.make(
        actionHandlers: editor.actions,
        inspectorPresentation: editor.inspectorPresentation,
        canvasPresentation: editor.canvasPresentation
      ).selection
    }
    for y in [-20.0, 20.0] {
      canvas.activateTool(.line)
      try click(.init(xMM: 0, yMM: y), in: editor)
      try click(.init(xMM: 40, yMM: y + 10), in: editor)
      canvas.activateTool(.select)
    }
    let lines = editor.actions.document.entities
    try #require(lines.count == 2)
    #expect(inspector().availableTools.isEmpty)

    canvas.selectEntity(lines[0].id)
    #expect(inspector().availableTools.contains(.segmentLength))
    #expect(!inspector().availableTools.contains(.parallel))
    #expect(!inspector().availableTools.contains(.lineLineDistance))
    #expect(!inspector().availableTools.contains(.tangent))
    inspector().actions.applySelectionTool(.segmentLength)
    #expect(editor.canvasPresentation.pendingConstraintValueDraft?.kind == "segmentLength")

    canvas.activateTool(.select)
    canvas.selectEntity(lines[0].id)
    inspector().actions.applySelectionTool(.horizontal)
    #expect(editor.actions.document.constraints.map(\.rawKind) == ["horizontal"])

    canvas.activateTool(.select)
    let selectedIDs = Set(lines.map(\.id))
    canvas.selectEntities(selectedIDs)
    #expect(inspector().availableTools.contains(.parallel))
    #expect(!inspector().availableTools.contains(.horizontal))
    inspector().actions.applySelectionTool(.parallel)

    let parallel = try #require(
      editor.actions.document.constraints.first { $0.rawKind == "parallel" })
    let targets = try #require(CoreConstraintTarget.decodeList(from: parallel.targetsJSON))
    #expect(Set(targets.map(\.entityID)) == selectedIDs)
    #expect(editor.canvasPresentation.pendingConstraintTargets.isEmpty)

    canvas.activateTool(.select)
    canvas.selectEntities(selectedIDs)
    #expect(inspector().availableTools.contains(.lineLineDistance))
    inspector().actions.applySelectionTool(.lineLineDistance)

    let distance = try #require(editor.canvasPresentation.pendingConstraintValueDraft)
    #expect(distance.kind == "lineLineDistance")
    let distanceTargets = try #require(
      CoreConstraintTarget.decodeList(
        from: JSONSerialization.data(withJSONObject: distance.targets))
    )
    #expect(Set(distanceTargets.map(\.entityID)) == selectedIDs)
  }

  @Test("重複した駆動寸法への変換を拒否し、既存の寸法へ案内する")
  func duplicateDrivingDimensionSelectsExisting() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.line)
    try click(.init(xMM: 0, yMM: 0), in: editor)
    try click(.init(xMM: 40, yMM: 0), in: editor)
    menu.activateTool(.select)
    let document = editor.actions.document
    let line = try #require(document.entities.first)
    let factory = DocumentCommandFactory()
    #expect(
      document.executeDocumentCommand(
        factory.makeAddConstraintCommand(
          kind: "segmentLength", displayName: CanvasTool.segmentLength.displayName,
          targets: [line.entitySelectionTarget.constraintJSON], value: ["fixedMm": 40.0])))
    let constraints = document.constraints
    let length = try #require(constraints.first { $0.isDimensionConstraint })
    let endpoints = [
      CoreConstraintTarget.controlPoint(entityID: line.id, point: .start),
      CoreConstraintTarget.controlPoint(entityID: line.id, point: .end),
    ]
    #expect(
      document.executeDocumentCommand(
        factory.makeAddMeasurementAnnotationCommand(
          kind: "distance", displayName: CanvasTool.measureDistance.displayName,
          targets: endpoints.map(\.jsonObject))))
    let measurement = try #require(document.measurementAnnotations.first)
    editor.actions.canvas.convertMeasurementAnnotationToConstraint(id: measurement.id)

    #expect(document.constraints.map(\.id) == constraints.map(\.id))
    #expect(document.measurementAnnotations.map(\.id) == [measurement.id])
    #expect(editor.canvasPresentation.selectedConstraintID == length.id)
    let banner = try #require(editor.errorPresentationState.presentation)
    #expect(banner.identity.category == .userCorrectable)
    #expect(banner.message == AppStrings.tr("core.error.duplicate_length_dimension"))
  }

  @Test("キャンバスで線分を作図・選択して寸法を設定し、Undo・Redoできる")
  func drawAndConstrainALine() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    let origin = ModelPoint(xMM: 0, yMM: 0)
    let end = ModelPoint(xMM: 40, yMM: 0)

    menu.activateTool(.line)
    try click(origin, in: editor)
    try click(end, in: editor)
    #expect(editor.actions.document.entities.count == 1)

    try click(ModelPoint(xMM: 40, yMM: 20), in: editor)
    #expect(editor.actions.document.entities.count == 2)
    menu.undo()
    #expect(editor.actions.document.entities.count == 1)
    let line = try #require(editor.actions.document.entities.first)
    guard case .line(_, let remainingEndpoint, _) = line.geometry else {
      Issue.record("Undo後に線分が残っていません")
      return
    }
    #expect(editor.canvasPresentation.draftStartPoint == remainingEndpoint)

    menu.activateTool(.select)
    try click(ModelPoint(xMM: 20, yMM: 0), in: editor)
    #expect(editor.canvasPresentation.selectedEntityID == line.id)

    menu.activateTool(.segmentLength)
    let input = WorkspaceViewPropsFactory(
      actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation
    ).workspaceViewActions.constraintEntryHUDActions
    #expect(editor.canvasPresentation.pendingConstraintValueDraft != nil)

    input.updateValueText("55")
    input.commit()
    #expect(editor.actions.document.constraints.contains { $0.valueMM == 55 })
    menu.undo()
    #expect(editor.actions.document.constraints.allSatisfy { $0.valueMM != 55 })
    menu.redo()
    #expect(editor.actions.document.constraints.contains { $0.valueMM == 55 })
  }

  @Test("円と円弧の輪郭から同心を適用し、半径と掃引角を維持する")
  func constrainCircleAndArcConcentrically() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.circle)
    try click(ModelPoint(xMM: -20, yMM: 0), in: editor)
    try click(ModelPoint(xMM: -15, yMM: 0), in: editor)
    menu.activateTool(.arc)
    try click(ModelPoint(xMM: 20, yMM: 0), in: editor)
    try click(ModelPoint(xMM: 32, yMM: 0), in: editor)
    try click(ModelPoint(xMM: 20, yMM: 12), in: editor)

    menu.activateTool(.concentric)
    try click(ModelPoint(xMM: -15, yMM: 0), in: editor)
    try click(ModelPoint(xMM: 28.485281374, yMM: 8.485281374), in: editor)
    #expect(editor.actions.document.constraints.count == 1)

    let entities = editor.actions.document.entities
    let circle = try #require(entities.first(where: { $0.kind == .circle }))
    let arc = try #require(entities.first(where: { $0.kind == .arc }))
    guard case .circle(let circleCenter, let circleRadius) = circle.geometry,
      case .arc(let arcCenter, let arcRadius, _, let sweep) = arc.geometry
    else {
      Issue.record("円と円弧が保持されていません")
      return
    }
    #expect(circleCenter == arcCenter)
    #expect(abs(circleRadius - 5) < 0.0001)
    #expect(abs(arcRadius - 12) < 0.0001)
    #expect(abs(sweep - .pi / 2) < 0.0001)
    menu.undo()
    #expect(editor.actions.document.constraints.isEmpty)
    menu.redo()
    #expect(editor.actions.document.constraints.count == 1)
  }

  @Test("キャンバスの中点拘束が点を線分の中央に移動する")
  func constrainPointToLineMidpoint() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.line)
    try click(ModelPoint(xMM: 0, yMM: 0), in: editor)
    try click(ModelPoint(xMM: 30, yMM: 0), in: editor)
    menu.activateTool(.point)
    let original = ModelPoint(xMM: 6, yMM: -10)
    try click(original, in: editor)

    let pointID = try #require(editor.actions.document.entities.first { $0.kind == .point }?.id)
    func currentPoint() throws -> ModelPoint {
      let geometry = try #require(
        editor.actions.document.entities.first { $0.id == pointID }?.geometry)
      guard case .point(let position) = geometry else {
        throw CocoaError(.validationMissingMandatoryProperty)
      }
      return position
    }
    menu.activateTool(.midpoint)
    try click(ModelPoint(xMM: 22, yMM: 0), in: editor)
    try click(original, in: editor)
    #expect(editor.actions.document.constraints.contains { $0.rawKind == "midpoint" })
    #expect(
      CanvasInteractionFeature.distance(try currentPoint(), ModelPoint(xMM: 15, yMM: 0)) < 0.0001)
    menu.undo()
    #expect(CanvasInteractionFeature.distance(try currentPoint(), original) < 0.0001)
  }

  @Test("正六角形を作図し、辺長を変えても全辺が等しい")
  func drawAndResizeRegularHexagon() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.regularHexagon)
    try click(.init(xMM: 0, yMM: 0), in: editor)
    try click(.init(xMM: 20, yMM: 0), in: editor)
    let sides = editor.actions.document.entities.filter { $0.kind == .lineSegment }
    #expect(sides.count == 6)
    #expect(editor.actions.document.constraints.contains { $0.rawKind == "regularPolygon" })
    let side = try #require(sides.first)
    guard case .line(let start, let end, _) = side.geometry else {
      Issue.record("正六角形の辺が線分として作成されていません")
      return
    }
    menu.activateTool(.select)
    try click(.init(xMM: (start.xMM + end.xMM) / 2, yMM: (start.yMM + end.yMM) / 2), in: editor)
    #expect(editor.canvasPresentation.selectedEntityID == side.id)
    #expect(editor.actions.document.setSelectedLineLength(30))
    let resized = editor.actions.document.entities
    for original in sides {
      let updated = try #require(resized.first { $0.id == original.id })
      guard case .line(let oldStart, let oldEnd, _) = original.geometry,
        case .line(let newStart, let newEnd, _) = updated.geometry
      else {
        Issue.record("辺長の編集後に線分が見つかりません")
        return
      }
      #expect(abs(CanvasInteractionFeature.distance(newStart, newEnd) - 30) < 0.0001)
      let expectedStart = ModelPoint(xMM: oldStart.xMM * 1.5, yMM: oldStart.yMM * 1.5)
      let expectedEnd = ModelPoint(xMM: oldEnd.xMM * 1.5, yMM: oldEnd.yMM * 1.5)
      #expect(CanvasInteractionFeature.distance(newStart, expectedStart) < 0.0001)
      #expect(CanvasInteractionFeature.distance(newEnd, expectedEnd) < 0.0001)
    }
    menu.undo()
    let command = DocumentCommandFactory().makeAddConstraintCommand(
      kind: "segmentLength", displayName: CanvasTool.segmentLength.displayName,
      targets: [side.entitySelectionTarget.constraintJSON], value: ["fixedMm": 30.0])
    #expect(editor.actions.document.executeDocumentCommand(command))
    for side in editor.actions.document.entities {
      if case .line(let start, let end, _) = side.geometry {
        #expect(abs(CanvasInteractionFeature.distance(start, end) - 30) < 0.0001)
      }
    }
    menu.undo()
    menu.undo()
    #expect(editor.actions.document.entities.isEmpty)
    menu.redo()
    #expect(editor.actions.document.entities.count == 6)
  }

  @Test("ベジェ曲線を作図し、線分に滑らかにつないでオフセットしPDFに出力する")
  func drawJoinAndOffsetBezier() throws {
    let pdf = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: pdf) }
    let editor = AppCoordinator(desktopEnvironment: TestDesktop(pdfURL: pdf))
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu

    menu.activateTool(.line)
    try click(.init(xMM: -65, yMM: 0), in: editor)
    try click(.init(xMM: -40, yMM: 0), in: editor)
    menu.activateTool(.bezier)
    try click(.init(xMM: -35, yMM: 6), in: editor)
    try click(.init(xMM: -19, yMM: 11), in: editor)
    try click(.init(xMM: 43, yMM: 14), in: editor)
    try click(.init(xMM: 13, yMM: 23), in: editor)
    #expect(editor.actions.document.entities.contains { $0.kind == .cubicBezier })

    menu.activateTool(.tangent)
    try click(.init(xMM: -40, yMM: 0), in: editor)
    try click(.init(xMM: -35, yMM: 6), in: editor)
    #expect(editor.actions.document.constraints.contains { $0.rawKind == "smoothJoin" })
    let entity = try #require(editor.actions.document.entities.first { $0.kind == .cubicBezier })
    guard case .cubicBezier(let curve) = entity.geometry else {
      Issue.record("ベジェ曲線が作成されていません")
      return
    }
    #expect(abs(curve.start.xMM + 40) < 0.0001)
    #expect(abs(curve.startHandle.yMM) < 0.0001)

    menu.activateTool(.offset)
    try click(curve.sampledPoints()[32], in: editor)
    let offset = WorkspaceViewPropsFactory(
      actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation
    ).workspaceViewActions.constraintEntryHUDActions
    #expect(editor.canvasPresentation.pendingConstraintValueDraft?.kind == "offsetCurve")
    offset.updateValueText("3")
    offset.commit()
    #expect(editor.actions.document.derivedElements.count == 1)

    menu.activateTool(.bezier)
    let nextStart = ModelPoint(xMM: 51, yMM: 11)
    try click(nextStart, in: editor)
    try click(.init(xMM: 66, yMM: 7), in: editor)
    try click(.init(xMM: 93, yMM: 5), in: editor)
    try click(.init(xMM: 82, yMM: 13), in: editor)
    let curves = editor.actions.document.entities.filter { $0.kind == .cubicBezier }
    try #require(curves.count == 2)
    #expect(Set(curves.map(\.id)).count == 2)

    menu.activateTool(.tangent)
    try click(curve.end, in: editor)
    try click(nextStart, in: editor)
    #expect(editor.actions.document.constraints.filter { $0.rawKind == "smoothJoin" }.count == 2)

    menu.exportPDFPanel()
    editor.actions.output.confirmOutputRequest(saveURL: pdf)
    let document = try #require(PDFDocument(url: pdf))
    #expect(document.pageCount == 1)
  }

  @Test("閉じたオフセット輪郭の角を避けて一辺に直線上拘束を付ける")
  func constrainPointToOneOffsetEdge() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.rectangle)
    try click(ModelPoint(xMM: -40, yMM: -26), in: editor)
    try click(ModelPoint(xMM: 40, yMM: 26), in: editor)

    let sources = editor.actions.document.entities.map(\.id)
    #expect(sources.count == 4)
    let offset = ProjectDerivedElement(
      id: "derived:review", layerID: nil, sourceEntityIDs: sources,
      distanceMM: 8, distanceParameterID: nil, direction: .inward)
    let command = DocumentCommandFactory().makeAddDerivedElementCommand(offset)
    #expect(editor.actions.document.executeDocumentCommand(command))

    let original = ModelPoint(xMM: 8, yMM: -3)
    menu.activateTool(.point)
    try click(original, in: editor)
    menu.activateTool(.pointOnLine)
    try click(original, in: editor)
    try click(ModelPoint(xMM: -32, yMM: -18), in: editor)
    #expect(editor.canvasPresentation.pendingConstraintTargets.count == 1)
    try click(ModelPoint(xMM: 17, yMM: -18), in: editor)

    let constraint = try #require(
      editor.actions.document.constraints.first { $0.rawKind == "pointOnLine" })
    let targets = try #require(CoreConstraintTarget.decodeList(from: constraint.targetsJSON))
    #expect(targets.count == 2)
    #expect(targets.contains { if case .offsetLine = $0 { true } else { false } })
    let marker = try #require(editor.actions.document.entities.first { $0.kind == .point })
    let position = try #require(marker.entitySelectionTarget.point)
    #expect(CanvasInteractionFeature.distance(position, ModelPoint(xMM: 8, yMM: -18)) < 0.0001)
    menu.undo()
    #expect(editor.actions.document.constraints.allSatisfy { $0.rawKind != "pointOnLine" })
  }

  @Test("中心線で線分と円弧を鏡像コピーし1回でUndoできる")
  func mirrorSelectedGeometryAcrossCenterLine() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.centerLine)
    try click(ModelPoint(xMM: 0, yMM: -25), in: editor)
    try click(ModelPoint(xMM: 0, yMM: 55), in: editor)
    menu.activateTool(.line)
    try click(ModelPoint(xMM: 10, yMM: 5), in: editor)
    try click(ModelPoint(xMM: 20, yMM: 15), in: editor)
    menu.activateTool(.arc)
    try click(ModelPoint(xMM: 30, yMM: 20), in: editor)
    try click(ModelPoint(xMM: 35, yMM: 20), in: editor)
    try click(ModelPoint(xMM: 30, yMM: 25), in: editor)

    let originals = editor.actions.document.entities
    #expect(originals.count == 3)
    let sourceIDs = Set(originals.filter { $0.kind != .centerLine }.map(\.id))
    menu.activateTool(.select)
    editor.actions.canvas.selectEntities(sourceIDs)
    menu.activateTool(.mirrorCopy)
    try click(ModelPoint(xMM: 0, yMM: 0), in: editor)

    let originalIDs = Set(originals.map(\.id))
    let copies = editor.actions.document.entities.filter { !originalIDs.contains($0.id) }
    #expect(copies.count == 2)
    let line = try #require(copies.first { $0.kind == .lineSegment })
    let arc = try #require(copies.first { $0.kind == .arc })
    guard case .line(let start, let end, _) = line.geometry,
      case .arc(let center, let radius, let startAngle, let sweep) = arc.geometry
    else {
      Issue.record("鏡像の形状が一致しません")
      return
    }
    #expect(CanvasInteractionFeature.distance(start, ModelPoint(xMM: -10, yMM: 5)) < 0.0001)
    #expect(CanvasInteractionFeature.distance(end, ModelPoint(xMM: -20, yMM: 15)) < 0.0001)
    #expect(CanvasInteractionFeature.distance(center, ModelPoint(xMM: -30, yMM: 20)) < 0.0001)
    #expect(abs(radius - 5) < 0.0001)
    #expect(abs(cos(startAngle) + 1) < 0.0001)
    #expect(abs(sweep + .pi / 2) < 0.0001)
    menu.undo()
    #expect(Set(editor.actions.document.entities.map(\.id)) == originalIDs)
  }

  @Test(
    "トリムと延長は同じ線分IDを保って境界の交点まで端点を移動する",
    arguments: [CanvasTool.trimLine, .extendLine])
  func editLineToIntersection(tool: CanvasTool) throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.line)
    try click(ModelPoint(xMM: 12, yMM: -25), in: editor)
    try click(ModelPoint(xMM: 12, yMM: 25), in: editor)
    menu.activateTool(.select)

    let originalLength = tool == .trimLine ? 20.0 : 8.0
    menu.activateTool(.line)
    try click(ModelPoint(xMM: 0, yMM: 0), in: editor)
    try click(ModelPoint(xMM: originalLength, yMM: 0), in: editor)
    let id = try #require(editor.actions.document.entities.last?.id)
    func lineEnd() throws -> ModelPoint {
      let geometry = try #require(editor.actions.document.entities.first { $0.id == id }?.geometry)
      guard case .line(_, let end, _) = geometry else {
        throw CocoaError(.validationMissingMandatoryProperty)
      }
      return end
    }
    let original = try lineEnd()

    menu.activateTool(tool)
    try click(ModelPoint(xMM: 12, yMM: 12), in: editor)
    try click(ModelPoint(xMM: originalLength - 0.5, yMM: 0), in: editor)
    #expect(CanvasInteractionFeature.distance(try lineEnd(), ModelPoint(xMM: 12, yMM: 0)) < 0.0001)
    #expect(editor.actions.document.entities.count == 2)
    menu.undo()
    #expect(try lineEnd() == original)
    menu.redo()
    #expect(CanvasInteractionFeature.distance(try lineEnd(), ModelPoint(xMM: 12, yMM: 0)) < 0.0001)
  }

  @Test("固定パーツにガイド点と合印を配置し、縫い区間を照合する")
  func leatherPatternTools() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let document = editor.actions.document
    let factory = DocumentCommandFactory()
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)

    for (name, x, length) in [("本体", -56.0, 50.0), ("マチ", 8.0, 52.0)] {
      let original = Set(document.entities.map(\.id))
      canvas.activateTool(.rectangle)
      try click(.init(xMM: x, yMM: -20), in: editor)
      try click(.init(xMM: x + length, yMM: 20), in: editor)
      let ids = document.entities.map(\.id).filter { !original.contains($0) }
      try #require(ids.count == 4)
      try #require(
        document.executeDocumentCommand(
          factory.makeCreatePartCommand(name: name, entityIDs: ids)))
    }

    canvas.activateTool(.stitchGuide)
    try click(.init(xMM: -30, yMM: -20), in: editor)
    try click(.init(xMM: -56, yMM: -20), in: editor)
    try click(.init(xMM: -6, yMM: -20), in: editor)
    canvas.updateLeatherValue("10")
    #expect(canvas.leatherPatternPreview?.points.count == 6)
    canvas.commitLeatherPattern()
    #expect(document.entities.count == 9)
    editor.actions.uiBindings.menu.undo()
    #expect(document.entities.count == 8)
    editor.actions.uiBindings.menu.redo()
    #expect(document.entities.count == 9)

    canvas.activateTool(.seamCompare)
    try click(.init(xMM: -55, yMM: -20), in: editor)
    try click(.init(xMM: -7, yMM: -20), in: editor)
    try click(.init(xMM: 9, yMM: -20), in: editor)
    try click(.init(xMM: 59, yMM: -20), in: editor)
    try click(.init(xMM: -46, yMM: -20), in: editor)
    #expect(canvas.leatherPatternPreview?.message.contains("長さの差 2 mm") == true)
    #expect(canvas.leatherPatternPreview?.message.contains("1 点") == true)

    canvas.activateTool(.registrationMarks)
    try click(.init(xMM: -30, yMM: 0), in: editor)
    try click(.init(xMM: 34, yMM: 0), in: editor)
    canvas.updateLeatherValue("B")
    canvas.commitLeatherPattern()
    #expect(document.parts.map { $0.freeTextIDs.count } == [1, 1])
    #expect(document.freeTexts.map(\.content) == ["B", "B"])
    editor.actions.uiBindings.menu.undo()
    #expect(document.freeTexts.isEmpty)
  }

  @Test("レンズケースの底に相当する閉じたオフセットを一周するガイド点を配置する")
  func stitchGuideFollowsClosedOffset() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let document = editor.actions.document
    let factory = DocumentCommandFactory()
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)

    let radius = 42.0
    let halfChord = 20.0
    let chordY = -(radius * radius - halfChord * halfChord).squareRoot()
    let center = ModelPoint(xMM: 0, yMM: 0)
    let start = ModelPoint(xMM: -halfChord, yMM: chordY)
    let end = ModelPoint(xMM: halfChord, yMM: chordY)
    let sources = [
      CanvasEntity(
        id: "entity:chord", label: "Chord", kind: .lineSegment, layerID: "layer:cut-line",
        geometry: .line(start: start, end: end, centerLine: false)),
      CanvasEntity(
        id: "entity:arc", label: "Arc", kind: .arc, layerID: "layer:cut-line",
        geometry: .arc(
          center: center, radiusMM: radius, startAngleRad: atan2(chordY, -halfChord),
          sweepAngleRad: -(2 * Double.pi - 2 * asin(halfChord / radius)))),
    ]
    for entity in sources {
      let request = try #require(factory.makeAddEntityCommand(entity, successMessage: ""))
      try #require(document.executeDocumentCommand(request))
    }
    let offset = ProjectDerivedElement(
      id: "derived:lens-case", layerID: "layer:cut-line", sourceEntityIDs: sources.map(\.id),
      distanceMM: 3, distanceParameterID: nil, direction: .inward)
    try #require(document.executeDocumentCommand(factory.makeAddDerivedElementCommand(offset)))

    let guideY = chordY + 3
    canvas.activateTool(.stitchGuide)
    try click(.init(xMM: -8, yMM: guideY), in: editor)
    try click(.init(xMM: 0, yMM: guideY), in: editor)

    let preview = try #require(canvas.leatherPatternPreview)
    let offsetRadius = radius - 3
    let halfOffsetChord = (offsetRadius * offsetRadius - guideY * guideY).squareRoot()
    let perimeter =
      2 * halfOffsetChord
      + offsetRadius * (2 * Double.pi - 2 * acos(-guideY / offsetRadius))
    let count = Int((perimeter / 4).rounded())
    #expect(preview.canCommit)
    #expect(preview.points.count == count)
    let next = try #require(preview.points.dropFirst().first)
    #expect(abs(abs(next.xMM) - perimeter / Double(count)) < 1e-6)
    #expect(abs(next.yMM - guideY) < 1e-6)
    #expect(preview.points.contains { $0.yMM > 30 })
    #expect(
      preview.points.allSatisfy {
        abs($0.yMM - guideY) < 1e-6 || abs(hypot($0.xMM, $0.yMM) - offsetRadius) < 1e-6
      })
    canvas.commitLeatherPattern()
    let guide = try #require(document.entities.first(where: { $0.kind == .stitchGuide }))
    guard case .stitchGuide(let holes, _) = guide.geometry else {
      Issue.record("菱目打ちガイドが作成されませんでした")
      return
    }
    #expect(holes.count == count)
    canvas.activateTool(.select)
    for hole in [try #require(holes.first), try #require(holes.last)] {
      try click(hole, in: editor)
      #expect(canvas.selectedEntityIDs == [guide.id])
    }
    let inspector = InspectorFeatureModelFactory.make(
      actionHandlers: editor.actions,
      inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation)
    let spacing = try #require(inspector.selection.entityEditorModel.stitchGuideSpacing)
    #expect(spacing.measure == .alongSeam)
    #expect(abs(spacing.minimumMM - perimeter / Double(count)) < 1e-6)
    #expect(abs(spacing.maximumMM - perimeter / Double(count)) < 1e-6)
    editor.actions.uiBindings.menu.deleteSelectedEntity()
    #expect(document.entities.allSatisfy { $0.kind != .stitchGuide })
    editor.actions.uiBindings.menu.undo()
    #expect(document.entities.contains { $0.id == guide.id })
    editor.actions.uiBindings.menu.undo()
    #expect(document.entities.allSatisfy { $0.kind != .stitchGuide })
  }

  @Test("菱目打ちガイドの開始点は対象線上の点やグリッドに吸着する")
  func stitchGuideSnapsItsStart() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let preferences = editor.workspacePreferences
    let lineStart = ModelPoint(xMM: 0, yMM: 1)
    let lineEnd = ModelPoint(xMM: 30, yMM: 1)
    let existingPoint = ModelPoint(xMM: 8, yMM: 1)
    let gridPointOnLine = ModelPoint(xMM: 10, yMM: 1)
    let rawStart = ModelPoint(xMM: 9.2, yMM: 1)

    preferences.setPointSnapEnabled(false)
    preferences.setGridSnapEnabled(false)
    canvas.activateTool(.line)
    try click(lineStart, in: editor)
    try click(lineEnd, in: editor)
    canvas.activateTool(.point)
    try click(existingPoint, in: editor)
    try click(.init(xMM: 9.2, yMM: 1.3), in: editor)
    preferences.setGridSpacingMM(5)
    preferences.setGridSnapEnabled(true)
    canvas.activateTool(.stitchGuide)

    for (pointSnap, modifiers, expected, expectedMarker) in [
      (true, NSEvent.ModifierFlags(), existingPoint, existingPoint),
      (false, NSEvent.ModifierFlags(), gridPointOnLine, gridPointOnLine),
      (true, NSEvent.ModifierFlags.control, rawStart, nil),
    ] {
      preferences.setPointSnapEnabled(pointSnap)
      try click(.init(xMM: 16.3, yMM: 1), in: editor)
      try click(rawStart, in: editor, modifiers: modifiers) { marker in
        if let expectedMarker {
          let marker = try #require(marker)
          #expect(CanvasInteractionFeature.distance(marker, expectedMarker) < 1e-6)
        } else {
          #expect(marker == nil)
        }
      }
      let start = try #require(canvas.leatherPatternPreview?.points.first)
      #expect(CanvasInteractionFeature.distance(start, expected) < 1e-6)
      canvas.cancelCurrentInteraction()
    }
  }

  @Test("Shiftで短い続きの線を選ぶときは開始点スナップを使わない")
  func shortGuideContinuationUsesRawPointer() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let document = editor.actions.document
    let factory = DocumentCommandFactory()
    editor.workspacePreferences.setGridSnapEnabled(true)
    editor.workspacePreferences.setPointSnapEnabled(true)
    let start = ModelPoint(xMM: 0, yMM: 0)
    let join = ModelPoint(xMM: 8, yMM: 0)
    let end = ModelPoint(xMM: 8, yMM: 2)
    for (index, a, b) in [(0, start, join), (1, join, end)] {
      let line = CanvasEntity(
        id: "seam-\(index)", label: "縫い線", kind: .lineSegment, layerID: "layer:cut-line",
        geometry: .line(start: a, end: b, centerLine: false))
      let request = try #require(factory.makeAddEntityCommand(line, successMessage: ""))
      try #require(document.executeDocumentCommand(request))
    }
    canvas.activateTool(.stitchGuide)
    try click(start, in: editor)
    try click(.init(xMM: 8, yMM: 1), in: editor, modifiers: .shift) { snap in
      #expect(snap == nil)
    }
    try click(start, in: editor)
    try click(end, in: editor)
    canvas.updateLeatherValue("2")
    let preview = try #require(canvas.leatherPatternPreview)
    #expect(preview.points.count == 6)
    let finish = try #require(preview.points.last)
    #expect(CanvasInteractionFeature.distance(finish, end) < 1e-6)

    canvas.commitLeatherPattern()
    let guide = try #require(document.entities.last)
    guard case .stitchGuide(let original, _) = guide.geometry else {
      Issue.record("菱目打ちガイドが作成されませんでした")
      return
    }
    #expect(original.count == 6)
    #expect(original.last == end)
    let continuation = try #require(document.entities.first(where: { $0.id == "seam-1" }))
    try #require(document.updateEntity(continuation.translatedBy(dxMM: 8, dyMM: 4)))
    let moved = try #require(document.entities.first(where: { $0.id == guide.id }))
    guard case .stitchGuide(let positions, _) = moved.geometry else {
      Issue.record("移動後のガイドが見つかりません")
      return
    }
    #expect(positions.last == .init(xMM: 16, yMM: 6))

  }

  @Test("菱目打ちガイドは円周を等分し、始点を重ねない")
  func stitchGuideEvenlyDividesCircle() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let radius = 30.0 / (2 * Double.pi)
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    canvas.activateTool(.circle)
    try click(.init(xMM: 0, yMM: 0), in: editor)
    try click(.init(xMM: radius, yMM: 0), in: editor)
    canvas.activateTool(.stitchGuide)
    try click(.init(xMM: radius, yMM: 0), in: editor)
    try click(.init(xMM: radius, yMM: 0), in: editor)
    let preview = try #require(canvas.leatherPatternPreview)
    #expect(preview.message.contains("3.75 mm"))
    #expect(Set(preview.points).count == 8)
    canvas.updateLeatherValue("0")
    #expect(canvas.leatherPatternPreview?.canCommit == false)
    canvas.cancelCurrentInteraction()
    #expect(editor.actions.document.entities.count == 1)
  }

  @Test("逆向きのオフセット線でも、縫い始め点を左端から2 mmに固定できる")
  func fixStitchStartDistanceOnOffset() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let document = editor.actions.document
    let factory = DocumentCommandFactory()
    let source = CanvasEntity(
      id: "seam-source", label: "縫い線", kind: .lineSegment, layerID: "layer:cut-line",
      geometry: .line(
        start: .init(xMM: 20, yMM: 0), end: .init(xMM: 0, yMM: 0), centerLine: false))
    try #require(
      document.executeDocumentCommand(
        try #require(factory.makeAddEntityCommand(source, successMessage: ""))))
    let offset = ProjectDerivedElement(
      id: "seam-offset", layerID: "layer:cut-line", sourceEntityIDs: [source.id],
      distanceMM: 3, distanceParameterID: nil, direction: .right)
    try #require(document.executeDocumentCommand(factory.makeAddDerivedElementCommand(offset)))

    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    canvas.activateTool(.stitchStartPoint)
    try click(.init(xMM: 10, yMM: 3), in: editor)
    var marker = try #require(canvas.canvasRenderInput.document.stitchStartPoints.first)
    #expect(marker.targetID == offset.id)
    canvas.selectStitchStartPoint(marker.id)
    let inspector = InspectorFeatureModelFactory.make(
      actionHandlers: editor.actions,
      inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation
    ).selection
    marker.positionRatio = 0.9
    marker.endpointDistance = StitchEndpointDistance(endpoint: .end, distanceMM: 2)
    try #require(inspector.stitchPointEditorModel.update(marker))
    let position = try #require(
      canvas.canvasRenderInput.document.canvasProjection.stitchStartPoints.first?.positionMM)
    #expect(abs(position.xMM - 2) < 1e-8)
    #expect(abs(position.yMM - 3) < 1e-8)
    #expect(
      canvas.canvasRenderInput.document.stitchStartPoints.first?.endpointDistance
        == marker.endpointDistance)
    editor.actions.uiBindings.menu.undo()
    #expect(canvas.canvasRenderInput.document.stitchStartPoints.first?.endpointDistance == nil)
    editor.actions.uiBindings.menu.redo()
    #expect(
      canvas.canvasRenderInput.document.stitchStartPoints.first?.endpointDistance
        == marker.endpointDistance)
  }

  @Test("円周に縫い始め点を置ける")
  func placeStitchStartOnCircle() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    menu.activateTool(.circle)
    try click(ModelPoint(xMM: 0, yMM: 0), in: editor)
    try click(ModelPoint(xMM: 20, yMM: 0), in: editor)
    let circle = try #require(editor.actions.document.entities.first)
    menu.activateTool(.stitchStartPoint)
    try click(ModelPoint(xMM: 0, yMM: 20), in: editor)
    let marker = try #require(
      editor.actions.canvas.canvasRenderInput.document.stitchStartPoints.first)
    #expect(marker.targetID == circle.id)
    #expect(abs(marker.positionRatio - 0.25) < 0.0001)
    menu.undo()
    #expect(editor.actions.canvas.canvasRenderInput.document.stitchStartPoints.isEmpty)
  }

  @Test("円周上に新規点を作り、中心にある既存点にも指定方向で円周上拘束を付ける")
  func placePointOnCircleAndConstrainExistingPoint() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    let origin = ModelPoint(xMM: 0, yMM: 0)
    menu.activateTool(.circle)
    try click(origin, in: editor)
    try click(ModelPoint(xMM: 20, yMM: 0), in: editor)
    menu.activateTool(.pointOnCirclePlacement)
    try click(ModelPoint(xMM: 20, yMM: 0), in: editor)
    try click(origin, in: editor)
    #expect(editor.actions.document.entities.count == 1)
    try click(ModelPoint(xMM: 0, yMM: 30), in: editor)
    #expect(editor.actions.document.constraints.count == 1)
    let created = try #require(editor.actions.document.entities.first { $0.kind == .point })
    if case .point(let position) = created.geometry {
      #expect(CanvasInteractionFeature.distance(position, ModelPoint(xMM: 0, yMM: 20)) < 0.0001)
    } else {
      Issue.record("円周上の点が作成されていません")
    }
    menu.undo()
    #expect(editor.actions.document.constraints.isEmpty)
    #expect(editor.actions.document.entities.count == 1)

    menu.activateTool(.point)
    try click(origin, in: editor)
    menu.activateTool(.pointOnCircle)
    try click(origin, in: editor)
    try click(ModelPoint(xMM: 0, yMM: -20), in: editor)
    #expect(editor.actions.document.constraints.contains { $0.rawKind == "pointOnCircle" })
    let projected = try #require(editor.actions.document.entities.first { $0.kind == .point })
    if case .point(let position) = projected.geometry {
      #expect(CanvasInteractionFeature.distance(position, ModelPoint(xMM: 0, yMM: -20)) < 0.0001)
    } else {
      Issue.record("既存点が保持されていません")
    }
  }

  @Test("既存の.kawaを開いて別名保存でき、PDFの用紙はA4になる")
  func openLegacyDocumentAndExportActualSize() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("KawaCAD-Editor-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let source = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("tests/fixtures/generic-minimal.kawa")
    let saved = directory.appendingPathComponent("再保存.kawa")
    let pdf = directory.appendingPathComponent("出力.pdf")
    let editor = AppCoordinator(
      desktopEnvironment: TestDesktop(openURL: source, saveURL: saved, pdfURL: pdf))
    editor.actions.uiBindings.menu.openProjectPanel()
    #expect(editor.cadSession.documentURL == source)
    let originalIDs = editor.actions.document.entities.map(\.id)
    #expect(!originalIDs.isEmpty)
    #expect(editor.actions.document.saveProjectAsPanel())

    editor.actions.document.openProject(at: saved)
    #expect(editor.cadSession.documentURL == saved)
    #expect(editor.actions.document.entities.map(\.id) == originalIDs)
    editor.actions.uiBindings.menu.exportPDFPanel()
    editor.actions.output.confirmOutputRequest(saveURL: pdf)

    let document = try #require(PDFDocument(url: pdf))
    let page = try #require(document.page(at: 0))
    let media = page.bounds(for: .mediaBox)
    #expect(abs(media.width - 210 * 72 / 25.4) < 1)
    #expect(abs(media.height - 297 * 72 / 25.4) < 1)
  }

  @Test("楕円を3クリックで作図し、軸長と角度を寸法入力してPDFへ出力できる")
  func drawConstrainAndExportEllipse() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("KawaCAD-Ellipse-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let pdf = directory.appendingPathComponent("ellipse.pdf")
    let editor = AppCoordinator(desktopEnvironment: TestDesktop(pdfURL: pdf))
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)
    let menu = editor.actions.uiBindings.menu
    let document = editor.actions.document
    let center = ModelPoint(xMM: 0, yMM: 0)

    menu.activateTool(.ellipse)
    try click(center, in: editor)
    try click(.init(xMM: 30, yMM: 0), in: editor)
    try click(.init(xMM: 10, yMM: 0), in: editor)
    #expect(document.entities.isEmpty)
    try click(.init(xMM: 10, yMM: 15), in: editor)
    let entity = try #require(document.entities.first)
    guard case .ellipse(let drawn) = entity.geometry else {
      Issue.record("楕円が作図されていません")
      return
    }
    #expect(abs(drawn.firstRadiusMM - 30) < 0.001)
    #expect(abs(drawn.secondRadiusMM - 15) < 0.001)
    menu.undo()
    #expect(document.entities.isEmpty)
    menu.redo()

    menu.activateTool(.select)
    let outlinePoint = ModelPoint(xMM: 0, yMM: 15)
    try click(outlinePoint, in: editor)
    #expect(editor.canvasPresentation.selectedEntityID == entity.id)
    let hud = WorkspaceViewPropsFactory(
      actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation
    ).workspaceViewActions.constraintEntryHUDActions

    for (tool, value) in [
      (CanvasTool.ellipseFirstAxis, "60"), (.ellipseSecondAxis, "70"), (.ellipseAngle, "-45"),
    ] {
      menu.activateTool(.select)
      editor.actions.canvas.selectEntity(entity.id)
      menu.activateTool(tool)
      if editor.canvasPresentation.pendingConstraintValueDraft == nil {
        try click(
          tool == .ellipseAngle ? ModelPoint(xMM: 0, yMM: 35) : outlinePoint, in: editor)
      }
      let draft = try #require(editor.canvasPresentation.pendingConstraintValueDraft)
      #expect(draft.allowsParameterReference == (tool != .ellipseAngle))
      hud.updateValueText(value)
      hud.commit()
      #expect(editor.canvasPresentation.pendingConstraintValueDraft == nil)
    }

    let updated = try #require(document.entities.first)
    guard case .ellipse(let ellipse) = updated.geometry else {
      Issue.record("寸法変更後に楕円が見つかりません")
      return
    }
    #expect(abs(ellipse.firstRadiusMM - 30) < 0.001)
    #expect(ellipse.secondRadiusMM == 35)
    #expect(abs(ellipse.angleRad - 3 * .pi / 4) < 0.001)

    menu.activateTool(.select)
    let firstAxis = try #require(
      document.constraints.first {
        $0.rawKind == CanvasTool.ellipseFirstAxis.constraintKind
      })
    // Separate the labels so both can be hit at this zoom level.
    editor.actions.canvas.moveDimensionConstraintAnnotation(
      constraintID: firstAxis.id, delta: .init(xMM: 25, yMM: 20), labelOnly: false)
    try withCanvas(in: editor) { canvas, _ in
      let pageRect = canvas.pageRect(in: canvas.bounds)
      for tool in [CanvasTool.ellipseFirstAxis, .ellipseSecondAxis] {
        let constraint = try #require(
          document.constraints.first { $0.rawKind == tool.constraintKind })
        let geometry = try #require(
          canvas.canvasProjection.dimensionConstraints.first {
            $0.id == constraint.id
          })
        let start = try #require(geometry.startMM)
        let end = try #require(geometry.endMM)
        let label = try #require(canvas.dimensionLabel(for: constraint))
        let annotation = canvas.dimensionConstraintDisplayAnnotation(for: constraint.id)
        let layout = try #require(
          canvas.measurementLineLayout(
            from: start, to: end, label: label, labelOffsetMM: annotation.labelOffsetMM,
            overallOffsetMM: annotation.overallOffsetMM, in: pageRect))
        let labelPoint = CGPoint(x: layout.labelRect.midX, y: layout.labelRect.midY)
        let labelHit = canvas.dimensionConstraintAnnotationHit(at: labelPoint, in: pageRect)
        #expect(labelHit?.constraint.id == constraint.id)
        #expect(labelHit?.labelOnly == true)

        let lineHit = canvas.dimensionConstraintAnnotationHit(at: layout.shiftedStart, in: pageRect)
        #expect(lineHit?.constraint.id == constraint.id)
        #expect(lineHit?.labelOnly == false)
      }
    }
    menu.exportPDFPanel()
    editor.actions.output.confirmOutputRequest(saveURL: pdf)
    let output = try #require(PDFDocument(url: pdf))
    #expect(output.pageCount == 1)
    let pdfData = try Data(contentsOf: pdf)
    #expect(String(decoding: pdfData, as: UTF8.self).contains("h S"))
  }

  @Test("円弧の両端を線分にスナップし、一致拘束付きで確定する")
  func snappedArcConnectsChord() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let document = editor.actions.document
    let factory = DocumentCommandFactory()
    let left = ModelPoint(xMM: -20, yMM: 0)
    let right = ModelPoint(xMM: 20, yMM: 0)
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(true)
    canvas.activateTool(.line)
    try click(left, in: editor)
    try click(right, in: editor)
    let chord = try #require(document.entities.first)
    let baselineConstraints = document.constraints
    canvas.activateTool(.arc)
    try click(.init(xMM: 3, yMM: 33), in: editor)
    try click(left, in: editor)
    for point in [
      ModelPoint(xMM: -40, yMM: 33), .init(xMM: 0, yMM: 72), .init(xMM: 42, yMM: 33),
    ] {
      canvas.handleCanvasHover(point)
    }
    try click(right, in: editor)
    let arc = try #require(document.entities.first { $0.kind == .arc })
    #expect(document.constraints.filter { $0.rawKind == "coincident" }.count == 2)
    guard case .arc(let center, _, _, let sweep) = arc.geometry else { return }
    #expect(abs(center.xMM) < 1e-7)
    #expect(abs(sweep) > .pi)
    editor.actions.uiBindings.menu.undo()
    #expect(document.entities.count == 1)
    #expect(document.constraints == baselineConstraints)
    editor.actions.uiBindings.menu.redo()
    #expect(document.entities.count == 2)
    #expect(document.constraints.count == baselineConstraints.count + 2)
    try #require(
      document.executeDocumentCommand(
        factory.makeAddConstraintCommand(
          kind: "radius", displayName: "半径",
          targets: [CoreConstraintTarget.entity(arc.id).jsonObject],
          value: ["fixedMm": 42])))
    let updated = try #require(document.entities.first { $0.id == arc.id })
    guard case .arc(let updatedCenter, let radius, let start, let updatedSweep) = updated.geometry
    else { return }
    #expect(abs(radius - 42) < 1e-7)
    let leftEnd = updatedCenter.translatedBy(dxMM: radius * cos(start), dyMM: radius * sin(start))
    let rightEnd = updatedCenter.translatedBy(
      dxMM: radius * cos(start + updatedSweep), dyMM: radius * sin(start + updatedSweep))
    let updatedChord = try #require(document.entities.first { $0.id == chord.id })
    guard case .line(let chordStart, let chordEnd, _) = updatedChord.geometry else { return }
    #expect(CanvasInteractionFeature.distance(leftEnd, chordStart) < 1e-7)
    #expect(CanvasInteractionFeature.distance(rightEnd, chordEnd) < 1e-7)
  }

  @Test("底と側面に同数の穴を置き、別々のパーツに保存する")
  func pairedStitchCountOnCircleAndLine() throws {
    let editor = AppCoordinator(desktopEnvironment: TestDesktop())
    let canvas = editor.actions.canvas
    let document = editor.actions.document
    let factory = DocumentCommandFactory()
    editor.workspacePreferences.setGridSnapEnabled(false)
    editor.workspacePreferences.setPointSnapEnabled(false)

    let radius = 120 / (2 * Double.pi)
    let center = ModelPoint(xMM: 0, yMM: -35)
    let join = center.translatedBy(dxMM: radius, dyMM: 0)
    canvas.activateTool(.circle)
    try click(center, in: editor)
    try click(join, in: editor)
    let circleID = try #require(document.entities.last?.id)
    try #require(
      document.executeDocumentCommand(
        factory.makeCreatePartCommand(name: "底", entityIDs: [circleID])))

    let start = ModelPoint(xMM: -66, yMM: 20)
    let end = ModelPoint(xMM: 66, yMM: 20)
    canvas.activateTool(.rectangle)
    try click(start, in: editor)
    try click(end.translatedBy(dxMM: 0, dyMM: 10), in: editor)
    try #require(
      document.executeDocumentCommand(
        factory.makeCreatePartCommand(
          name: "側面",
          entityIDs: document.entities
            .filter { $0.id != circleID }.map(\.id))))

    canvas.activateTool(.stitchGuide)
    canvas.startPairedStitchPlacement()
    try click(join, in: editor)
    try click(join, in: editor)
    try click(.init(xMM: 0, yMM: 20), in: editor)
    try click(start, in: editor)
    try click(end, in: editor)
    let preview = try #require(canvas.leatherPatternPreview)
    #expect(preview.canCommit)
    #expect(preview.points.count == 60)
    #expect(preview.message.contains("4 mm"))
    #expect(preview.message.contains("4.4 mm"))
    #expect(abs(preview.points[30].xMM + 63.8) < 1e-6)
    #expect(abs(preview.points[59].xMM - 63.8) < 1e-6)
    canvas.reverseLeatherDirection(1)
    let reversed = try #require(canvas.leatherPatternPreview)
    #expect(CanvasInteractionFeature.distance(reversed.points[30], preview.points[59]) < 1e-6)
    canvas.commitLeatherPattern()
    #expect(document.parts.map { $0.entityIDs.count } == [2, 5])
    let guides = document.entities.compactMap { entity -> [ModelPoint]? in
      guard case .stitchGuide(let holes, _) = entity.geometry else { return nil }
      return holes
    }
    #expect(guides.map(\.count) == [30, 30])
    editor.actions.uiBindings.menu.undo()
    #expect(document.parts.map { $0.entityIDs.count } == [1, 4])
    editor.actions.uiBindings.menu.redo()
    #expect(document.parts.map { $0.entityIDs.count } == [2, 5])
  }

  private func click(
    _ target: ModelPoint, in editor: AppCoordinator, modifiers: NSEvent.ModifierFlags = [],
    checkSnap: ((ModelPoint?) throws -> Void)? = nil
  ) throws {
    try withCanvas(in: editor) { canvas, window in
      let point = canvas.canvasPoint(for: target, in: canvas.pageRect(in: canvas.bounds))
      let inWindow = canvas.convert(point, to: nil)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(
          NSEvent.mouseEvent(
            with: type, location: inWindow, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: 1))
        switch type {
        case .leftMouseDown:
          canvas.mouseDown(with: event)
          try checkSnap?(canvas.interactionSnapshot().snapIndicatorPoint)
        default: canvas.mouseUp(with: event)
        }
      }
    }
  }

  private func withCanvas(
    in editor: AppCoordinator,
    interact: (LeatherCanvasView, NSWindow) throws -> Void
  ) throws {
    let props = WorkspaceViewPropsFactory(
      actions: editor.actions, inspectorPresentation: editor.inspectorPresentation,
      canvasPresentation: editor.canvasPresentation)
    let state = props.workspaceViewState
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 560)
    let hosted = NSHostingView(
      rootView: CADCanvas(
        renderInput: state.canvasRenderInput, interactionInput: state.canvasInteractionInput,
        actions: props.workspaceViewActions.canvasActionGroups))
    hosted.frame = bounds
    let window = NSWindow(
      contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = hosted
    defer { window.close() }
    hosted.layoutSubtreeIfNeeded()

    let canvas = try #require(findCanvas(in: hosted))
    try interact(canvas, window)
  }

  private func findCanvas(in view: NSView) -> LeatherCanvasView? {
    if let canvas = view as? LeatherCanvasView { return canvas }
    return view.subviews.lazy.compactMap { self.findCanvas(in: $0) }.first
  }
}

private struct TestDesktop: DesktopEnvironmentAdapting {
  var openURL: URL?
  var saveURL: URL?
  var pdfURL: URL?
  let appVersion = "test"
  func promptForOpenProjectURL() -> URL? { openURL }
  func promptForSaveProjectURL(documentName: String) -> URL? { saveURL }
  func promptForSavePDFURL(documentName: String) -> URL? { pdfURL }
  func revealInFinder(_ url: URL) {}
}

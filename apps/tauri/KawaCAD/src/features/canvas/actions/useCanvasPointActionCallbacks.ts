import { useCallback, useRef } from "react";
import type * as React from "react";
import { appStrings } from "@/localization";
import {
  arcPlacementEndPoint,
  allowsDerivedTarget,
  coreConstraintTarget,
  controlPointEntityId,
  constraintTargetEntityId,
  geometryOf,
  hitConstraintMarker,
  hitConstraintTarget,
  hitEntity,
  hitFreeText,
  hitProjectedAnnotation,
  hitProjectedAnnotationDetail,
  hitProjectedPoint,
  preferredConstraintTarget,
  preferredEntitySelectionHit,
  supportsOffsetTarget,
  type ConstraintTarget,
  type PointMm,
} from "@/features/canvas/domain/cad";
import { hitDerivedRadiusControl } from "@/features/canvas/selectors/canvasProjection";
import type { CanvasProjection, State } from "@/shared/domain/coreWireTypes";
import {
  assistLine,
  constraintTools,
  displayValue,
  drawingTools,
  fixedValue,
  id,
  measurementKinds,
  targetCount,
  toolNames as names,
} from "@/features/canvas/domain/workspaceTools";
import type { DerivedValue } from "@/features/constraints/components/DerivedValueDialog";
import type { Part } from "@/shared/domain/coreWireTypes";
import type { CanvasPresentation } from "@/features/canvas/state/useCanvasPresentation";

function partIDForDraggedEntities(state: State, entityIDs: string[]): string | undefined {
  const candidates = state.parts.filter((part) =>
    entityIDs.every((entityID) => {
      if (part.entityIds.includes(entityID)) return true;
      const metadata = state.drawingEntityMetadata.find((item) => item.entityId === entityID);
      return metadata?.derivedElementId ? part.derivedElementIds.includes(metadata.derivedElementId) : false;
    }),
  );
  return candidates.length === 1 ? candidates[0].id : undefined;
}

type CanvasPointActionDependencies = Pick<
  CanvasPresentation,
  | "tool"
  | "viewport"
  | "cursorPoint"
  | "roundDiameter"
  | "roundKind"
  | "activeLayer"
  | "pendingTargets"
  | "pendingDerivedValue"
  | "draft"
  | "setPendingTargets"
  | "setPendingDerivedValue"
  | "setDraft"
  | "setSnapSuppressed"
  | "setDragDuplicating"
  | "pan"
  | "measurementMove"
  | "dimensionMove"
  | "freeTextMove"
  | "controlMove"
  | "move"
  | "marquee"
  | "setCursorPoint"
  | "lineStartSnap"
  | "lineChainOrigin"
  | "arcSweepAngle"
  | "selected"
  | "setSelected"
  | "setSelectedFreeTextId"
  | "setSelectedConstraintId"
  | "setSelectedMeasurementId"
  | "setSelectedStitchStartPointId"
> & {
  state: State | undefined;
  visibleEntities: import("@/features/canvas/domain/cad").RawEntity[];
  canvasProjection: CanvasProjection;
  measurementLabels: Record<string, string>;
  measurementLabelOffsets: Record<string, PointMm>;
  measurementArcCounterclockwise: Record<string, boolean>;
  dimensionLabels: Record<string, string>;
  dimensionLabelOffsets: Record<string, PointMm>;
  dimensionArcCounterclockwise: Record<string, boolean>;
  command: (kind: string, payload: unknown, success: string) => Promise<State | undefined>;
  setMessage: (message: string) => void;
  clearCanvasPreview: () => void;
  settingPartOriginId: string | undefined;
  clearPartOriginSelection: () => void;
  beginFreeTextEdit: (id: string) => void;
  clearInspectorSelectedPart: () => void;
  activeStyleId: string | null;
  snapWithTarget: (point: PointMm, enabled: boolean) => { point: PointMm; target?: ConstraintTarget };
  addGesture: (
    gesture: Record<string, unknown>,
    constraints?: Record<string, unknown>,
    entityId?: string,
  ) => Promise<State | undefined>;
  applyConstraint: (
    candidate: import("@/features/canvas/domain/canvasDomainModels").Tool,
    targets: ConstraintTarget[],
    hudPosition?: { x: number; y: number },
  ) => Promise<void>;
  applyMeasurement: (
    candidate: import("@/features/canvas/domain/canvasDomainModels").Tool,
    targets: ConstraintTarget[],
  ) => Promise<void>;
  applyDerived: (
    candidate: import("@/features/canvas/domain/canvasDomainModels").Tool,
    ids: string[],
    previous?: import("@/features/canvas/state/useCanvasPresentation").PendingDerivedValue,
    clickPoint?: PointMm,
    hudPosition?: { x: number; y: number },
  ) => Promise<void>;
  useSelectedTargets: (
    candidate: import("@/features/canvas/domain/canvasDomainModels").Tool,
    ids: Set<string>,
    clickPoint?: PointMm,
    hudPosition?: { x: number; y: number },
  ) => void;
};

export function useCanvasPointActionCallbacks(dependencies: CanvasPointActionDependencies) {
  const {
    state,
    command,
    tool,
    selected,
    pendingTargets,
    pendingDerivedValue,
    visibleEntities,
    viewport,
    canvasProjection,
    measurementLabels,
    measurementLabelOffsets,
    measurementArcCounterclockwise,
    dimensionLabels,
    dimensionLabelOffsets,
    dimensionArcCounterclockwise,
    draft,
    cursorPoint,
    roundDiameter,
    roundKind,
    activeLayer,
    activeStyleId,
    settingPartOriginId,
    clearPartOriginSelection,
    setSelected,
    setSelectedFreeTextId,
    setSelectedConstraintId,
    setSelectedMeasurementId,
    setSelectedStitchStartPointId,
    beginFreeTextEdit,
    clearInspectorSelectedPart,
    setMessage,
    setSnapSuppressed,
    setDragDuplicating,
    setPendingTargets,
    setPendingDerivedValue,
    setDraft,
    setCursorPoint,
    lineStartSnap,
    lineChainOrigin,
    arcSweepAngle,
    pan,
    measurementMove,
    dimensionMove,
    freeTextMove,
    controlMove,
    move,
    marquee,
    clearCanvasPreview,
    snapWithTarget,
    addGesture,
    applyConstraint,
    applyMeasurement,
    applyDerived,
    useSelectedTargets,
  } = dependencies;

  const lineCreationPending = useRef(false);

  const handleCanvasPoint = useCallback(
    (event: React.PointerEvent<HTMLCanvasElement>, original: PointMm) => {
      if (tool === "line" && lineCreationPending.current) return;
      if (!state || state.viewMode === "outputPreview") return;
      if (event.button === 1) {
        pan.current = { screen: { x: event.clientX, y: event.clientY }, viewport };
        event.currentTarget.setPointerCapture(event.pointerId);
        return;
      }
      if (event.button !== 0) return;
      setSnapSuppressed(event.ctrlKey);
      setDragDuplicating(Boolean(event.altKey && move.current));
      const placement = snapWithTarget(original, !event.ctrlKey);
      const point = placement.point;
      if (settingPartOriginId) {
        void command("setPartPosition", { partId: settingPartOriginId, position: point }, appStrings.app.partOriginSet);
        clearPartOriginSelection();
        return;
      }
      const hit = hitEntity(point, visibleEntities, viewport);
      if (tool === "select") {
        const measurementHit = hitProjectedAnnotationDetail(
          point,
          canvasProjection.measurementAnnotations.map((item) => ({
            ...item,
            arcCounterclockwise: measurementArcCounterclockwise[item.id],
          })),
          viewport,
          measurementLabels,
          measurementLabelOffsets,
        );
        if (measurementHit) {
          measurementMove.current = { id: measurementHit.id, start: point, labelOnly: measurementHit.labelOnly };
          setSelected(new Set());
          setSelectedFreeTextId(undefined);
          setSelectedConstraintId(undefined);
          setSelectedMeasurementId(measurementHit.id);
          setSelectedStitchStartPointId(undefined);
          clearInspectorSelectedPart();
          setMessage(appStrings.status.measurementSelected);
          event.currentTarget.setPointerCapture(event.pointerId);
          return;
        }
        const dimensionHit = hitProjectedAnnotationDetail(
          point,
          canvasProjection.dimensionConstraints.map((item) => ({
            ...item,
            arcCounterclockwise: dimensionArcCounterclockwise[item.id],
          })),
          viewport,
          dimensionLabels,
          dimensionLabelOffsets,
        );
        if (dimensionHit) {
          dimensionMove.current = { constraintId: dimensionHit.id, start: point, labelOnly: dimensionHit.labelOnly };
          setSelected(new Set());
          setSelectedFreeTextId(undefined);
          setSelectedConstraintId(dimensionHit.id);
          setSelectedMeasurementId(undefined);
          setSelectedStitchStartPointId(undefined);
          clearInspectorSelectedPart();
          setMessage(appStrings.status.dimensionConstraintSelected);
          event.currentTarget.setPointerCapture(event.pointerId);
          return;
        }
        // Geometry controls and bodies must win over a nearby constraint marker.
        // Otherwise a marker label can intercept a normal selection or drag.
        const controlTarget = hitConstraintTarget(point, visibleEntities, viewport);
        const markerControlEntity =
          controlTarget && "controlPoint" in controlTarget
            ? visibleEntities.find((entity) => entity.id === controlPointEntityId(controlTarget.controlPoint))
            : undefined;
        const markerIsPointControl = geometryOf(markerControlEntity ?? { id: "", kind: {} })?.tag === "point";
        const geometryHit = Boolean(hit) && !markerIsPointControl;
        const constraintId =
          geometryHit || (controlTarget && "controlPoint" in controlTarget && !markerIsPointControl)
            ? undefined
            : hitConstraintMarker(point, canvasProjection.constraintMarkers, viewport);
        if (constraintId) {
          setSelected(new Set());
          setSelectedFreeTextId(undefined);
          setSelectedConstraintId(constraintId);
          setSelectedMeasurementId(undefined);
          setSelectedStitchStartPointId(undefined);
          clearInspectorSelectedPart();
          setMessage(appStrings.status.constraintSelected);
          return;
        }
        const stitchStartPointId = hitProjectedPoint(point, canvasProjection.stitchStartPoints, viewport);
        if (stitchStartPointId) {
          setSelected(new Set());
          setSelectedFreeTextId(undefined);
          setSelectedConstraintId(undefined);
          setSelectedMeasurementId(undefined);
          setSelectedStitchStartPointId(stitchStartPointId);
          clearInspectorSelectedPart();
          setMessage(appStrings.status.stitchStartPointSelected);
          return;
        }
        const freeTextId = hitFreeText(point, state.freeTexts);
        if (freeTextId) {
          freeTextMove.current = { id: freeTextId, start: point };
          setSelected(new Set());
          setSelectedFreeTextId(freeTextId);
          setSelectedConstraintId(undefined);
          setSelectedMeasurementId(undefined);
          setSelectedStitchStartPointId(undefined);
          clearInspectorSelectedPart();
          setMessage(appStrings.status.textSelected);
          event.currentTarget.setPointerCapture(event.pointerId);
          return;
        }
        setSelectedFreeTextId(undefined);
        setSelectedConstraintId(undefined);
        setSelectedMeasurementId(undefined);
        setSelectedStitchStartPointId(undefined);
        clearInspectorSelectedPart();
        const selectionHit = preferredEntitySelectionHit(point, visibleEntities, viewport, selected);
        const radiusControl = hitDerivedRadiusControl(
          point,
          visibleEntities,
          state.drawingEntityMetadata,
          viewport,
          state.derivedElements,
        );
        if (radiusControl) {
          controlMove.current = { target: radiusControl };
          if ("controlPoint" in radiusControl)
            setSelected(new Set([controlPointEntityId(radiusControl.controlPoint)!]));
          event.currentTarget.setPointerCapture(event.pointerId);
          setMessage(appStrings.status.dragFilletRadius);
          return;
        }
        const control = hitConstraintTarget(point, visibleEntities, viewport);
        const controlEntity =
          control && "controlPoint" in control
            ? visibleEntities.find((item) => item.id === controlPointEntityId(control.controlPoint))
            : undefined;
        const isPointControl = geometryOf(controlEntity ?? { id: "", kind: {} })?.tag === "point";
        if (control && "controlPoint" in control && !isPointControl) {
          controlMove.current = { target: control };
          setSelected(new Set([controlPointEntityId(control.controlPoint)!]));
          event.currentTarget.setPointerCapture(event.pointerId);
          setMessage(appStrings.status.dragControlPoint);
          return;
        }
        if (selectionHit && selected.has(selectionHit) && !event.shiftKey) {
          const ids = [...selected];
          move.current = { start: point, ids, partId: partIDForDraggedEntities(state, ids) };
          event.currentTarget.setPointerCapture(event.pointerId);
          return;
        }
        if (selectionHit)
          setSelected((current) =>
            event.shiftKey
              ? new Set(
                  current.has(selectionHit)
                    ? [...current].filter((item) => item !== selectionHit)
                    : [...current, selectionHit],
                )
              : new Set([selectionHit]),
          );
        else {
          marquee.current = point;
          setDragDuplicating(false);
          setSelected(event.shiftKey ? selected : new Set());
          event.currentTarget.setPointerCapture(event.pointerId);
        }
        return;
      }
      if (!drawingTools.has(tool)) {
        if (constraintTools.has(tool) || measurementKinds[tool]) {
          const target = preferredConstraintTarget(point, visibleEntities, viewport, tool, pendingTargets);
          if (!target) {
            setMessage(appStrings.status.clickToolTarget(names[tool]));
            return;
          }
          const entityId = constraintTargetEntityId(target);
          const entity = visibleEntities.find((item) => item.id === entityId);
          if (!allowsDerivedTarget(tool, entity) || (tool === "offset" && !supportsOffsetTarget(entity))) {
            setMessage(appStrings.status.derivedTargetUnsupported(names[tool]));
            return;
          }
          const next = [...pendingTargets, target];
          const required = targetCount[tool] ?? 1;
          setSelected((current) => new Set([...current, entityId]));
          setPendingTargets(next);
          if (next.length < required) {
            setMessage(appStrings.status.remainingTargets(names[tool], required - next.length));
            return;
          }
          if (constraintTools.has(tool)) void applyConstraint(tool, next, { x: event.clientX, y: event.clientY });
          else void applyMeasurement(tool, next);
          return;
        }
        if (!hit) {
          setMessage(appStrings.status.clickToolTarget(names[tool]));
          return;
        }
        const entity = visibleEntities.find((item) => item.id === hit);
        if (!allowsDerivedTarget(tool, entity) || (tool === "offset" && !supportsOffsetTarget(entity))) {
          setMessage(appStrings.status.derivedTargetUnsupported(names[tool]));
          return;
        }
        const next = new Set(
          tool === "fillet" && pendingDerivedValue?.candidate === "fillet"
            ? pendingDerivedValue.preflight.sourceEntityIds
            : selected,
        );
        next.add(hit);
        setSelected(next);
        if (tool === "fillet" && pendingDerivedValue?.candidate === "fillet")
          void applyDerived("fillet", [...next], pendingDerivedValue, undefined, {
            x: event.clientX,
            y: event.clientY,
          });
        else
          useSelectedTargets(tool, next, tool === "offset" ? point : undefined, {
            x: event.clientX,
            y: event.clientY,
          });
        return;
      }
      if (tool === "point") {
        void addGesture({ kind: "point", position: point });
        return;
      }
      if (tool === "roundHole") {
        if (!Number.isFinite(roundDiameter) || roundDiameter <= 0) {
          setMessage(appStrings.app.invalidRoundHoleDiameter);
          return;
        }
        void command(
          "createRoundHole",
          {
            id: id("round-hole"),
            entityId: id("entity"),
            center: point,
            diameterMm: roundDiameter,
            roundHoleKind: roundKind,
            layerId: activeLayer || null,
            styleId: activeStyleId,
          },
          appStrings.app.roundHoleCreated,
        );
        return;
      }
      if (tool === "stitchStartPoint") {
        void command(
          "placeStitchStartPoint",
          { id: id("stitch-start"), position: point, candidateTargetIds: hit ? [hit] : [], maxDistanceMm: 3 },
          appStrings.app.stitchStartPointPlaced,
        );
        return;
      }
      if (tool === "freeText") {
        const freeTextId = id("free-text");
        void command(
          "addFreeText",
          { id: freeTextId, content: appStrings.app.annotation, positionMm: point, fontSizeMm: 4.0 },
          appStrings.app.textAdded,
        ).then((next) => {
          if (!next?.freeTexts.some((item) => item.id === freeTextId)) return;
          setSelected(new Set());
          setSelectedFreeTextId(freeTextId);
          setSelectedConstraintId(undefined);
          setSelectedMeasurementId(undefined);
          setSelectedStitchStartPointId(undefined);
          clearInspectorSelectedPart();
          beginFreeTextEdit(freeTextId);
        });
        return;
      }
      const points = [...draft, point];
      const required = tool === "arc" ? 3 : 2;
      if (points.length < required) {
        if (tool === "line") {
          lineStartSnap.current = placement.target;
          lineChainOrigin.current = point;
        } else if (tool === "rectangle") lineStartSnap.current = placement.target;
        setDraft(points);
        if (tool === "arc") {
          arcSweepAngle.current = undefined;
          setMessage(points.length === 1 ? appStrings.status.arcStartPoint : appStrings.status.arcEndPoint);
        } else setMessage(appStrings.status.specifyNextPoint(names[tool]));
        return;
      }
      if (tool === "rectangle") {
        const [start, end] = points;
        if (Math.abs(start.xMm - end.xMm) <= 0.0001 || Math.abs(start.yMm - end.yMm) <= 0.0001) {
          setMessage(appStrings.status.rectangleRequiresArea);
          return;
        }
        const corners = [start, { xMm: end.xMm, yMm: start.yMm }, end, { xMm: start.xMm, yMm: end.yMm }];
        const entityIds = corners.map(() => id("entity"));
        const snap = (target: ConstraintTarget | undefined) =>
          target ? { constraintId: id("constraint:coincident"), target: coreConstraintTarget(target) } : undefined;
        const controls = (entityId: string, point: "start" | "end") => ({
          constraintId: id("constraint:coincident"),
          target: { controlPoint: { entity_id: entityId, point } },
        });
        const commands = corners.map((corner, index) => ({
          kind: "createEntityFromGesture",
          payload: {
            id: entityIds[index],
            layerId: activeLayer || null,
            styleId: activeStyleId,
            gesture: {
              kind: "line",
              start: corner,
              end: corners[(index + 1) % 4],
              centerLine: false,
              axis: index % 2 === 0 ? "horizontal" : "vertical",
            },
            startSnap: index === 0 ? snap(lineStartSnap.current) : controls(entityIds[index - 1], "end"),
            endSnap: index === 1 ? snap(placement.target) : index === 3 ? controls(entityIds[0], "start") : undefined,
            axisConstraintId: id(`constraint:${index % 2 === 0 ? "horizontal" : "vertical"}`),
          },
        }));
        setDraft([]);
        lineStartSnap.current = undefined;
        void command("compound", commands, appStrings.app.entityCreated(names.rectangle));
      } else if (tool === "circle") {
        setDraft([]);
        void addGesture({ kind: "circle", center: points[0], radiusPoint: points[1] });
      } else if (tool === "arc") {
        const placement = arcPlacementEndPoint(points[0], points[1], point, arcSweepAngle.current, event.shiftKey);
        if (!placement) {
          setMessage(appStrings.status.arcEndAngleInvalid);
          return;
        }
        setDraft([]);
        arcSweepAngle.current = undefined;
        void addGesture({
          kind: "arc",
          center: points[0],
          start: points[1],
          end: placement.point,
          sweepReferenceRad: placement.sweepAngleRad,
        });
      } else {
        if (tool !== "line") setDraft([]);
        const axis =
          tool === "horizontalCenterLine" ? "horizontal" : tool === "verticalCenterLine" ? "vertical" : undefined;
        const assisted =
          tool === "line"
            ? assistLine(points[0], points[1], Boolean(event.shiftKey), placement.target)
            : { point: points[1], axis };
        const lineAxis = axis ?? assisted.axis;
        const makeSnap = (target: ConstraintTarget | undefined) =>
          target ? { constraintId: id("constraint:coincident"), target: coreConstraintTarget(target) } : undefined;
        const lineEntityId = tool === "line" ? id("entity") : undefined;
        const chainOrigin = lineChainOrigin.current;
        if (tool === "line") lineCreationPending.current = true;
        void addGesture(
          {
            kind: "line",
            start: points[0],
            end: assisted.point,
            centerLine: tool !== "line",
            ...(lineAxis ? { axis: lineAxis } : {}),
          },
          tool === "line"
            ? {
                startSnap: makeSnap(lineStartSnap.current),
                endSnap: makeSnap(placement.target),
                ...(lineAxis ? { axisConstraintId: id(`constraint:${lineAxis}`) } : {}),
              }
            : {},
          lineEntityId,
        )
          .then((next) => {
            if (tool !== "line" || !next || !chainOrigin || lineChainOrigin.current !== chainOrigin) return;
            if (Math.hypot(assisted.point.xMm - chainOrigin.xMm, assisted.point.yMm - chainOrigin.yMm) < 0.0001) {
              setDraft([]);
              lineChainOrigin.current = undefined;
              lineStartSnap.current = undefined;
            } else {
              setDraft([assisted.point]);
              lineStartSnap.current = { controlPoint: { entityId: lineEntityId!, point: "end" } };
              setMessage(appStrings.status.specifyNextPoint(names.line));
            }
          })
          .finally(() => {
            lineCreationPending.current = false;
          });
        if (tool !== "line") lineStartSnap.current = undefined;
      }
    },
    [
      activeLayer,
      activeStyleId,
      addGesture,
      applyConstraint,
      applyDerived,
      applyMeasurement,
      canvasProjection,
      command,
      draft,
      dimensionLabelOffsets,
      dimensionLabels,
      measurementLabelOffsets,
      measurementLabels,
      pendingDerivedValue,
      pendingTargets,
      roundDiameter,
      roundKind,
      selected,
      settingPartOriginId,
      snapWithTarget,
      state,
      tool,
      useSelectedTargets,
      viewport,
      visibleEntities,
      setDragDuplicating,
      beginFreeTextEdit,
      clearInspectorSelectedPart,
      setSelected,
      setSelectedConstraintId,
      setSelectedFreeTextId,
      setSelectedMeasurementId,
      setSelectedStitchStartPointId,
      setSnapSuppressed,
    ],
  );

  return { handleCanvasPoint };
}

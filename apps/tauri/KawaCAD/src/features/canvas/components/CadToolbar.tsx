import {
  CircleEllipsis,
  Check,
  Crosshair,
  File,
  Grid3X3,
  Maximize2,
  PanelRight,
  PanelLeft,
  RectangleHorizontal,
  RectangleVertical,
  ZoomIn,
  ZoomOut,
} from "lucide-react";
import { useState } from "react";
import type { ReactNode } from "react";
import { ToolIcon } from "@/features/canvas/components/ToolIcon";
import { accessibilityIdentifiers } from "@/shared/accessibility/accessibilityIdentifiers";
import { appStrings } from "@/localization";
import { canvasMetrics } from "@/features/canvas/domain/canvasMetrics";
import type { CanvasViewMode, ConstraintStatus, Tool } from "@/features/canvas/domain/canvasDomainModels";
import { gridSpacingOptions, type Viewport } from "@/features/canvas/domain/cad";

type Props = {
  tool: Tool;
  layers: Array<{ id: string; name: string }>;
  activeLayer: string;
  viewMode: CanvasViewMode;
  zoomPercent: number;
  gridVisible: boolean;
  gridSpacingMm: number;
  a4Visible: boolean;
  a4Landscape: boolean;
  snapEnabled: boolean;
  pointSnapEnabled: boolean;
  onLayerChange: (id: string) => void;
  onViewModeChange: (mode: CanvasViewMode) => void;
  onViewportChange: (next: Viewport | ((current: Viewport) => Viewport)) => void;
  onGridChange: (value: boolean) => void;
  onGridSpacingChange: (value: number) => void;
  onA4Change: (value: boolean) => void;
  onA4LandscapeChange: (value: boolean) => void;
  onSnapChange: (value: boolean) => void;
  onPointSnapChange: (value: boolean) => void;
  toolPaletteVisible: boolean;
  inspectorVisible?: boolean;
  onToggleInspector: () => void;
  onToggleTools: () => void;
};

export function aggregateConstraintStatus(statuses: string[]): ConstraintStatus {
  const normalizedStatuses = statuses.map((status) => {
    if (status === "satisfied") return "fullyConstrained";
    if (status === "unsatisfied") return "underConstrained";
    return status;
  });
  if (!normalizedStatuses.length) return "unknown";
  if (normalizedStatuses.includes("conflicting")) return "conflicting";
  if (normalizedStatuses.includes("overConstrained")) return "overConstrained";
  if (normalizedStatuses.every((status) => status === "fullyConstrained")) return "fullyConstrained";
  if (normalizedStatuses.includes("underConstrained")) return "underConstrained";
  return "unknown";
}

const labels = appStrings.toolNames;

type ToggleButtonProps = {
  label: string;
  testId: string;
  pressed: boolean;
  onPressedChange: (value: boolean) => void;
  children: ReactNode;
};

function ToggleButton({ label, testId, pressed, onPressedChange, children }: ToggleButtonProps) {
  return (
    <button
      className={`toolbar-icon-button toolbar-toggle${pressed ? " active" : ""}`}
      type="button"
      data-testid={testId}
      aria-label={label}
      aria-pressed={pressed}
      title={label}
      onClick={() => onPressedChange(!pressed)}
    >
      {children}
      {pressed && <Check className="toolbar-toggle-state-mark" size={9} strokeWidth={3} aria-hidden="true" />}
    </button>
  );
}

function SnapIcon({ children }: { children: ReactNode }) {
  return (
    <span className="toolbar-snap-icon">
      {children}
      <i aria-hidden="true" />
    </span>
  );
}

/** The toolbar renders one stable control tree; CSS container queries hide lower-priority controls by available width. */
export function CADToolbar({
  tool,
  layers,
  activeLayer,
  viewMode,
  zoomPercent,
  gridVisible,
  gridSpacingMm,
  a4Visible,
  a4Landscape,
  snapEnabled,
  pointSnapEnabled,
  onLayerChange,
  onViewModeChange,
  onViewportChange,
  onGridChange,
  onGridSpacingChange,
  onA4Change,
  onA4LandscapeChange,
  onSnapChange,
  onPointSnapChange,
  toolPaletteVisible,
  inspectorVisible = false,
  onToggleInspector,
  onToggleTools,
}: Props) {
  const [overflowOpen, setOverflowOpen] = useState(false);
  const zoomToFit = () => onViewportChange({ zoom: 1, panX: 0, panY: 0 });
  const zoomOut = () =>
    onViewportChange((value) => ({
      ...value,
      zoom: Math.max(canvasMetrics.zoomMinimum, value.zoom / 1.25),
    }));
  const zoomIn = () =>
    onViewportChange((value) => ({
      ...value,
      zoom: Math.min(canvasMetrics.zoomMaximum, value.zoom * 1.25),
    }));
  const toolPaletteLabel = toolPaletteVisible ? appStrings.accessibility.hideTools : appStrings.accessibility.showTools;

  return (
    <nav
      className="cad-toolbar"
      data-testid={accessibilityIdentifiers.componentToolbar}
      aria-label={appStrings.accessibility.cadToolbar}
    >
      <button
        className={`toolbar-icon-button toolbar-tools-button${toolPaletteVisible ? " active" : ""}`}
        type="button"
        data-testid={accessibilityIdentifiers.toolbarTools}
        onClick={onToggleTools}
        aria-label={toolPaletteLabel}
        aria-pressed={toolPaletteVisible}
        title={toolPaletteLabel}
      >
        <PanelLeft />
        <span className="toolbar-panel-label">{appStrings.app.toolDrawer}</span>
      </button>
      <span className="toolbar-divider toolbar-tool-palette-divider" aria-hidden="true" />
      <div className="toolbar-tool-cluster">
        <span className="toolbar-tool">
          <span className="toolbar-tool-icon">
            <ToolIcon tool={tool} size={18} />
          </span>
          {labels[tool]}
        </span>
      </div>
      <span className="toolbar-divider toolbar-primary-divider" aria-hidden="true" />
      <label className="toolbar-layer" data-testid={accessibilityIdentifiers.toolbarDrawingLayer}>
        {appStrings.toolbar.drawingLayer}
        <select value={activeLayer} onChange={(event) => onLayerChange(event.target.value)}>
          {layers.map((layer) => (
            <option key={layer.id} value={layer.id}>
              {layer.name}
            </option>
          ))}
        </select>
      </label>
      <span className="toolbar-metric">{appStrings.toolbarMetrics.zoom(zoomPercent)}</span>
      <div className="toolbar-control-group" aria-label={appStrings.accessibility.zoom}>
        <button
          className="toolbar-icon-button"
          type="button"
          data-testid={accessibilityIdentifiers.toolbarZoomToFit}
          aria-label={appStrings.toolbar.zoomToFit}
          title={appStrings.toolbar.zoomToFit}
          onClick={zoomToFit}
        >
          <Maximize2 />
        </button>
        <button
          className="toolbar-icon-button toolbar-zoom-secondary"
          type="button"
          data-testid={accessibilityIdentifiers.toolbarZoomOut}
          aria-label={appStrings.toolbar.zoomOut}
          title={appStrings.toolbar.zoomOut}
          onClick={zoomOut}
        >
          <ZoomOut />
        </button>
        <button
          className="toolbar-icon-button toolbar-zoom-secondary"
          type="button"
          data-testid={accessibilityIdentifiers.toolbarZoomIn}
          aria-label={appStrings.toolbar.zoomIn}
          title={appStrings.toolbar.zoomIn}
          onClick={zoomIn}
        >
          <ZoomIn />
        </button>
      </div>
      <div className="toolbar-control-group toolbar-display-toggles" aria-label={appStrings.accessibility.displayAids}>
        <ToggleButton
          label={appStrings.toolbar.grid}
          testId={accessibilityIdentifiers.toolbarGrid}
          pressed={gridVisible}
          onPressedChange={onGridChange}
        >
          <Grid3X3 />
        </ToggleButton>
        <ToggleButton
          label={appStrings.toolbar.a4Reference}
          testId={accessibilityIdentifiers.toolbarA4Reference}
          pressed={a4Visible}
          onPressedChange={onA4Change}
        >
          <File />
        </ToggleButton>
        <ToggleButton
          label={appStrings.toolbar.a4Landscape}
          testId={
            a4Landscape
              ? accessibilityIdentifiers.toolbarLandscapeOrientation
              : accessibilityIdentifiers.toolbarPortraitOrientation
          }
          pressed={a4Landscape}
          onPressedChange={onA4LandscapeChange}
        >
          {a4Landscape ? <RectangleHorizontal /> : <RectangleVertical />}
        </ToggleButton>
        <ToggleButton
          label={appStrings.toolbar.gridSnap}
          testId={accessibilityIdentifiers.toolbarGridSnap}
          pressed={snapEnabled}
          onPressedChange={onSnapChange}
        >
          <SnapIcon>
            <Grid3X3 />
          </SnapIcon>
        </ToggleButton>
        <ToggleButton
          label={appStrings.toolbar.pointSnap}
          testId={accessibilityIdentifiers.toolbarPointSnap}
          pressed={pointSnapEnabled}
          onPressedChange={onPointSnapChange}
        >
          <SnapIcon>
            <Crosshair />
          </SnapIcon>
        </ToggleButton>
      </div>
      <span className="toolbar-spacer" />
      <button
        className={`toolbar-icon-button toolbar-inspector-button${inspectorVisible ? " active" : ""}`}
        type="button"
        data-testid={accessibilityIdentifiers.toolbarInspector}
        onClick={onToggleInspector}
        aria-label={inspectorVisible ? appStrings.menu.item.inspectorHide : appStrings.accessibility.showInspector}
        aria-pressed={inspectorVisible}
        title={inspectorVisible ? appStrings.menu.item.inspectorHide : appStrings.accessibility.showInspector}
      >
        <PanelRight />
        <span className="toolbar-panel-label">{appStrings.app.inspectorDrawer}</span>
      </button>
      <div
        className="view-mode-segment"
        role="group"
        data-testid={accessibilityIdentifiers.toolbarViewMode}
        aria-label={appStrings.accessibility.viewMode}
      >
        <button
          type="button"
          className={viewMode === "editDisplay" ? "active" : ""}
          aria-pressed={viewMode === "editDisplay"}
          onClick={() => onViewModeChange("editDisplay")}
        >
          {appStrings.viewModeNames.editDisplay}
        </button>
        <button
          type="button"
          className={viewMode === "outputPreview" ? "active" : ""}
          aria-pressed={viewMode === "outputPreview"}
          onClick={() => onViewModeChange("outputPreview")}
        >
          {appStrings.viewModeNames.outputPreview}
        </button>
      </div>
      <div className="toolbar-overflow">
        <button
          className="toolbar-icon-button toolbar-overflow-button"
          type="button"
          data-testid={accessibilityIdentifiers.toolbarOverflow}
          aria-label={appStrings.accessibility.moreActions}
          aria-expanded={overflowOpen}
          title={appStrings.accessibility.moreActions}
          onClick={() => setOverflowOpen((value) => !value)}
        >
          <CircleEllipsis />
        </button>
        {overflowOpen && (
          <div className="toolbar-overflow-menu" role="menu">
            <div className="toolbar-overflow-secondary">
              <label className="toolbar-overflow-layer">
                {appStrings.toolbar.drawingLayer}
                <select value={activeLayer} onChange={(event) => onLayerChange(event.target.value)}>
                  {layers.map((layer) => (
                    <option key={layer.id} value={layer.id}>
                      {layer.name}
                    </option>
                  ))}
                </select>
              </label>
              <span className="toolbar-overflow-divider" aria-hidden="true" />
            </div>
            <label className="toolbar-overflow-layer">
              {appStrings.toolbar.gridSpacing}
              <select value={gridSpacingMm} onChange={(event) => onGridSpacingChange(Number(event.target.value))}>
                {gridSpacingOptions.map((spacing) => (
                  <option key={spacing} value={spacing}>
                    {spacing} mm
                  </option>
                ))}
              </select>
            </label>
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                zoomOut();
                setOverflowOpen(false);
              }}
            >
              {appStrings.toolbar.zoomOut}
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                zoomIn();
                setOverflowOpen(false);
              }}
            >
              {appStrings.toolbar.zoomIn}
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                onGridChange(!gridVisible);
                setOverflowOpen(false);
              }}
            >
              {appStrings.toolbar.grid}
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                onA4Change(!a4Visible);
                setOverflowOpen(false);
              }}
            >
              {appStrings.toolbar.a4Reference}
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                onA4LandscapeChange(!a4Landscape);
                setOverflowOpen(false);
              }}
            >
              {appStrings.toolbar.a4Landscape}
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                onSnapChange(!snapEnabled);
                setOverflowOpen(false);
              }}
            >
              {appStrings.toolbar.gridSnap}
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                onPointSnapChange(!pointSnapEnabled);
                setOverflowOpen(false);
              }}
            >
              {appStrings.toolbar.pointSnap}
            </button>
          </div>
        )}
      </div>
    </nav>
  );
}

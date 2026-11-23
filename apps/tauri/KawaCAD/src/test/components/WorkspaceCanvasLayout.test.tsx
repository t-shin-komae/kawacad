import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { WorkspaceCanvasLayout } from "@/features/workspace/components/WorkspaceCanvasLayout";

describe("compact inspector drawer", () => {
  afterEach(cleanup);

  it("opens from the toolbar even when the docked inspector preference is off", () => {
    render(
      <WorkspaceCanvasLayout
        mode="compact"
        inspectorOpen={false}
        compactDrawer="inspector"
        canvas={<div>canvas</div>}
        dockedInspector={<div>docked inspector</div>}
        compactToolDrawer={<div>tools</div>}
        compactInspectorDrawer={<div>compact inspector</div>}
        onDismissCompactDrawer={() => {}}
      />,
    );

    expect(screen.getByText("compact inspector")).toBeInTheDocument();
    expect(screen.queryByText("docked inspector")).not.toBeInTheDocument();
  });
});

import { beforeEach, describe, expect, it } from "vitest";
import { workspacePreferencesAdapter } from "@/adapters/workspacePreferencesAdapter";

describe("workspace tool palette visibility", () => {
  beforeEach(() => window.localStorage.clear());

  it("defaults to visible and persists a hidden palette", () => {
    expect(workspacePreferencesAdapter.loadToolPaletteVisible()).toBe(true);

    workspacePreferencesAdapter.saveToolPaletteVisible(false);

    expect(workspacePreferencesAdapter.loadToolPaletteVisible()).toBe(false);
    expect(window.localStorage.getItem("leather.layout.toolPaletteVisible")).toBe("false");
  });

  it("removes the preference when the palette is visible or reset", () => {
    workspacePreferencesAdapter.saveToolPaletteVisible(false);
    workspacePreferencesAdapter.saveToolPaletteVisible(true);
    expect(window.localStorage.getItem("leather.layout.toolPaletteVisible")).toBeNull();

    workspacePreferencesAdapter.saveToolPaletteVisible(false);
    workspacePreferencesAdapter.resetWorkspacePreferences();
    expect(workspacePreferencesAdapter.loadToolPaletteVisible()).toBe(true);
  });
});

describe("grid spacing preference", () => {
  beforeEach(() => window.localStorage.clear());

  it("loads the last supported interval and resets to 5 mm", () => {
    expect(workspacePreferencesAdapter.loadGridSpacingMm()).toBe(5);
    workspacePreferencesAdapter.saveGridSpacingMm(2.5);
    expect(workspacePreferencesAdapter.loadGridSpacingMm()).toBe(2.5);
    workspacePreferencesAdapter.saveGridSpacingMm(3);
    expect(workspacePreferencesAdapter.loadGridSpacingMm()).toBe(2.5);
    workspacePreferencesAdapter.resetWorkspacePreferences();
    expect(workspacePreferencesAdapter.loadGridSpacingMm()).toBe(5);
  });
});

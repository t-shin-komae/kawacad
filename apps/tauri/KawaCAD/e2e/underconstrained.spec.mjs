import { test, expect, primary, openWorkspace, drawLine } from "./workspace-helpers.mjs";

test("toggles Core-backed under-constrained markers without changing document history", async ({ page }) => {
  await openWorkspace(page);
  await drawLine(page, [0, 0], [40, 20]);
  const description = page.locator("#cad-canvas-interaction-state");
  await expect(description).not.toContainText("拘束不足の図形");
  await page.evaluate(() =>
    window.dispatchEvent(new CustomEvent("kawa-cad-menu", { detail: "toggleUnderConstrained" })),
  );
  await expect(description).toContainText("拘束不足の図形 1 件");
  await expect(description).toContainText("残自由度");
  await page.keyboard.press(`${primary}+z`);
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("0 図形");
  await expect(description).not.toContainText("拘束不足の図形");
  await page.keyboard.press(`${primary}+Shift+z`);
  await expect(description).toContainText("拘束不足の図形 1 件");
  await page.evaluate(() =>
    window.dispatchEvent(new CustomEvent("kawa-cad-menu", { detail: "toggleUnderConstrained" })),
  );
  await expect(description).not.toContainText("拘束不足の図形");
});

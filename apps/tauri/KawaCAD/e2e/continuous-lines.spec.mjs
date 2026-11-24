import { test, expect, primary, openWorkspace, clickTool, clickModelPoint } from "./workspace-helpers.mjs";

test("draws connected lines continuously and closes at the first point", async ({ page }) => {
  await openWorkspace(page);
  await clickTool(page, "線分");
  await clickModelPoint(page, 0, 0);
  await clickModelPoint(page, 40, 0);
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("1 図形");
  await clickModelPoint(page, 40, 30);
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("2 図形");
  await clickModelPoint(page, 0, 0);
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("3 図形");
  await page.keyboard.press(`${primary}+z`);
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("2 図形");
  await page.keyboard.press(`${primary}+Shift+z`);
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("3 図形");
});

test("right click and Escape end only the unfinished line", async ({ page }) => {
  await openWorkspace(page);
  await clickTool(page, "線分");
  await clickModelPoint(page, 0, 0);
  await clickModelPoint(page, 40, 0);
  const status = page.getByTestId("leather.workspace.status-bar");
  await expect(status).toContainText("1 図形");
  await clickModelPoint(page, 40, 30);
  await expect(status).toContainText("2 図形");
  const box = await page.getByTestId("leather.workspace.canvas").boundingBox();
  if (!box) throw new Error("CAD canvas has no layout box");
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2, { button: "right" });
  await clickModelPoint(page, 60, 40);
  await expect(status).toContainText("2 図形");
  await page.keyboard.press("Escape");
  await clickModelPoint(page, 70, 40);
  await expect(status).toContainText("2 図形");
  await clickModelPoint(page, 90, 40);
  await expect(status).toContainText("3 図形");
});

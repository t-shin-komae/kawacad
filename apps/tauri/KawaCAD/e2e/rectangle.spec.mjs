import { test, expect, primary, openWorkspace, clickTool, clickModelPoint } from "./workspace-helpers.mjs";

test("creates a constrained rectangle as one Undo unit and rejects zero height", async ({ page }) => {
  await openWorkspace(page);
  await clickTool(page, "矩形");
  const status = page.getByTestId("leather.workspace.status-bar");
  await clickModelPoint(page, 0, 0);
  await clickModelPoint(page, 30, 0);
  await expect(status).toContainText("幅と高さがある矩形");
  await expect(status).toContainText("0 図形");
  await clickModelPoint(page, 40, 30);
  await expect(status).toContainText("4 図形");
  await page.keyboard.press(`${primary}+z`);
  await expect(status).toContainText("0 図形");
  await page.keyboard.press(`${primary}+Shift+z`);
  await expect(status).toContainText("4 図形");
});

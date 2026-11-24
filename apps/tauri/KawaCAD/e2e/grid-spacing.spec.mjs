import { test, expect, openWorkspace } from "./workspace-helpers.mjs";

test("keeps the selected grid spacing after reload and redraws the grid", async ({ page }) => {
  await openWorkspace(page);
  const canvas = page.getByTestId("leather.workspace.canvas");
  const before = await canvas.evaluate((element) => element.toDataURL());
  await page.getByTestId("leather.toolbar.overflow").click();
  await page.getByRole("combobox", { name: "グリッド間隔" }).selectOption("2.5");
  await expect.poll(() => canvas.evaluate((element) => element.toDataURL())).not.toBe(before);
  await page.reload();
  await expect(canvas).toBeVisible();
  await page.getByTestId("leather.toolbar.overflow").click();
  await expect(page.getByRole("combobox", { name: "グリッド間隔" })).toHaveValue("2.5");
});

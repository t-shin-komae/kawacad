import { test, expect, openWorkspace, drawLine } from "./workspace-helpers.mjs";

test("pans with the middle mouse button without editing geometry", async ({ page }) => {
  await openWorkspace(page);
  await drawLine(page, [0, 0], [30, 0]);
  const canvas = page.getByTestId("leather.workspace.canvas");
  const box = await canvas.boundingBox();
  if (!box) throw new Error("CAD canvas has no layout box");
  const before = await canvas.evaluate((element) => element.toDataURL());
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
  await page.mouse.down({ button: "middle" });
  await page.mouse.move(box.x + box.width / 2 + 80, box.y + box.height / 2 + 40, { steps: 3 });
  await page.mouse.up({ button: "middle" });
  await expect.poll(() => canvas.evaluate((element) => element.toDataURL())).not.toBe(before);
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("1 図形");
});

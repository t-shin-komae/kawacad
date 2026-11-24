import { test as base, expect } from "@playwright/test";
import { CoreBridge } from "./core-bridge.mjs";

export const test = base.extend({
  browserErrors: [
    async ({ page }, use) => {
      const errors = [];
      page.on("pageerror", (error) => errors.push(`pageerror: ${error.message}`));
      page.on("console", (message) => {
        if (message.type() === "error") errors.push(`console.error: ${message.text()}`);
      });
      await use(errors);
      expect(errors).toEqual([]);
    },
    { auto: true },
  ],
  core: [
    async ({ page }, use) => {
      const core = new CoreBridge();
      await core.start();
      await page.exposeFunction("__leatherE2EInvoke", (command, args) => core.invoke(command, args));
      await page.addInitScript({ path: new URL("./tauri-bridge-init.js", import.meta.url).pathname });
      await use(core);
      await core.close();
    },
    { auto: true },
  ],
});

export const primary = process.platform === "darwin" ? "Meta" : "Control";

export async function openWorkspace(page) {
  await page.goto("/");
  await expect(page.getByTestId("leather.workspace.canvas")).toBeVisible();
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("0 図形");
  await expect(page.getByRole("status")).toContainText("ツールを選択して作図してください。");
}

export async function clickTool(page, name) {
  const palette = page.getByRole("complementary", { name: "ツールパレット" });
  const tool = palette.getByRole("button", { name, exact: true });
  if (!(await tool.count())) {
    const detailedTools = palette.getByRole("button", { name: "詳細ツールを表示", exact: true });
    if (await detailedTools.count()) await detailedTools.click();

    for (const groupName of ["作図", "派生", "拘束", "寸法", "計測表示"]) {
      const group = palette.getByRole("button", { name: groupName, exact: true });
      if ((await group.count()) && (await group.getAttribute("aria-expanded")) === "false") await group.click();
    }
  }
  await tool.click();
}

export async function clickOverflowAction(page, name) {
  await page.getByTestId("leather.toolbar.overflow").click();
  await page.getByRole("menuitem", { name, exact: true }).click();
}

export async function clickModelPoint(page, xMm, yMm) {
  const canvas = page.getByTestId("leather.workspace.canvas");
  const box = await canvas.boundingBox();
  if (!box) throw new Error("CAD canvas has no layout box");
  await page.mouse.click(box.x + box.width / 2 + xMm, box.y + box.height / 2 - yMm);
}

export async function moveModelPoint(page, xMm, yMm) {
  const canvas = page.getByTestId("leather.workspace.canvas");
  const box = await canvas.boundingBox();
  if (!box) throw new Error("CAD canvas has no layout box");
  await page.mouse.move(box.x + box.width / 2 + xMm, box.y + box.height / 2 - yMm);
}

export async function dragModelPoint(page, start, end) {
  await moveModelPoint(page, ...start);
  await page.mouse.down();
  await moveModelPoint(page, ...end);
}

export async function drawLine(page, start, end) {
  const statusBar = page.getByTestId("leather.workspace.status-bar");
  const beforeText = await statusBar.textContent();
  const beforeCount = Number(beforeText?.match(/(\d+) 図形/u)?.[1] ?? 0);
  await clickTool(page, "線分");
  await clickModelPoint(page, ...start);
  await clickModelPoint(page, ...end);
  await expect(statusBar).toContainText(`${beforeCount + 1} 図形`);
}

export async function acceptTextDialog(page, value) {
  const dialog = page.getByRole("dialog");
  await expect(dialog).toBeVisible();
  const field = dialog.locator("input").first();
  await field.fill(value);
  await dialog.getByRole("button", { name: "適用", exact: true }).click();
}

export async function setFreeTextContent(page, value) {
  const field = page.getByRole("textbox", { name: "テキスト内容", exact: true });
  await expect(field).toBeVisible();
  await field.fill(value);
  await field.blur();
}

export { expect };

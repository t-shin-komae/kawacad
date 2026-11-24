import { test as base, expect } from "@playwright/test";
import { CoreBridge } from "./core-bridge.mjs";

const test = base.extend({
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

const primary = process.platform === "darwin" ? "Meta" : "Control";

async function openWorkspace(page) {
  await page.goto("/");
  await expect(page.getByTestId("leather.workspace.canvas")).toBeVisible();
  await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("0 図形");
  await expect(page.getByRole("status")).toContainText("ツールを選択して作図してください。");
}

async function clickTool(page, name) {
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

async function clickOverflowAction(page, name) {
  await page.getByTestId("leather.toolbar.overflow").click();
  await page.getByRole("menuitem", { name, exact: true }).click();
}

async function clickModelPoint(page, xMm, yMm) {
  const canvas = page.getByTestId("leather.workspace.canvas");
  const box = await canvas.boundingBox();
  if (!box) throw new Error("CAD canvas has no layout box");
  await page.mouse.click(box.x + box.width / 2 + xMm, box.y + box.height / 2 - yMm);
}

async function moveModelPoint(page, xMm, yMm) {
  const canvas = page.getByTestId("leather.workspace.canvas");
  const box = await canvas.boundingBox();
  if (!box) throw new Error("CAD canvas has no layout box");
  await page.mouse.move(box.x + box.width / 2 + xMm, box.y + box.height / 2 - yMm);
}

async function dragModelPoint(page, start, end) {
  await moveModelPoint(page, ...start);
  await page.mouse.down();
  await moveModelPoint(page, ...end);
}

async function drawLine(page, start, end) {
  const statusBar = page.getByTestId("leather.workspace.status-bar");
  const beforeText = await statusBar.textContent();
  const beforeCount = Number(beforeText?.match(/(\d+) 図形/u)?.[1] ?? 0);
  await clickTool(page, "線分");
  await clickModelPoint(page, ...start);
  await clickModelPoint(page, ...end);
  await expect(statusBar).toContainText(`${beforeCount + 1} 図形`);
}

async function acceptTextDialog(page, value) {
  const dialog = page.getByRole("dialog");
  await expect(dialog).toBeVisible();
  const field = dialog.locator("input").first();
  await field.fill(value);
  await dialog.getByRole("button", { name: "適用", exact: true }).click();
}

async function setFreeTextContent(page, value) {
  const field = page.getByRole("textbox", { name: "テキスト内容", exact: true });
  await expect(field).toBeVisible();
  await field.fill(value);
  await field.blur();
}

test.describe("Tauri React workspace through the real Core process", () => {
  // 起動直後にCore接続済みのドキュメントと、主要な作図画面の操作入口が表示されることを検証する。
  test("boots with a Core-backed document and exposes the primary workspace controls", async ({ page }) => {
    await openWorkspace(page);

    await expect(page).toHaveTitle(/無題プロジェクト/);
    await expect(page.getByRole("main")).toHaveAttribute("aria-label", /無題プロジェクト/);
    await expect(page.getByRole("application", { name: "型紙作図キャンバス" })).toBeVisible();
    await expect(page.getByRole("complementary", { name: "ツールパレット" })).toBeVisible();
    await expect(page.getByRole("complementary", { name: "インスペクタ" })).toBeVisible();
    await expect(page.getByTestId("leather.toolbar.grid")).toHaveAttribute("aria-pressed", "true");
    await expect(page.getByTestId("leather.toolbar.a4-reference")).toHaveAttribute("aria-pressed", "true");
    await expect(page.getByText("未評価", { exact: true })).toHaveCount(0);
  });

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

  // 実際に割り当てられた幅で表示密度を切り替え、代表的な画面幅で要素が画面外へはみ出さないことを検証する。
  test("keeps the responsive toolbar inside the window at every supported width", async ({ page }) => {
    for (const width of [1800, 1640, 1600, 1520, 1500, 1480, 1320, 1280, 1100, 1050, 1024]) {
      await page.setViewportSize({ width, height: 800 });
      await openWorkspace(page);
      const toolbar = page.getByRole("navigation", { name: "CAD ツールバー" });
      const geometry = await toolbar.evaluate((element) => {
        const toolbarRect = element.getBoundingClientRect();
        const items = [...element.querySelectorAll("button, select, .toolbar-layer, .constraint-badge")]
          .filter((item) => {
            const style = window.getComputedStyle(item);
            const rect = item.getBoundingClientRect();
            return style.display !== "none" && rect.width > 0;
          })
          .map((item) => {
            const rect = item.getBoundingClientRect();
            return {
              label: item.getAttribute("aria-label") ?? item.textContent?.trim() ?? item.tagName,
              left: rect.left,
              right: rect.right,
            };
          });
        const overflowing = items
          .filter((item) => item.left < toolbarRect.left - 1 || item.right > toolbarRect.right + 1)
          .map((item) => item.label);
        const clipped = [...element.querySelectorAll("button")]
          .filter((item) => {
            const style = window.getComputedStyle(item);
            return style.display !== "none" && item.scrollWidth > item.clientWidth + 1;
          })
          .map((item) => item.getAttribute("aria-label") ?? item.textContent?.trim() ?? item.tagName);
        return { left: toolbarRect.left, right: toolbarRect.right, overflowing, clipped, items };
      });

      expect(geometry.left).toBeGreaterThanOrEqual(-1);
      expect(geometry.right).toBeLessThanOrEqual(width + 1);
      expect(geometry.overflowing, `ツールバーが${width}px幅からはみ出しています: ${JSON.stringify(geometry)}`).toEqual(
        [],
      );
      expect(geometry.clipped, `ツールバーの要素が${width}px幅で欠けています: ${JSON.stringify(geometry)}`).toEqual([]);
      const toolPaletteButton = page.getByTestId("leather.toolbar.tools");
      await expect(toolPaletteButton).toBeVisible();
    }
  });

  // インスペクタのタブ順と、内容をスクロールしてもタブが固定される構造を全レイアウトで検証する。
  test("keeps inspector navigation fixed while only its content scrolls", async ({ page }) => {
    for (const width of [1600, 1280, 1024]) {
      await page.setViewportSize({ width, height: 360 });
      await openWorkspace(page);
      const inspector = page.getByRole("complementary", { name: "インスペクタ" });
      if (!(await inspector.isVisible().catch(() => false))) {
        await page.getByTestId("leather.toolbar.inspector").click();
      }
      await expect(inspector).toBeVisible();
      await expect(inspector.getByRole("tab")).toHaveText(["選択", "レイヤー", "共有スタイル", "パラメータ", "パーツ"]);

      const header = inspector.locator(":scope > .inspector-header");
      const content = inspector.locator(":scope > .inspector-content");
      const before = await header.boundingBox();
      expect(before).not.toBeNull();
      const scroll = await content.evaluate((element) => {
        const beforeScrollTop = element.scrollTop;
        element.scrollTop = element.scrollHeight;
        return {
          beforeScrollTop,
          afterScrollTop: element.scrollTop,
          scrollHeight: element.scrollHeight,
          clientHeight: element.clientHeight,
        };
      });
      expect(scroll.scrollHeight).toBeGreaterThan(scroll.clientHeight);
      expect(scroll.afterScrollTop).toBeGreaterThan(scroll.beforeScrollTop);
      const after = await header.boundingBox();
      expect(after?.y).toBeCloseTo(before?.y ?? 0, 1);
    }
  });

  // 初期の折り畳み状態、パレット幅に応じた1列/2列表示、Swift版と同じパレット表示を検証する。
  test("keeps the tool palette progression and responsive grid contract", async ({ page }) => {
    await openWorkspace(page);
    const palette = page.getByRole("complementary", { name: "ツールパレット" });
    const grid = palette.locator(".tool-grid").first();
    const columnCount = () =>
      grid.evaluate((element) => getComputedStyle(element).gridTemplateColumns.trim().split(/\s+/u).length);
    const toolContentOffsets = () =>
      palette.locator(".tool-grid button").evaluateAll((buttons) =>
        buttons.map((button) => {
          const buttonRect = button.getBoundingClientRect();
          const iconRect = button.querySelector("svg")?.getBoundingClientRect();
          const labelRect = button.querySelector("span")?.getBoundingClientRect();
          const buttonCenterY = buttonRect.top + buttonRect.height / 2;
          return {
            icon: iconRect ? Math.abs(iconRect.top + iconRect.height / 2 - buttonCenterY) : Number.POSITIVE_INFINITY,
            label: labelRect
              ? Math.abs(labelRect.top + labelRect.height / 2 - buttonCenterY)
              : Number.POSITIVE_INFINITY,
          };
        }),
      );
    const expectToolContentCentered = async () => {
      const offsets = await toolContentOffsets();
      expect(offsets.length).toBeGreaterThan(0);
      expect(offsets.every(({ icon, label }) => icon <= 1 && label <= 1)).toBe(true);
    };

    await palette.getByRole("button", { name: "詳細ツールを表示", exact: true }).click();
    await expect(palette.getByRole("button", { name: "派生", exact: true })).toHaveAttribute("aria-expanded", "false");
    await expect(palette.getByRole("button", { name: "拘束", exact: true })).toHaveAttribute("aria-expanded", "false");
    await expect(palette.getByRole("button", { name: "計測表示", exact: true })).toHaveAttribute(
      "aria-expanded",
      "false",
    );
    await expect(palette).toContainText("補助パレット");
    await expect.poll(columnCount).toBe(1);
    await expect(palette.locator(".line-style-swatch")).toHaveCount(0);
    await expectToolContentCentered();
    const pickerWidths = await palette.locator("select.palette-select").evaluateAll((elements) =>
      elements.map((element) => ({
        width: element.getBoundingClientRect().width,
        parentWidth: element.parentElement?.clientWidth,
      })),
    );
    expect(pickerWidths).toHaveLength(2);
    expect(pickerWidths[0].width).toBeCloseTo(pickerWidths[0].parentWidth, 0);
    expect(pickerWidths[1].width).toBeCloseTo(pickerWidths[1].parentWidth, 0);

    const resizeHandle = page.getByRole("separator", { name: "ツールパレットの幅" });
    await resizeHandle.press("Home");
    await expect(resizeHandle).toHaveAttribute("aria-valuenow", "176");
    await expect.poll(columnCount).toBe(1);
    await expect.poll(() => grid.evaluate((element) => element.scrollWidth <= element.clientWidth)).toBe(true);

    await resizeHandle.press("ArrowRight");
    await expect(resizeHandle).toHaveAttribute("aria-valuenow", "240");
    await expect.poll(columnCount).toBe(2);
    await expectToolContentCentered();

    await resizeHandle.press("ArrowLeft");
    await expect(resizeHandle).toHaveAttribute("aria-valuenow", "176");
    await expect.poll(columnCount).toBe(1);

    await resizeHandle.press("End");
    await expect.poll(columnCount).toBe(2);
  });

  // 下部サマリーの開閉とOSSライセンス画面の実配置可能なサイズを検証する。
  test("keeps the status summary and license dialog reachable", async ({ page }) => {
    await openWorkspace(page);

    await page.getByRole("button", { name: "サマリーを表示", exact: true }).click();
    const summary = page.getByRole("region", { name: "サマリー" });
    await expect(summary).toBeVisible();
    await expect(summary).toContainText("選択なし");
    await expect(summary).toContainText("拘束なし");
    await expect(summary).toContainText("未使用 0 件");
    await page.getByRole("button", { name: "サマリーを隠す", exact: true }).click();
    await expect(summary).toBeHidden();

    await page.evaluate(() => {
      window.dispatchEvent(new CustomEvent("kawa-cad-menu", { detail: "openLicenses" }));
    });
    const licenses = page.getByRole("dialog", { name: "OSSライセンス" });
    await expect(licenses).toBeVisible();
    const box = await licenses.boundingBox();
    expect(box).not.toBeNull();
    expect(box?.width).toBeGreaterThanOrEqual(620);
    expect(box?.height).toBeGreaterThanOrEqual(460);
    await licenses.getByRole("button", { name: "閉じる", exact: true }).click();
    await expect(licenses).toBeHidden();
  });

  // 点と線分の作図、全選択、複製、Undo/RedoがCoreの履歴状態と一貫して動作することを検証する。
  test("creates basic geometry, selects it, duplicates it, and keeps undo/redo coherent", async ({ page, core }) => {
    await openWorkspace(page);
    await clickTool(page, "点");
    await clickModelPoint(page, -40, 30);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("1 図形");
    await drawLine(page, [-50, -30], [50, -30]);

    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("2 図形");
    await page.keyboard.press(`${primary}+a`);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("2 選択");

    await page.keyboard.press(`${primary}+d`);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("4 図形");
    await expect((await core.invoke("document_state")).history.canUndo).toBe(true);

    await page.keyboard.press(`${primary}+z`);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("2 図形");
    await page.keyboard.press(`${primary}+Shift+z`);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("4 図形");
    await expect((await core.invoke("document_state")).history.canRedo).toBe(false);
  });

  // 円・円弧・丸穴・自由テキストの各作図ツールが、Tauriのコマンド境界を越えてCoreへ反映されることを検証する。
  test("runs the special drawing tools through the Tauri command boundary", async ({ page, core }) => {
    await openWorkspace(page);

    await clickTool(page, "円");
    await clickModelPoint(page, -45, 20);
    await clickModelPoint(page, -25, 20);

    await clickTool(page, "円弧");
    await clickModelPoint(page, 35, 20);
    await clickModelPoint(page, 55, 20);
    await clickModelPoint(page, 35, 40);

    await clickTool(page, "丸穴");
    await clickModelPoint(page, 0, 0);

    await clickTool(page, "テキスト");
    await clickModelPoint(page, -20, -45);
    await setFreeTextContent(page, "E2E note");

    const state = await core.invoke("document_state");
    expect(state.entities).toHaveLength(3);
    expect(state.roundHoles).toHaveLength(1);
    expect(state.freeTexts).toHaveLength(1);
    expect(state.freeTexts[0].content).toBe("E2E note");
  });

  // コピー後のペーストオプションUIを表示し、Escapeで一時的なペースト状態だけを安全に解除できることを検証する。
  test("copies, pastes, and dismisses the paste-placement affordance", async ({ page }) => {
    await openWorkspace(page);
    await clickTool(page, "点");
    await clickModelPoint(page, 0, 0);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("1 図形");
    await page.keyboard.press(`${primary}+a`);
    await page.keyboard.press(`${primary}+c`);
    await expect(page.getByRole("status")).toContainText("1 件の図形をコピーしました。");

    await page.keyboard.press(`${primary}+v`);
    await expect(page.getByRole("group", { name: "ペーストオプション" })).toBeVisible();
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("2 図形");
    await page.keyboard.press("Escape");
    await expect(page.getByRole("group", { name: "ペーストオプション" })).toHaveCount(0);
    await expect(page.getByRole("status")).toContainText("ペーストオプションを閉じました。");
  });

  // 保存済みドキュメントの再読み込みと新規プロジェクト作成で、Coreの内容とファイル契約が壊れないことを検証する。
  test("saves, reloads, and opens a new project without losing the Core document contract", async ({ page, core }) => {
    await openWorkspace(page);
    await clickTool(page, "点");
    await clickModelPoint(page, 10, 10);
    await page.getByTestId("leather.toolbar.overflow").click();
    await page.getByRole("menuitem", { name: "A4横向き", exact: true }).click();
    await expect.poll(() => core.orientation).toBe("landscape");
    await page.keyboard.press(`${primary}+s`);
    await expect(page.getByRole("status")).toContainText("「e2e-project.kawa」に保存しました。");

    await clickTool(page, "点");
    await clickModelPoint(page, 35, 35);
    await page.evaluate(() => {
      window.dispatchEvent(new CustomEvent("kawa-cad-menu", { detail: "toggleA4Orientation" }));
    });
    await expect.poll(() => core.orientation).toBe("portrait");
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("2 図形");
    await page.keyboard.press(`${primary}+r`);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("1 図形");
    await expect(page.getByTestId("leather.toolbar.orientation.landscape")).toHaveAttribute("aria-pressed", "true");
    const reloaded = await core.invoke("document_state");
    expect(reloaded.persistence.hasPath).toBe(true);
    expect(reloaded.settings.orientation).toBe("landscape");

    await page.keyboard.press(`${primary}+n`);
    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("0 図形");
  });

  // 出力プレビューへの切り替え、A4向き変更、編集表示への復帰が画面表示とCore状態の両方に反映されることを検証する。
  test("switches to output preview and keeps page feedback visible", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, 0], [40, 0]);
    await page.getByRole("button", { name: "出力プレビュー", exact: true }).click();

    await expect(page.getByTestId("leather.workspace.status-bar")).toContainText("出力プレビュー: 1 ページ");
    await expect(page.getByText("出力プレビュー", { exact: true }).last()).toBeVisible();
    await expect((await core.invoke("document_state")).viewMode).toBe("outputPreview");
    await page.getByTestId("leather.toolbar.overflow").click();
    await page.getByRole("menuitem", { name: "A4横向き", exact: true }).click();
    await expect(page.getByTestId("leather.toolbar.orientation.landscape")).toHaveAttribute("aria-pressed", "true");
    await expect.poll(() => core.orientation).toBe("landscape");
    await page.evaluate(() => {
      window.dispatchEvent(new CustomEvent("kawa-cad-menu", { detail: "toggleA4Orientation" }));
    });
    await expect(page.getByTestId("leather.toolbar.orientation.portrait")).toHaveAttribute("aria-pressed", "false");
    await expect.poll(() => core.orientation).toBe("portrait");

    await page.getByRole("button", { name: "編集表示", exact: true }).click();
    await expect(page.getByTestId("leather.workspace.status-bar")).not.toContainText("出力プレビュー:");
    await expect((await core.invoke("document_state")).viewMode).toBe("editDisplay");
  });

  // 無効な拘束値を入力した場合に確定できず、Coreドキュメントが変更されないことを検証する。
  test("rejects invalid constraint input without changing the document", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, 0], [40, 0]);
    await page.keyboard.press(`${primary}+a`);
    await clickTool(page, "線分長");
    await clickModelPoint(page, 0, 0);
    await expect(page.getByRole("dialog")).toBeVisible();
    await expect(page.locator(".floating-value-backdrop")).toBeVisible();
    await expect(page.locator(".floating-value-backdrop")).toHaveCSS("position", "fixed");
    const hudStyle = await page.locator(".floating-value-backdrop").evaluate((element) => ({
      left: element.style.left,
      top: element.style.top,
      right: element.style.right,
      bottom: element.style.bottom,
    }));
    expect(hudStyle.left).toMatch(/px$/u);
    expect(hudStyle.top).toMatch(/px$/u);
    expect(hudStyle.right).toBe("auto");
    expect(hudStyle.bottom).toBe("auto");
    const before = await core.invoke("document_state");
    const value = page.getByRole("dialog").locator("input").first();
    await value.fill("0");
    await expect(page.getByRole("dialog").getByRole("button", { name: "確定", exact: true })).toBeDisabled();
    await expect(page.getByRole("dialog")).toBeVisible();
    expect((await core.invoke("document_state")).entities).toEqual(before.entities);
    await page.keyboard.press("Escape");
    await expect(page.getByRole("dialog")).toHaveCount(0);
  });

  // 丸穴直径に0を入力した場合、直前の有効値を流用せず丸穴を作成しないことを検証する。
  test("does not create a round hole from a non-positive diameter", async ({ page, core }) => {
    await openWorkspace(page);
    const diameter = page.getByRole("textbox", { name: "丸穴の直径 (mm)" });
    await diameter.fill("0");
    await clickTool(page, "丸穴");
    await clickModelPoint(page, 0, 0);

    await expect(page.getByRole("status")).toContainText("丸穴の直径には正の有限値を入力してください。");
    expect((await core.invoke("document_state")).roundHoles).toHaveLength(0);
  });

  // グリッド・A4・用紙向き・スナップの切り替えとズーム操作が、現在のUI状態に反映されることを検証する。
  test("toggles display aids and zoom without changing document geometry", async ({ page, core }) => {
    await openWorkspace(page);
    const stateBefore = await core.invoke("document_state");

    await clickOverflowAction(page, "グリッド");
    await clickOverflowAction(page, "A4");
    await clickOverflowAction(page, "A4横向き");
    await clickOverflowAction(page, "グリッドスナップ");
    await clickOverflowAction(page, "点スナップ");
    await clickOverflowAction(page, "拡大");

    await expect(page.getByTestId("leather.toolbar.grid")).toHaveAttribute("aria-pressed", "false");
    await expect(page.getByTestId("leather.toolbar.a4-reference")).toHaveAttribute("aria-pressed", "false");
    await expect(page.getByTestId("leather.toolbar.orientation.landscape")).toHaveAttribute("aria-pressed", "true");
    await expect(page.getByTestId("leather.toolbar.grid-snap")).toHaveAttribute("aria-pressed", "false");
    await expect(page.getByTestId("leather.toolbar.point-snap")).toHaveAttribute("aria-pressed", "false");
    await expect(page.getByText("倍率 125%", { exact: true })).toHaveText("倍率 125%");
    expect((await core.invoke("document_state")).entities).toEqual(stateBefore.entities);
  });

  // パラメータを追加し、線分長拘束の値として参照させた結果がCoreの拘束に保存されることを検証する。
  test("creates a parameter-backed segment length constraint", async ({ page, core }) => {
    await openWorkspace(page);
    await page.getByRole("tab", { name: "パラメータ", exact: true }).click();
    await page.getByRole("button", { name: "追加", exact: true }).click();

    const parameterDialog = page.getByRole("dialog");
    await parameterDialog.getByLabel("パラメータ名").fill("幅");
    await parameterDialog.getByLabel("値 (mm)").fill("25");
    await parameterDialog.getByRole("button", { name: "適用", exact: true }).click();
    await expect.poll(async () => (await core.invoke("document_state")).parameters).toHaveLength(1);
    const parameter = (await core.invoke("document_state")).parameters[0];

    await drawLine(page, [-40, 0], [40, 0]);
    await clickTool(page, "線分長");
    await clickModelPoint(page, 0, 0);
    const constraintDialog = page.getByRole("dialog");
    await constraintDialog.getByRole("button", { name: "パラメータ", exact: true }).click();
    await constraintDialog.getByRole("combobox", { name: "パラメータ", exact: true }).selectOption(parameter.id);
    await constraintDialog.getByRole("button", { name: "確定", exact: true }).click();

    await expect
      .poll(async () =>
        (await core.invoke("document_state")).constraints.filter((constraint) => constraint.kind === "segmentLength"),
      )
      .toHaveLength(1);
    const state = await core.invoke("document_state");
    expect(state.constraints.find((constraint) => constraint.kind === "segmentLength").value).toEqual({
      parameter: parameter.id,
    });
  });

  // レイヤーの追加・名称変更・非表示化と、図形を参照するレイヤーの削除確認を検証する。
  test("manages a drawing layer and protects geometry during layer deletion", async ({ page, core }) => {
    await openWorkspace(page);
    await page.getByRole("tab", { name: "レイヤー", exact: true }).click();
    await page.getByRole("button", { name: "レイヤーを追加", exact: true }).click();

    let dialog = page.getByRole("dialog");
    await dialog.getByLabel("レイヤー名").fill("検証レイヤー");
    await dialog.getByRole("button", { name: "適用", exact: true }).click();
    await expect.poll(async () => (await core.invoke("document_state")).layers).toHaveLength(2);

    let state = await core.invoke("document_state");
    const defaultLayer = state.layers.find((layer) => layer.id === "layer:cut-line") ?? state.layers[0];
    const addedLayer = state.layers.find((layer) => layer.name === "検証レイヤー");
    expect(addedLayer).toBeDefined();
    await page.getByTestId("leather.toolbar.drawing-layer").locator("select").selectOption(addedLayer.id);
    await drawLine(page, [-30, 0], [30, 0]);
    await expect.poll(async () => (await core.invoke("document_state")).entities[0].layerId).toBe(addedLayer.id);
    await page.getByTestId("leather.toolbar.drawing-layer").locator("select").selectOption(defaultLayer.id);

    let layerCard = page.locator(".inspector-disclosure").filter({ hasText: "検証レイヤー" }).first();
    await layerCard.locator(".inspector-disclosure-summary").click();
    const layerName = layerCard.getByRole("textbox", { name: "検証レイヤー の名前", exact: true });
    await layerName.fill("検証レイヤー改名");
    await layerName.blur();
    await expect
      .poll(async () => (await core.invoke("document_state")).layers.some((layer) => layer.name === "検証レイヤー改名"))
      .toBe(true);

    layerCard = page.locator(".inspector-disclosure").filter({ hasText: "検証レイヤー改名" }).first();
    await layerCard.getByRole("button", { name: "表示", exact: true }).click();
    await expect
      .poll(
        async () =>
          (await core.invoke("document_state")).layers.find((layer) => layer.name === "検証レイヤー改名").visible,
      )
      .toBe(false);

    await layerCard.getByRole("button", { name: "削除", exact: true }).click();
    const alert = page.getByRole("alertdialog");
    await expect(alert).toBeVisible();
    await alert.getByRole("button", { name: "キャンセル", exact: true }).click();
    await expect(page.getByRole("alertdialog")).toHaveCount(0);
    expect((await core.invoke("document_state")).layers.some((layer) => layer.name === "検証レイヤー改名")).toBe(true);

    await layerCard.getByRole("button", { name: "削除", exact: true }).click();
    await page.getByRole("alertdialog").getByRole("button", { name: "削除", exact: true }).click();
    await expect
      .poll(async () => (await core.invoke("document_state")).layers.some((layer) => layer.name === "検証レイヤー改名"))
      .toBe(false);
    state = await core.invoke("document_state");
    expect(state.entities).toHaveLength(1);
    expect(state.entities[0].layerId).toBe(defaultLayer.id);
  });

  // 共有スタイルを追加・改名し、選択図形へ適用したスタイルIDがCore状態へ伝播することを検証する。
  test("creates and applies a shared line style", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, 0], [40, 0]);
    await page.keyboard.press(`${primary}+a`);
    await page.getByRole("tab", { name: "共有スタイル", exact: true }).click();
    const initialStyleCount = (await core.invoke("document_state")).sharedStyles.length;
    await page.getByRole("button", { name: "共有スタイル追加", exact: true }).click();
    await expect
      .poll(async () => (await core.invoke("document_state")).sharedStyles)
      .toHaveLength(initialStyleCount + 1);

    const newStyleName = `共有スタイル ${initialStyleCount + 1}`;
    const newStyle = (await core.invoke("document_state")).sharedStyles.find((style) => style.name === newStyleName);
    expect(newStyle).toBeDefined();
    const styleCard = page.locator(".inspector-disclosure").filter({ hasText: newStyleName }).first();
    await styleCard.locator(".inspector-disclosure-summary").click();
    const styleName = styleCard.getByRole("textbox", { name: `${newStyleName} の名前`, exact: true });
    await styleName.fill("縫い線");
    await styleName.blur();
    await expect
      .poll(async () => (await core.invoke("document_state")).sharedStyles.some((style) => style.name === "縫い線"))
      .toBe(true);

    const renamedStyle = (await core.invoke("document_state")).sharedStyles.find((style) => style.name === "縫い線");
    await page.getByLabel("型紙線種").selectOption(renamedStyle.id);
    await page.getByRole("button", { name: "選択へ適用", exact: true }).click();
    await expect.poll(async () => (await core.invoke("document_state")).entities[0].styleId).toBe(renamedStyle.id);
  });

  // オフセットの不正値を拒否した後、正しい値で派生要素を作成できることを検証する。
  test("rejects an invalid offset value and creates it after correction", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, 0], [40, 0]);
    await clickTool(page, "オフセット");
    await clickModelPoint(page, 0, 0);

    let dialog = page.getByRole("dialog");
    await dialog.getByRole("textbox", { name: "値 (mm)" }).fill("0");
    await expect(dialog.getByRole("button", { name: "適用", exact: true })).toBeDisabled();
    await dialog.getByRole("button", { name: "キャンセル", exact: true }).click();
    expect((await core.invoke("document_state")).derivedElements).toHaveLength(0);

    await clickTool(page, "オフセット");
    await clickModelPoint(page, 0, 0);
    dialog = page.getByRole("dialog");
    await dialog.getByRole("textbox", { name: "値 (mm)" }).fill("3");
    await dialog.getByRole("button", { name: "適用", exact: true }).click();
    await expect.poll(async () => (await core.invoke("document_state")).derivedElements).toHaveLength(1);
    const derived = (await core.invoke("document_state")).derivedElements[0];
    expect(derived.kind.offsetCurve.distance).toEqual({ fixedMm: 3 });
  });

  // 連続する2線分にフィレットを適用し、開いた輪郭の派生要素として保存されることを検証する。
  test("creates a fillet from two connected line segments", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, 0], [0, 0]);
    await drawLine(page, [0, 0], [0, 40]);
    await clickTool(page, "フィレット");
    await clickModelPoint(page, -20, 0);
    await clickModelPoint(page, 0, 20);

    const dialog = page.getByRole("dialog");
    await dialog.getByRole("textbox", { name: "値 (mm)" }).fill("2");
    await dialog.getByRole("button", { name: "適用", exact: true }).click();
    await expect.poll(async () => (await core.invoke("document_state")).derivedElements).toHaveLength(1);
    const derived = (await core.invoke("document_state")).derivedElements[0];
    expect(derived.kind.fillet.radius).toEqual({ fixedMm: 2 });
    expect(derived.kind.fillet.sourceEntityIds).toHaveLength(2);
  });

  // 線分長の計測表示を作成し、インスペクタから寸法拘束へ変換できることを検証する。
  test("converts a segment measurement into a dimensional constraint", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, 0], [40, 0]);
    await clickTool(page, "線分長表示");
    await clickModelPoint(page, 0, 0);
    await expect.poll(async () => (await core.invoke("document_state")).measurementAnnotations).toHaveLength(1);

    await clickTool(page, "選択");
    await clickModelPoint(page, 0, 0);
    await expect(page.getByRole("button", { name: "寸法拘束へ変換", exact: true })).toBeVisible();
    await page.getByRole("button", { name: "寸法拘束へ変換", exact: true }).click();
    await expect
      .poll(async () =>
        (await core.invoke("document_state")).constraints.filter((constraint) => constraint.kind === "segmentLength"),
      )
      .toHaveLength(1);
    const state = await core.invoke("document_state");
    expect(state.measurementAnnotations).toHaveLength(0);
  });

  // 選択図形をパーツ化し、実Coreの非破壊プレビューを経てパーツ全体を移動・Option複製できることを検証する。
  test("creates, edits, drags, and Option-duplicates a part", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, -20], [40, -20]);
    await drawLine(page, [40, -20], [0, 40]);
    await drawLine(page, [0, 40], [-40, -20]);
    await page.keyboard.press(`${primary}+a`);
    await page.getByRole("tab", { name: "パーツ", exact: true }).click();
    await page.getByRole("button", { name: "選択図形からパーツを作成", exact: true }).click();

    const dialog = page.getByRole("dialog");
    await dialog.getByLabel("パーツ名").fill("本体");
    await dialog.getByRole("button", { name: "適用", exact: true }).click();
    await expect.poll(async () => (await core.invoke("document_state")).parts).toHaveLength(1);

    const beforeDrag = await core.invoke("document_state");
    const beforeOrigin = beforeDrag.parts[0].originMm;
    const beforeEntities = beforeDrag.entities;
    await clickTool(page, "選択");

    await page.keyboard.down("Alt");
    await dragModelPoint(page, [20, 10], [30, 10]);
    await expect(page.getByRole("status")).toContainText("複製プレビュー中");
    expect((await core.invoke("document_state")).parts).toHaveLength(1);
    await page.mouse.up();
    await page.keyboard.up("Alt");
    await expect.poll(async () => (await core.invoke("document_state")).parts).toHaveLength(2);
    let duplicatedState = await core.invoke("document_state");
    const copiedPart = duplicatedState.parts.find((part) => part.id !== beforeDrag.parts[0].id);
    expect(copiedPart.entityIds).toHaveLength(beforeDrag.parts[0].entityIds.length);
    const copyDelta = {
      xMm: copiedPart.originMm.xMm - beforeOrigin.xMm,
      yMm: copiedPart.originMm.yMm - beforeOrigin.yMm,
    };
    expect(Math.hypot(copyDelta.xMm, copyDelta.yMm)).toBeGreaterThan(0);
    for (let index = 0; index < beforeDrag.parts[0].entityIds.length; index += 1) {
      const source = duplicatedState.entities.find((entity) => entity.id === beforeDrag.parts[0].entityIds[index]);
      const copy = duplicatedState.entities.find((entity) => entity.id === copiedPart.entityIds[index]);
      expect(copy.kind.lineSegment.start.xMm - source.kind.lineSegment.start.xMm).toBeCloseTo(copyDelta.xMm);
      expect(copy.kind.lineSegment.start.yMm - source.kind.lineSegment.start.yMm).toBeCloseTo(copyDelta.yMm);
      expect(copy.kind.lineSegment.end.xMm - source.kind.lineSegment.end.xMm).toBeCloseTo(copyDelta.xMm);
      expect(copy.kind.lineSegment.end.yMm - source.kind.lineSegment.end.yMm).toBeCloseTo(copyDelta.yMm);
    }
    expect(copiedPart.name).toBe("本体 のコピー");
    await page.keyboard.press(`${primary}+z`);
    await expect.poll(async () => (await core.invoke("document_state")).parts).toHaveLength(1);
    await page.keyboard.press(`${primary}+Shift+z`);
    await expect.poll(async () => (await core.invoke("document_state")).parts).toHaveLength(2);
    await page.keyboard.press(`${primary}+z`);
    await expect.poll(async () => (await core.invoke("document_state")).parts).toHaveLength(1);

    await page.getByRole("tab", { name: "パーツ", exact: true }).click();
    await page
      .locator(".inspector-disclosure")
      .filter({ hasText: "本体" })
      .first()
      .locator(".inspector-disclosure-summary")
      .click();
    await page.getByRole("button", { name: "所属図形を選択", exact: true }).click();
    await dragModelPoint(page, [20, 10], [30, 20]);
    await expect(page.getByRole("status")).toContainText("移動プレビュー中");
    expect((await core.invoke("document_state")).entities).toEqual(beforeEntities);
    await page.mouse.up();
    await expect.poll(async () => (await core.invoke("document_state")).parts[0].originMm).not.toEqual(beforeOrigin);
    const afterDrag = await core.invoke("document_state");
    const dragDelta = {
      xMm: afterDrag.parts[0].originMm.xMm - beforeOrigin.xMm,
      yMm: afterDrag.parts[0].originMm.yMm - beforeOrigin.yMm,
    };
    expect(Math.hypot(dragDelta.xMm, dragDelta.yMm)).toBeGreaterThan(0);
    for (let index = 0; index < beforeEntities.length; index += 1) {
      const beforeLine = beforeEntities[index].kind.lineSegment;
      const afterLine = afterDrag.entities[index].kind.lineSegment;
      expect(afterLine.start.xMm - beforeLine.start.xMm).toBeCloseTo(dragDelta.xMm);
      expect(afterLine.start.yMm - beforeLine.start.yMm).toBeCloseTo(dragDelta.yMm);
      expect(afterLine.end.xMm - beforeLine.end.xMm).toBeCloseTo(dragDelta.xMm);
      expect(afterLine.end.yMm - beforeLine.end.yMm).toBeCloseTo(dragDelta.yMm);
    }

    await page.getByRole("tab", { name: "パーツ", exact: true }).click();
    const nameInput = page.getByLabel("本体 の名前");
    await nameInput.fill("本体改名");
    await nameInput.blur();
    await expect.poll(async () => (await core.invoke("document_state")).parts[0].name).toBe("本体改名");

    await page.getByRole("spinbutton", { name: "本体改名 の数量", exact: true }).fill("2");
    await expect.poll(async () => (await core.invoke("document_state")).parts[0].quantity).toBe(2);

    duplicatedState = await core.invoke("document_state");
    expect(duplicatedState.parts[0].name).toBe("本体改名");
  });

  // 作図したテキストを選択して内容を編集し、Coreの自由テキストに変更が保存されることを検証する。
  test("edits a free-text annotation through the inspector", async ({ page, core }) => {
    await openWorkspace(page);
    await clickTool(page, "テキスト");
    await clickModelPoint(page, -20, 20);
    await setFreeTextContent(page, "初期注記");
    await expect.poll(async () => (await core.invoke("document_state")).freeTexts).toHaveLength(1);

    await clickTool(page, "選択");
    const canvas = page.getByTestId("leather.workspace.canvas");
    const box = await canvas.boundingBox();
    if (!box) throw new Error("CAD canvas has no layout box");
    await page.mouse.dblclick(box.x + box.width / 2 - 20, box.y + box.height / 2 - 20);
    const textInput = page.getByLabel("テキスト内容");
    await expect(textInput).toHaveValue("初期注記");
    await textInput.fill("更新後注記");
    await textInput.blur();
    await expect.poll(async () => (await core.invoke("document_state")).freeTexts[0].content).toBe("更新後注記");
  });

  // 縫い線以外のスタイルでも、線分・中心線・円弧へ縫い始め点を配置できることを検証する。
  test("places stitch start points on supported shapes regardless of style", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, 0], [40, 0]);
    await clickTool(page, "中心線");
    await clickModelPoint(page, -40, 25);
    await clickModelPoint(page, 40, 25);
    await clickTool(page, "円弧");
    await clickModelPoint(page, 0, -25);
    await clickModelPoint(page, 15, -25);
    await clickModelPoint(page, 0, -10);

    await clickTool(page, "縫い始め点");
    await clickModelPoint(page, -25, 0);
    await clickModelPoint(page, -25, 25);
    await clickModelPoint(page, 0, -10);
    await expect.poll(async () => (await core.invoke("document_state")).stitchStartPoints).toHaveLength(3);
    const state = await core.invoke("document_state");
    expect(new Set(state.stitchStartPoints.map((point) => point.targetId))).toEqual(
      new Set(state.entities.map((entity) => entity.id)),
    );
  });

  // 3本の線分を端点スナップで接続し、三角形の3頂点それぞれに一致拘束が自動追加されることを検証する。
  test("builds a triangle with automatic coincident constraints", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, -20], [40, -20]);
    await drawLine(page, [40, -20], [0, 40]);
    await drawLine(page, [0, 40], [-40, -20]);

    await expect.poll(async () => (await core.invoke("document_state")).entities).toHaveLength(3);
    const state = await core.invoke("document_state");
    expect(state.constraints.filter((constraint) => constraint.kind === "coincident")).toHaveLength(3);
    expect(state.coincidentPointGroups).toHaveLength(3);
    for (const group of state.coincidentPointGroups) expect(group.targets).toHaveLength(2);
  });

  // 三角形の頂点をドラッグしたとき、ドラッグ中はCoreの正式状態を変更せずプレビューだけを表示し、離した時点で一致拘束を保ったまま確定することを検証する。
  test("previews and commits a triangle vertex drag through coincident constraints", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, -20], [40, -20]);
    await drawLine(page, [40, -20], [0, 40]);
    await drawLine(page, [0, 40], [-40, -20]);
    const before = await core.invoke("document_state");
    expect(before.constraints.filter((constraint) => constraint.kind === "coincident")).toHaveLength(3);

    await clickTool(page, "選択");
    await dragModelPoint(page, [-40, -20], [-55, -10]);
    await expect(page.getByRole("status")).toContainText("プレビュー中");
    await expect(page.locator("#cad-canvas-interaction-state")).toContainText("選択");
    expect((await core.invoke("document_state")).entities).toEqual(before.entities);

    await page.mouse.up();
    await expect.poll(async () => (await core.invoke("document_state")).entities).not.toEqual(before.entities);
    const after = await core.invoke("document_state");
    expect(after.constraints.filter((constraint) => constraint.kind === "coincident")).toHaveLength(3);
    expect(after.coincidentPointGroups).not.toEqual(before.coincidentPointGroups);
  });

  // 三角形の辺を一度選択してからドラッグし、辺本体の移動もプレビュー表示を経て正式状態へ反映されることを検証する。
  test("previews and commits a triangle edge drag", async ({ page, core }) => {
    await openWorkspace(page);
    await drawLine(page, [-40, -20], [40, -20]);
    await drawLine(page, [40, -20], [0, 40]);
    await drawLine(page, [0, 40], [-40, -20]);
    const before = await core.invoke("document_state");

    await clickTool(page, "選択");
    await clickModelPoint(page, 20, 10);
    await expect(page.locator("#cad-canvas-interaction-state")).toContainText("選択 1 件");
    await dragModelPoint(page, [20, 10], [25, 15]);
    await expect(page.getByRole("status")).toContainText("移動プレビュー中");
    expect((await core.invoke("document_state")).entities).toEqual(before.entities);

    await page.mouse.up();
    await expect.poll(async () => (await core.invoke("document_state")).entities).not.toEqual(before.entities);
    const after = await core.invoke("document_state");
    expect(after.constraints.filter((constraint) => constraint.kind === "coincident")).toHaveLength(3);
  });
});

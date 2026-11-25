#!/usr/bin/env node

import { existsSync, readdirSync, rmSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { command, runCommand } from "./lib/command.mjs";

const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");

export function parseComparisonScreenshotArgs(args) {
  const options = {
    outputDirectory: join(repositoryRoot, "test-results/comparison-screenshots"),
    sourceRoot: repositoryRoot,
  };
  for (let index = 0; index < args.length; index += 1) {
    const argument = args[index];
    const value = args[index + 1];
    if (argument === "--output-dir" && value) options.outputDirectory = resolve(value);
    else if (argument === "--source-root" && value) options.sourceRoot = resolve(value);
    else throw new Error(`Unknown or incomplete argument: ${argument}`);
    index += 1;
  }
  return options;
}

export function clearComparisonScreenshots(outputDirectory) {
  const screenshotDirectory = join(outputDirectory, "screenshots");
  if (!existsSync(screenshotDirectory)) return;
  for (const entry of readdirSync(screenshotDirectory, { withFileTypes: true })) {
    if (entry.isFile() && entry.name.startsWith("swift-")) rmSync(join(screenshotDirectory, entry.name));
  }
}

export function captureComparisonScreenshots(options) {
  if (process.platform !== "darwin") throw new Error("Swift版のスクリーンショット撮影はmacOSで実行してください。");
  const screenshotDirectory = join(options.outputDirectory, "screenshots");
  clearComparisonScreenshots(options.outputDirectory);
  runCommand(command("swift", ["test", "--filter", "ComparisonScreenshotTests.testComparisonScreenshots"]), {
    cwd: join(options.sourceRoot, "apps/macos/KawaCAD"),
    env: { KAWACAD_SCREENSHOT_OUTPUT_DIR: screenshotDirectory },
  });
  console.log(`Generated Swift screenshots in ${options.outputDirectory}`);
}

const isMain = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) captureComparisonScreenshots(parseComparisonScreenshotArgs(process.argv.slice(2)));

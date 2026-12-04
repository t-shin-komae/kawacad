#!/usr/bin/env node

import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { command, ensureDirectory, runCommand } from "./lib/command.mjs";
import { coverageScopes, runCoverage } from "./lib/coverage.mjs";
import { macosCommand, stageSwiftApp } from "./lib/macos-app.mjs";
import { paths } from "./lib/paths.mjs";
import { currentPlatform, isNativePlatform, supportedPlatforms } from "./lib/platform.mjs";
export { infoPlistContents, releaseArtifactPath, verifyMacAppArtifact } from "./lib/macos-app.mjs";

const swiftSourceDirectory = path.join(paths.macosPackage, "Sources");
const swiftTestDirectory = path.join(paths.macosPackage, "Tests");
const releaseEnvironment = { KAWACAD_RELEASE: "1" };
const prePushModuleCacheRoot = path.join(paths.repositoryRoot, "target", "pre-push-module-cache");
const prePushSwiftEnvironment = {
  CLANG_MODULE_CACHE_PATH: path.join(prePushModuleCacheRoot, "clang"),
  KAWACAD_CORE_PROCESS: path.join(paths.repositoryRoot, "target", "debug", "kawacad-core-process"),
  LEATHER_ENABLE_LIVE_CORE_TESTS: "1",
  SWIFTPM_MODULECACHE_OVERRIDE: path.join(prePushModuleCacheRoot, "swiftpm"),
};

export function parseArgs(argv) {
  const [commandName = "help", ...tokens] = argv;
  const options = { command: commandName === "--help" || commandName === "-h" ? "help" : commandName, platform: currentPlatform(), scope: "all", dryRun: false, fix: false, liveCore: false };
  if (commandName === "--help" || commandName === "-h") options.help = true;
  for (let index = 0; index < tokens.length; index += 1) {
    const token = tokens[index];
    if (token === "--help" || token === "-h") options.help = true;
    else if (token === "--dry-run") options.dryRun = true;
    else if (token === "--fix") options.fix = true;
    else if (token === "--live-core") options.liveCore = true;
    else if (token === "--platform" || token === "--scope") {
      const value = tokens[index + 1];
      if (!value || value.startsWith("--")) throw new Error(`${token} requires a value`);
      options[token.slice(2)] = value;
      index += 1;
    } else {
      throw new Error(`Unknown option: ${token}`);
    }
  }
  return options;
}

export function preCommitPlan({ fix = false, nodePlatform = process.platform } = {}) {
  const specs = [
    command("node", ["scripts/check-localization-catalog.mjs"], { cwd: paths.repositoryRoot }),
    command("cargo", fix ? ["fmt", "--all"] : ["fmt", "--all", "--check"], { cwd: paths.repositoryRoot }),
    command("cargo", ["clippy", "--workspace", "--all-targets", "--", "-D", "warnings"], { cwd: paths.repositoryRoot }),
  ];
  if (currentPlatform(nodePlatform) === "macos") {
    if (fix) specs.push(command("swift", ["format", "format", "--recursive", "--in-place", swiftSourceDirectory, swiftTestDirectory], { cwd: paths.repositoryRoot }));
    specs.push(command("swift", ["format", "lint", "--recursive", "--strict", swiftSourceDirectory, swiftTestDirectory], { cwd: paths.repositoryRoot }));
  }
  return specs;
}

export function prePushPlan() {
  return [
    macosCommand("swift", ["format", "lint", "--recursive", "--strict", swiftSourceDirectory, swiftTestDirectory], { cwd: paths.repositoryRoot }),
    macosCommand("cargo", ["build", "-p", "kawacad-core-process"], { cwd: paths.repositoryRoot }),
    macosCommand("swift", ["test", "--package-path", paths.macosPackage], {
      cwd: paths.repositoryRoot,
      env: prePushSwiftEnvironment,
    }),
    ...releasePlan("macos", prePushSwiftEnvironment),
  ];
}

export function testPlan(scope, { liveCore = false, nodePlatform = process.platform } = {}) {
  const specs = [];
  if (scope === "core" || scope === "all") {
    specs.push(command("cargo", ["test", "-p", "kawacad-core", "-p", "kawacad-core-process", "-p", "kawacad-output-engine"], { cwd: paths.repositoryRoot }));
  }
  if (scope === "swift" || scope === "all") {
    if (currentPlatform(nodePlatform) === "macos") {
      specs.push(command("swift", ["test", "--package-path", paths.macosPackage], {
        cwd: paths.repositoryRoot,
        env: liveCore ? { LEATHER_ENABLE_LIVE_CORE_TESTS: "1" } : {},
      }));
    } else if (scope === "swift") {
      throw new Error("Swift tests require macOS");
    }
  }
  if (!["core", "swift", "all"].includes(scope)) throw new Error(`Unknown test scope: ${scope}`);
  return specs;
}

export function releasePlan(platform, swiftEnvironment = {}) {
  if (!supportedPlatforms.includes(platform)) throw new Error(`Unsupported release platform: ${platform}`);
  return [
    macosCommand("cargo", ["build", "-p", "kawacad-core-process", "--release"], {
      cwd: paths.repositoryRoot,
      env: releaseEnvironment,
    }),
    command("node", ["scripts/generate-licenses.mjs"], { cwd: paths.repositoryRoot }),
    macosCommand("swift", ["build", "--package-path", paths.macosPackage, "--configuration", "release"], {
      cwd: paths.repositoryRoot,
      env: { ...releaseEnvironment, ...swiftEnvironment },
    }),
  ];
}

function executeSpecs(specs, { dryRun = false } = {}) {
  for (const spec of specs) runCommand(spec, { dryRun, cwd: spec.cwd, env: spec.env });
}

function assertNative(platform, dryRun) {
  if (!dryRun && !isNativePlatform(platform)) throw new Error(`Native ${platform} builds must run on ${platform}`);
}

function runRelease(options) {
  const { platform, dryRun } = options;
  assertNative(platform, dryRun);
  executeSpecs(releasePlan(platform), { dryRun });
  stageSwiftApp({ dryRun, env: releaseEnvironment });
}

function runTests(options) {
  executeSpecs(testPlan(options.scope, options), { dryRun: options.dryRun });
  if (options.scope === "all" && currentPlatform() !== "macos") console.log("[skip] Swift tests require macOS");
}

function runPreCommit(options) {
  executeSpecs(preCommitPlan({ fix: options.fix }), { dryRun: options.dryRun });
}

function runPrePush(options) {
  assertNative("macos", options.dryRun);
  if (!options.dryRun) {
    ensureDirectory(prePushSwiftEnvironment.CLANG_MODULE_CACHE_PATH);
    ensureDirectory(prePushSwiftEnvironment.SWIFTPM_MODULECACHE_OVERRIDE);
  }
  executeSpecs(prePushPlan(), { dryRun: options.dryRun });
  stageSwiftApp({
    dryRun: options.dryRun,
    env: { ...prePushSwiftEnvironment, ...releaseEnvironment },
  });
}

function printHelp() {
  console.log(`KawaCAD project automation\n\nUsage:\n  node scripts/kawacad.mjs <command> [options]\n\nCommands:\n  pre-commit                 Run formatters and lint checks\n  pre-push                   Verify the Swift application on macOS\n  test --scope <scope>      Run core, swift, or all tests\n  coverage --scope <scope>  Generate native coverage artifacts\n  release                   Build a native release artifact\n\nOptions:\n  --platform <macos>\n  --scope <core|swift|all>\n  --live-core               Include Swift tests using the real Core process\n  --fix                     Apply formatters during pre-commit\n  --dry-run                 Print commands without running them\n  --help                    Show this help\n`);
}

export async function main(argv = process.argv.slice(2)) {
  const options = parseArgs(argv);
  if (options.help || options.command === "help") return printHelp();
  switch (options.command) {
    case "pre-commit":
      return runPreCommit(options);
    case "pre-push":
      return runPrePush(options);
    case "test":
      return runTests(options);
    case "coverage":
      if (options.scope === "all") {
        for (const scope of coverageScopes) {
          if (scope === "swift" && currentPlatform() !== "macos") {
            console.log("[skip] Swift coverage requires macOS");
            continue;
          }
          runCoverage(scope, options);
        }
      } else {
        if (options.scope === "swift" && currentPlatform() !== "macos" && !options.dryRun) throw new Error("Swift coverage requires macOS");
        runCoverage(options.scope, options);
      }
      return;
    case "release":
      return runRelease(options);
    default:
      throw new Error(`Unknown command: ${options.command}`);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  main().catch((error) => {
    console.error(`[error] ${error.message}`);
    process.exitCode = 1;
  });
}

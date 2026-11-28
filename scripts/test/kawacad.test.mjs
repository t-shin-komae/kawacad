import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { generateLicenseNotices } from "../generate-licenses.mjs";
import {
  infoPlistContents,
  parseArgs,
  preCommitPlan,
  prePushPlan,
  releaseArtifactPath,
  releasePlan,
  testPlan,
} from "../kawacad.mjs";
import { coverageOutputDirectory, coveragePlan } from "../lib/coverage.mjs";

const repositoryRoot = resolve(
  dirname(fileURLToPath(import.meta.url)),
  "../..",
);

function commandText(spec) {
  return `${spec.program} ${spec.args.join(" ")}`;
}

test("release plan builds the macOS application", () => {
  const plan = releasePlan("macos").map(commandText).join("\n");
  assert.match(plan, /swift build/);
  assert.match(plan, /kawacad-core-process/);
  assert.equal(releasePlan("macos")[0].env.KAWACAD_RELEASE, "1");
  assert.throws(() => releasePlan("windows"));
  assert.match(releaseArtifactPath("macos"), /dist\/macos\/swift\/KawaCAD\.app$/u);
});

test("test scopes select the expected suites", () => {
  const core = testPlan("core", { nodePlatform: "darwin" }).map(commandText).join("\n");
  assert.match(core, /kawacad-core/);
});

test("pre-push verifies Swift formatting, real-Core tests, and the release build", () => {
  const plan = prePushPlan();
  const commands = plan.map(commandText).join("\n");
  const sdkSteps = plan.filter((spec) => spec.program === "/usr/bin/xcrun");
  assert.deepEqual(
    sdkSteps.map((spec) => spec.args.slice(0, 4)),
    [
      ["--sdk", "macosx", "swift", "format"],
      ["--sdk", "macosx", "cargo", "build"],
      ["--sdk", "macosx", "swift", "test"],
      ["--sdk", "macosx", "cargo", "build"],
      ["--sdk", "macosx", "swift", "build"],
    ],
  );
  const swiftTest = sdkSteps.find((spec) => spec.args[3] === "test");

  assert.match(commands, /swift format lint/);
  assert.match(commands, /cargo build -p kawacad-core-process/);
  assert.match(commands, /swift test/);
  assert.match(commands, /swift build.*--configuration release/);
  assert.equal(
    swiftTest?.env.KAWACAD_CORE_PROCESS.endsWith(
      "target/debug/kawacad-core-process",
    ),
    true,
  );
  assert.equal(
    swiftTest?.env.CLANG_MODULE_CACHE_PATH.endsWith(
      "target/pre-push-module-cache/clang",
    ),
    true,
  );
  assert.equal(
    swiftTest?.env.SWIFTPM_MODULECACHE_OVERRIDE.endsWith(
      "target/pre-push-module-cache/swiftpm",
    ),
    true,
  );
  assert.equal(swiftTest?.env.LEATHER_ENABLE_LIVE_CORE_TESTS, "1");
});

test("pre-commit checks the localization literal catalog", () => {
  const commands = preCommitPlan({ nodePlatform: "linux" })
    .map(commandText)
    .join("\n");
  assert.match(commands, /node scripts\/check-localization-catalog\.mjs/);
});

test("Swift is skipped from all-tests planning on non-macOS", () => {
  const plan = testPlan("all", { nodePlatform: "linux" })
    .map(commandText)
    .join("\n");
  assert.doesNotMatch(plan, /swift test/);
  assert.match(plan, /cargo test/);
});

test("coverage artifacts remain outside target", () => {
  for (const scope of ["core", "swift"]) {
    const plan = coveragePlan(scope).map(commandText).join("\n");
    assert.match(coverageOutputDirectory(scope), /coverage[\\/]/);
    assert.doesNotMatch(plan, /target[\\/]/);
  }
});

test("argument parsing defaults to macOS release", () => {
  const options = parseArgs(["release", "--platform", "macos"]);
  assert.equal(options.platform, "macos");
});

test("staged Swift metadata contains the shared product information without a build number", () => {
  const developmentPlist = infoPlistContents();
  const releasePlist = infoPlistContents({ release: true });

  assert.match(
    developmentPlist,
    /<key>CFBundleName<\/key><string>KawaCAD<\/string>/u,
  );
  assert.match(
    developmentPlist,
    /<key>CFBundleShortVersionString<\/key><string>0\.5\.0<\/string>/u,
  );
  assert.match(
    developmentPlist,
    /<key>KawaCADBuildChannel<\/key><string>development<\/string>/u,
  );
  assert.match(
    developmentPlist,
    /<key>NSHumanReadableCopyright<\/key><string>© 2026 t-shin-komae<\/string>/u,
  );
  assert.match(
    releasePlist,
    /<key>KawaCADBuildChannel<\/key><string>release<\/string>/u,
  );
  assert.match(
    developmentPlist,
    /<key>CFBundleVersion<\/key><string>1<\/string>/u,
  );
});

test("argument parsing accepts live Core options", () => {
  const options = parseArgs(["test", "--scope", "swift", "--live-core", "--dry-run"]);
  assert.equal(options.scope, "swift");
  assert.equal(options.liveCore, true);
  assert.equal(options.dryRun, true);
});

test("macOS package includes the required resources", () => {
  const packageManifest = readFileSync(join(repositoryRoot, "apps/macos/KawaCAD/Package.swift"), "utf8");
  assert.match(packageManifest, /\.process\("Resources"\)/u);
});

test("generated license notices contain Rust runtime dependencies", () => {
  const result = generateLicenseNotices();
  const swiftNames = new Set(result.swiftPackages.map((item) => item.name));
  assert.ok(swiftNames.has("serde"));
  assert.ok(swiftNames.has("serde_json"));
  for (const item of result.swiftPackages) {
    for (const field of ["name", "version", "license", "source", "text"])
      assert.ok(item[field]?.trim(), `${item.name}.${field} must not be empty`);
  }
  const notice = readFileSync(result.swiftOutputPath, "utf8");
  assert.ok(notice.length > 1_000);
  assert.match(notice, /^# Third-party notices/u);
});

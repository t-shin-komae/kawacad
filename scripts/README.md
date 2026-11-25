# Project automation

All local automation runs through the Node.js CLI in `scripts/kawacad.mjs`.

```sh
node scripts/kawacad.mjs pre-commit
node scripts/kawacad.mjs pre-push
node scripts/kawacad.mjs test --scope core
node scripts/kawacad.mjs test --scope swift
node scripts/kawacad.mjs test --scope all
node scripts/kawacad.mjs coverage --scope core
node scripts/kawacad.mjs coverage --scope swift
node scripts/kawacad.mjs release --platform macos
```

`pre-commit` checks localization, Rust formatting and Clippy, and Swift formatting on macOS. `pre-push` builds the Core process, runs Swift tests with the live Core process, and verifies a macOS release build. The release artifact is `dist/macos/swift/KawaCAD.app`.

To capture Swift screenshots for a UI review:

```sh
node scripts/ui-review.mjs capture --pr 123 --side before --source-root /path/to/base-worktree
node scripts/ui-review.mjs capture --pr 123 --side after
node scripts/ui-review.mjs report --pr 123
```

The report is written under `test-results/ui-reviews/pr-123/`. Coverage is written under `coverage/` and requires `cargo-llvm-cov` for Rust or SwiftPM on macOS for Swift.

Generate the macOS third-party notices with `node scripts/generate-licenses.mjs`. The release build runs this step automatically.

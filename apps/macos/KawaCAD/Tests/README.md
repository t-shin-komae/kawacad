# macOS UIのテスト

`KawaCADAppTests` には、新UIのレイアウト・入力、実Coreを使う作図・保存・出力、印刷描画のテストを置きます。

```sh
swift test --package-path apps/macos/KawaCAD
cargo build -p kawacad-core-process
KAWACAD_CORE_PROCESS="$PWD/target/debug/kawacad-core-process" \
  LEATHER_ENABLE_LIVE_CORE_TESTS=1 \
  swift test --package-path apps/macos/KawaCAD --filter EditorLiveTests
```

実Coreのテストでは小さな図面を作り、ホストしたキャンバスにクリックを渡します。保存・PDF出力にはテスト専用の一時ディレクトリを使います。

## 画面比較

Coreをビルドした後、`node scripts/capture-comparison-screenshots.mjs` を実行します。空のキャンバス、作図ツール列、ツールバー、1024 ptと1440 pt幅のワークスペースをライトとダークで撮影します。PRの比較手順は [開発プロセス](../../../../docs/development-process.md) を参照してください。

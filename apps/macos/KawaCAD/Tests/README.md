# macOS UIのテスト

`KawaCADAppTests` は実Coreなしで実行できる単体テストを中心とします。UIの回帰は、状態の変化、入力の確定や拒否、表示の切り替えなど、対象の振る舞いを確認できる最小の範囲で検証します。

```sh
node scripts/kawacad.mjs test --scope swift
```

Swift のテストでは、Swift 6 ツールチェーンに同梱された Swift Testing を使用します。

## 実Coreを使う結合テスト

`EditorLiveTests` では、キャンバスでの線分作図から寸法編集・Undo/Redoまでと、既存の `.kawa` を開いて別名保存しA4のPDFに出力する経路を確認します。macOSのCIとpre-pushでは、単体テストとあわせて実行します。

```sh
node scripts/kawacad.mjs pre-push
```

結合テストだけを実行する場合は、リポジトリのルートで次を実行します。

```sh
cargo build -p kawacad-core-process
KAWACAD_CORE_PROCESS="$PWD/target/debug/kawacad-core-process" \
  LEATHER_ENABLE_LIVE_CORE_TESTS=1 \
  swift test --package-path apps/macos/KawaCAD --filter EditorLiveTests
```

## 画面比較

Coreをビルドした後、`node scripts/capture-comparison-screenshots.mjs` を実行します。空のキャンバス、作図ツール列、ツールバー、1024 ptと1440 pt幅のワークスペースをライトとダークで撮影します。PRの比較手順は [開発プロセス](../../../../docs/development-process.md) を参照してください。

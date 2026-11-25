# UI デザイントークン

Swift/macOS UI の共通表示部品は [`DesignSystem.swift`](../../../apps/macos/KawaCAD/Sources/KawaCADApp/Shared/Components/DesignSystem.swift) に定義する。余白、角丸、文字サイズ、アイコンサイズ、コントロール寸法、色の役割を同じ画面内で一貫させる。

OS の外観設定に対応する色は macOS の semantic color を使う。変更時は Swift のデザイントークンテストと表示結果を確認する。

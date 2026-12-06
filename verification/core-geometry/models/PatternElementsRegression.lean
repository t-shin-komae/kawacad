import spec.PatternElements

/-! 型紙機能の例で配置条件を確認する。 -/
namespace KawaCAD.PatternElements

-- 線分10 mmから長さ7 mmの円弧に続くとき、4 mm間隔は継ぎ目をまたいで続く。
example : (List.range (openGuideCount 17 4)).map (· * 4) = [0, 4, 8, 12, 16] ∧
    OpenGuidePosition 17 4 12 ∧ distanceIntoSegment 10 12 = 2 ∧
    ¬ OpenGuidePosition 17 4 17 := by decide

-- 一周30 mm、指定4 mmは半端を切り上げて8点。実間隔は 30 / 8 mm。
example : closedGuideCount 30 4 = 8 ∧ closedGuideOffsetNumerator 30 7 = 210 ∧
    210 + 30 = 8 * 30 := by decide

example : validGuideInput 4 1000 ∧ ¬ validGuideInput 4 1001 ∧
    ¬ validGuideInput 0 8 ∧ ¬ validGuideInput 4 1 := by decide

example : seamDifference (seamSpanLength 51 1) (seamSpanLength 2 54) = 2 ∧
    seamDifference 12 13 = 1 := by decide

-- 距離は µm 単位。内側、円周、円周から 1 µm 外側まで拒否する。
example : ¬ outsideCircularHole ⟨0, 0⟩ ⟨99830, 4900⟩ 100000 1 := by decide
example : ¬ outsideCircularHole ⟨0, 0⟩ ⟨100000, 0⟩ 100000 1 := by decide
example : ¬ outsideCircularHole ⟨0, 0⟩ ⟨100001, 0⟩ 100000 1 := by decide
example : outsideCircularHole ⟨0, 0⟩ ⟨99884, 4900⟩ 100000 1 := by decide

example : distanceIntoSegment 10 12 = 2 ∧ openGuideCount (10 + 7) 4 = 5 := by decide
example : seamDifference (10 + 7) 19 = 2 := by decide

example : matchedCenterNumerator 132 0 = 132 ∧
    60 * 132 - matchedCenterNumerator 132 29 = 132 := by decide
example : 20 / matchedEndpointIntervals 5 = 5 ∧ 24 / matchedEndpointIntervals 5 = 6 := by decide

end KawaCAD.PatternElements

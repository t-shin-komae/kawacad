import spec.Geometry

/-!
# 型紙上のガイド点と合印

縫い線上の位置は、選択した進行方向に沿って開始位置から測った距離とする。
経路は端点がつながる線分・円弧、または円であり、長さは各区間の弧長を足す。
距離は共通の整数単位を用い、一周の等分位置は分母を払った有理数で表す。
-/

namespace KawaCAD.PatternElements

/-- 開区間には、開始位置から指定ピッチの整数倍の位置だけを含める。 -/
abbrev OpenGuidePosition (available pitch offset : Nat) : Prop :=
  0 < pitch ∧ offset ≤ available ∧ offset % pitch = 0

def openGuideCount (available pitch : Nat) : Nat := available / pitch + 1

theorem open_guide_stops_with_less_than_one_pitch (available pitch : Nat)
    (positive : 0 < pitch) :
    let last := (openGuideCount available pitch - 1) * pitch
    last ≤ available ∧ available < last + pitch := by
  simp only [openGuideCount, Nat.add_sub_cancel]
  have split : (available / pitch) * pitch + available % pitch = available := by
    rw [Nat.mul_comm (available / pitch) pitch]
    exact Nat.div_add_mod available pitch
  have remainder := Nat.mod_lt available positive
  omega

/-- 一周の長さ ÷ 指定ピッチを四捨五入し、最低2点にする。 -/
def closedGuideCount (length pitch : Nat) : Nat :=
  max 2 ((2 * length + pitch) / (2 * pitch))

/-- 一周を等分する位置の分子。点番号は 0 から数え、分母は点数。 -/
def closedGuideOffsetNumerator (length index : Nat) : Nat := index * length

/-- 各点の間隔と最後の点から始点へ戻る間隔は、どちらも一周の長さ ÷ 点数。 -/
theorem closed_guide_equal_spacing (length index : Nat) :
    closedGuideOffsetNumerator length (index + 1) =
      closedGuideOffsetNumerator length index + length := by
  simp [closedGuideOffsetNumerator, Nat.add_mul]

theorem closed_guide_wrap_spacing (length count : Nat) (nonempty : 0 < count) :
    closedGuideOffsetNumerator length (count - 1) + length = count * length := by
  have last : count - 1 + 1 = count := by omega
  rw [← closed_guide_equal_spacing, last, closedGuideOffsetNumerator]

/-- 採用する番号は点数未満なので、一周分進んで始点に戻る点は採用しない。 -/
theorem closed_guide_excludes_repeated_start (length count index : Nat)
    (positive : 0 < length) (inRange : index < count) :
    closedGuideOffsetNumerator length index < count * length :=
  Nat.mul_lt_mul_of_pos_right inRange positive

abbrev validGuideInput (pitch count : Nat) : Prop :=
  0 < pitch ∧ 2 ≤ count ∧ count ≤ 1000

/-- 一続きのガイドを一つの ID で扱い、各穴位置を配置順で保持する。 -/
structure StitchGuide where
  id : String
  holes : List Geometry.Point

def StitchGuide.valid (guide : StitchGuide) : Prop :=
  2 ≤ guide.holes.length ∧ guide.holes.length ≤ 1000

/-- 区間内の位置は、それまでに通過した区間の累積長を引いて求める。 -/
def distanceIntoSegment (lengthBefore distanceFromStart : Nat) : Nat :=
  distanceFromStart - lengthBefore

/-- 始点と終点の順に関係なく、経路に沿った距離で測る。 -/
def seamSpanLength (start finish : Nat) : Nat :=
  max start finish - min start finish

def seamDifference (first second : Nat) : Nat := seamSpanLength first second

/-- 丸穴は、円周とその外側の境界許容差を含めて合印を拒否する。 -/
abbrev outsideCircularHole (center position : Geometry.Point) (radius tolerance : Int) : Prop :=
  (radius + tolerance)^2 < Geometry.squaredDistance center position

/-- ガイドの所属は、選択した縫い線の所属と一致する。 -/
def guideOwnersMatch (seamOwner : Option String) (guideOwners : List (Option String)) : Bool :=
  guideOwners.all (· == seamOwner)

/-- 継ぎ目を空ける同数配置では、点の位置を分母が点数の2倍の分数で表す。 -/
def matchedCenterNumerator (length index : Nat) : Nat := (2 * index + 1) * length

theorem matched_centers_inside_span (length count index : Nat)
    (positive : 0 < length) (inRange : index < count) :
    0 < matchedCenterNumerator length index ∧ matchedCenterNumerator length index < (2 * count) * length := by
  unfold matchedCenterNumerator
  constructor
  · exact Nat.mul_pos (by omega) positive
  · exact Nat.mul_lt_mul_of_pos_right (by omega) positive

/-- 両端が縫い止まりの場合、隣り合う点の間隔の数は点数より1つ少ない。 -/
def matchedEndpointIntervals (count : Nat) : Nat := count - 1

/-- 線分の長さが変わっても、基準端からの距離は同じ単位の値を使う。 -/
def fixedStitchPosition (start finish : Int) (fromStart : Bool) (distance : Nat) : Int :=
  let direction := if start ≤ finish then (1 : Int) else -1
  if fromStart then start + distance * direction else finish - distance * direction

def fixedStitchFits (start finish : Int) (distance : Nat) : Bool :=
  distance ≤ (finish - start).natAbs

example : fixedStitchPosition 20 0 false 2 = 2 ∧
    fixedStitchPosition 20 (-10) false 2 = -8 ∧
    fixedStitchFits 20 19 2 = false := by decide

/-- 線分を平行移動すると、同じ比率で置いたガイド点も同じ量だけ移動する。 -/
def guideCoordinateNumerator (start finish : Int) (index count : Nat) : Int :=
  start * count + (finish - start) * index

theorem guide_follows_translation (start finish delta : Int) (index count : Nat) :
    guideCoordinateNumerator (start + delta) (finish + delta) index count =
      guideCoordinateNumerator start finish index count + delta * count := by
  unfold guideCoordinateNumerator
  rw [show finish + delta - (start + delta) = finish - start by omega, Int.add_mul]
  omega

end KawaCAD.PatternElements

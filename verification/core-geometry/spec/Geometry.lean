import Std

/-!
# 整数座標で検証する幾何の性質

矩形オフセット、直線の交点、反射、ベジェ曲線、円弧上の位置比率を扱う。
共通分母や倍率を明示して、整数式での定理と浮動小数点のしきい値を使う回帰例の前提を区別する。
-/

namespace KawaCAD.Geometry

/-- 整数格子上の厳密な座標。格子の単位は各モデルや例で定める。 -/
structure Point where
  x : Int
  y : Int
  deriving DecidableEq

abbrev Edge := Point × Point

def loopPairs (items : List α) : List (α × α) :=
  items.zip (items.drop 1 ++ items.take 1)

abbrev nondegenerate (edge : Edge) : Prop := edge.1 ≠ edge.2

-- 矩形の内側オフセットでは、向かい合う支持直線の間に内部が残る必要がある。
-- 厳密な不等号を使い、向かい合う辺が重なる距離を除外する。
abbrev rectangleInsetValid (width height distance : Int) : Prop :=
  0 < distance ∧ distance < width - distance ∧ distance < height - distance

def rectangleInsetHasInterior (width height distance : Int) : Prop :=
  ∃ x y : Int, 2 * distance < x ∧ x < 2 * (width - distance) ∧
    2 * distance < y ∧ y < 2 * (height - distance)

-- 内部点の座標の単位を 0.5 mm とする。
-- これにより、整数 mm で表した幅が最小でも、境界に触れない内部点を表せる。
theorem rectangle_inset_has_interior_iff (width height distance : Int)
    (positive : 0 < distance) :
    rectangleInsetValid width height distance ↔
      rectangleInsetHasInterior width height distance := by
  constructor
  · rintro ⟨_, horizontal, vertical⟩
    exact ⟨width, height, by omega, by omega, by omega, by omega⟩
  · rintro ⟨x, y, left, right, bottom, top⟩
    exact ⟨positive, by omega, by omega⟩

/-- 内側へ移動した4本の支持直線について、隣り合う直線の交点を求める。交点を結べること自体は、内側に領域が残る証拠にはならない。 -/
def rectangleMiter (width height distance : Int) : List Edge :=
  loopPairs [⟨distance, distance⟩, ⟨width - distance, distance⟩,
    ⟨width - distance, height - distance⟩, ⟨distance, height - distance⟩]

theorem valid_square_inset :
    rectangleInsetValid 10 10 2 ∧
      (rectangleMiter 10 10 2).all (fun edge => decide (nondegenerate edge)) = true := by
  decide

theorem square_inset_collapses_at_half_width :
    ¬ rectangleInsetValid 10 10 5 ∧
      (rectangleMiter 10 10 5).all (fun edge => decide (¬ nondegenerate edge)) = true := by
  decide

theorem square_miters_can_reappear_beyond_half_width :
    ¬ rectangleInsetValid 10 10 6 ∧
      (rectangleMiter 10 10 6).all (fun edge => decide (nondegenerate edge)) = true ∧
      (rectangleMiter 10 10 6).head? = some (⟨6, 6⟩, ⟨4, 6⟩) := by
  decide

theorem rectangle_inset_valid_at_every_positive_integer_scale (width height distance scale : Int)
    (positive : 0 < scale) :
    rectangleInsetValid (scale*width) (scale*height) (scale*distance) ↔
      rectangleInsetValid width height distance := by
  simp only [rectangleInsetValid, ← Int.mul_sub]
  constructor
  · rintro ⟨d, w, h⟩
    refine ⟨?_, ?_, ?_⟩
    · by_cases nonpositive : distance ≤ 0
      · have := Int.mul_nonpos_of_nonneg_of_nonpos (Int.le_of_lt positive) nonpositive
        omega
      · omega
    · by_cases reverse : width - distance ≤ distance
      · have := Int.mul_le_mul_of_nonneg_left reverse (Int.le_of_lt positive)
        omega
      · omega
    · by_cases reverse : height - distance ≤ distance
      · have := Int.mul_le_mul_of_nonneg_left reverse (Int.le_of_lt positive)
        omega
      · omega
  · rintro ⟨d, w, h⟩
    exact ⟨Int.mul_pos positive d, Int.mul_lt_mul_of_pos_left w positive,
      Int.mul_lt_mul_of_pos_left h positive⟩

-- 同じ辺の両端をトリムしても、接点と接点の間に正の長さが残る必要がある。
theorem fillet_shared_edge_has_positive_remainder_iff (length left right : Int) :
    0 < length - left - right ↔ left + right < length := by omega

def rightAngleSquareFilletFits (width radius : Int) : Bool :=
  decide (0 < radius ∧ 0 < width - radius - radius)

theorem square_fillet_requires_positive_radius_below_half_width (width radius : Int) :
    rightAngleSquareFilletFits width radius = true ↔ 0 < radius ∧ 2*radius < width := by
  simp only [rightAngleSquareFilletFits, decide_eq_true_eq]
  omega

-- 重複のない線分を接続順に並べた閉輪郭を対象とする。この関数は辺数と接続を調べ、凸性は別途評価する。
def closedFilletConnectedPath (edges : List Edge) : Bool :=
  decide (3 ≤ edges.length) &&
    edges.all (fun edge => decide (nondegenerate edge)) &&
    (loopPairs edges).all (fun (first, next) => decide (first.2 = next.1))

def cross (a b : Point) : Int := a.x * b.y - a.y * b.x

def direction (edge : Edge) : Point :=
  ⟨edge.2.x - edge.1.x, edge.2.y - edge.1.y⟩

-- 半径を当てはめる前に、符号付き面積と隣接辺の回転の向きで凸性を調べるモデル。
-- この関数単体では、自己交差のない入力であることを前提とする。
def closedFilletConvexityGate (edges : List Edge) : Bool :=
  let doubleArea := (edges.map (fun edge => cross edge.1 edge.2)).sum
  let orientation : Int := if 0 < doubleArea then 1 else -1
  decide (doubleArea ≠ 0) &&
    (loopPairs edges).all fun (first, next) =>
      decide (0 < orientation * cross (direction first) (direction next))

/-- 閉じた線分輪郭のフィレットでは、事前検証と確定が同じ参照元条件を使う。
    指定した半径でトリム範囲が収まるかは確定時に評価する。 -/
def filletPreflight (simpleClosed strictlyConvex : Bool) : Bool :=
  simpleClosed && strictlyConvex

def filletCommit (simpleClosed strictlyConvex radiusFits : Bool) : Bool :=
  filletPreflight simpleClosed strictlyConvex && radiusFits

theorem commit_requires_the_same_source_eligibility (simple convex fits : Bool)
    (ok : filletCommit simple convex fits = true) : filletPreflight simple convex = true := by
  simp only [filletCommit, Bool.and_eq_true] at ok
  exact ok.1

def concaveContour : List Edge :=
  loopPairs [⟨0, 0⟩, ⟨10, 0⟩, ⟨10, 10⟩, ⟨5, 5⟩, ⟨0, 10⟩]

theorem concave_contour_is_connected_but_fails_convexity :
    closedFilletConnectedPath concaveContour = true ∧
      closedFilletConvexityGate concaveContour = false := by
  decide

-- 角度の単位は整数の度とする。端点の方向は1周ごとに繰り返すが、符号付き掃引角には進んだ向きと量が残る。
abbrev sameSignedSweep (lhs rhs : Int) : Prop := lhs = rhs

def normalizeAngle (degrees : Int) : Int :=
  let turn := degrees % 360
  if 180 < turn then turn - 360 else turn

theorem normalized_angle_forgets_full_turn (degrees : Int) :
    normalizeAngle (degrees + 360) = normalizeAngle degrees := by
  have sameRemainder : (degrees + 360) % 360 = degrees % 360 := by omega
  simp only [normalizeAngle, sameRemainder]

theorem long_and_short_arc_sweeps_compare_equal_after_normalization :
    ¬ sameSignedSweep 270 (-90) ∧ normalizeAngle 270 = normalizeAngle (-90) := by
  decide

theorem equal_endpoint_directions_can_represent_conflicting_sweeps :
    normalizeAngle 270 = normalizeAngle (-90) ∧
      ¬ (∃ sweep : Int, sameSignedSweep sweep 270 ∧ sameSignedSweep sweep (-90)) := by
  refine ⟨long_and_short_arc_sweeps_compare_equal_after_normalization.2, ?_⟩
  rintro ⟨_, rfl, same⟩
  exact long_and_short_arc_sweeps_compare_equal_after_normalization.1 same

def dot (a b : Point) : Int := a.x * b.x + a.y * b.y

section SupportingLines

def Point.add (a b : Point) : Point := ⟨a.x + b.x, a.y + b.y⟩

def Point.sub (a b : Point) : Point := ⟨a.x - b.x, a.y - b.y⟩

def Point.scale (k : Int) (p : Point) : Point := ⟨k * p.x, k * p.y⟩

-- 媒介変数を分子と分母で表し、両端を含む区間に入るか調べる。丸めずに比較し、分母の正負をどちらも扱う。
abbrev withinSegment (numerator denominator : Int) : Prop :=
  (0 < denominator ∧ 0 ≤ numerator ∧ numerator ≤ denominator) ∨
    (denominator < 0 ∧ denominator ≤ numerator ∧ numerator ≤ 0)

theorem within_segment_independent_of_determinant_sign (n d : Int) :
    withinSegment n d ↔ withinSegment (-n) (-d) := by
  unfold withinSegment
  omega

theorem within_segment_independent_of_endpoint_order (n d : Int) :
    withinSegment n d ↔ withinSegment (d - n) d := by
  unfold withinSegment
  omega

-- 平行でない2本の支持直線の交点を表す媒介変数。
-- 共通の分母を使い、対象の直線上では t、もう一方の直線上では u として表す。
structure IntersectionParameters where
  denominator : Int
  firstNumerator : Int
  secondNumerator : Int
  deriving DecidableEq

def intersectionParameters (first second : Edge) : IntersectionParameters :=
  let r := direction first
  let s := direction second
  let delta := second.1.sub first.1
  ⟨cross r s, cross delta s, cross delta r⟩

-- 共通分母を払うと、分数座標にある交点も含め、両直線から得た座標がすべての整数座標入力で厳密に一致する。
theorem intersection_parameters_give_same_point (first second : Edge) :
    let p := intersectionParameters first second
    (first.1.scale p.denominator).add ((direction first).scale p.firstNumerator) =
      (second.1.scale p.denominator).add ((direction second).scale p.secondNumerator) := by
  rcases first with ⟨⟨ax, ay⟩, aEnd⟩
  rcases second with ⟨⟨bx, byy⟩, bEnd⟩
  unfold intersectionParameters
  dsimp only
  -- 両直線の端点座標から方向ベクトルを取り出し、式の展開に使う。
  generalize direction ((⟨ax, ay⟩ : Point), aEnd) = r
  generalize direction ((⟨bx, byy⟩ : Point), bEnd) = s
  rcases r with ⟨rx, ry⟩
  rcases s with ⟨sx, sy⟩
  simp only [intersectionParameters, Point.scale, Point.add, Point.sub, cross, Point.mk.injEq]
  constructor <;>
    simp only [Int.sub_mul, Int.mul_sub, Int.add_mul, Int.mul_add] <;>
    simp only [Int.mul_comm, Int.mul_left_comm, Int.mul_right_comm] <;> omega

def transverseSegmentsIntersect (first second : Edge) : Bool :=
  let p := intersectionParameters first second
  decide (withinSegment p.firstNumerator p.denominator ∧
    withinSegment p.secondNumerator p.denominator)

-- トリム・延長では、対象の支持直線と有限の境界線分の交点を使う。
-- 延長で交点が対象線分の外側にあっても、境界線分上にあれば候補にできる。
def targetTransverseIntersectionOnBoundary (target boundary : Edge) : Bool :=
  let p := intersectionParameters target boundary
  decide (withinSegment p.secondNumerator p.denominator)

theorem extension_reaches_boundary_outside_the_original_target :
    let target : Edge := (⟨0, 0⟩, ⟨2, 0⟩)
    let boundary : Edge := (⟨3, -1⟩, ⟨3, 1⟩)
    targetTransverseIntersectionOnBoundary target boundary = true ∧ transverseSegmentsIntersect target boundary = false := by
  decide

theorem extension_cannot_use_the_boundarys_supporting_line_only :
    targetTransverseIntersectionOnBoundary (⟨0, 0⟩, ⟨2, 0⟩) (⟨3, 1⟩, ⟨3, 2⟩) = false := by
  decide

-- 不具合の再現に使う旧しきい値。座標を nm で表すと、行列式に対する 10⁻⁶ mm² は 1,000,000 nm² に相当する。
def miterPassesDeterminantCutoff (first second : Edge) : Bool :=
  decide (1_000_000 < (intersectionParameters first second).denominator.natAbs)

theorem miter_cutoff_depends_on_scale_even_at_a_right_angle :
    let small : Edge := (⟨0, 100⟩, ⟨500, 100⟩)
    let smallNext : Edge := (⟨400, 0⟩, ⟨400, 500⟩)
    let large : Edge := (⟨0, 1000⟩, ⟨5000, 1000⟩)
    let largeNext : Edge := (⟨4000, 0⟩, ⟨4000, 5000⟩)
    dot (direction small) (direction smallNext) = 0 ∧
    dot (direction large) (direction largeNext) = 0 ∧
    transverseSegmentsIntersect small smallNext = true ∧
    transverseSegmentsIntersect large largeNext = true ∧
      miterPassesDeterminantCutoff small smallNext = false ∧
      miterPassesDeterminantCutoff large largeNext = true := by
  decide

end SupportingLines

section Reflection

def leftNormal (axis : Point) : Point := ⟨-axis.y, axis.x⟩

-- 入力は対称軸上の任意の点から見た変位。出力に軸方向ベクトルの長さの二乗を掛けておき、整数式のまま厳密に比較する。
def reflectedDisplacementScaled (axis relative : Point) : Point :=
  let normal := leftNormal axis
  (relative.scale (dot normal normal)).sub (normal.scale (2 * dot relative normal))

private theorem dot_scaled_difference (a b v : Point) (k m : Int) :
    dot ((a.scale k).sub (b.scale m)) v = k * dot a v - m * dot b v := by
  simp only [dot, Point.sub, Point.scale, Int.sub_mul, Int.mul_assoc, Int.mul_add]
  omega

theorem reflection_preserves_parallel_component (axis relative : Point) :
    dot (reflectedDisplacementScaled axis relative) axis =
      dot (leftNormal axis) (leftNormal axis) * dot relative axis := by
  have orthogonal : dot (leftNormal axis) axis = 0 := by
    simp [dot, leftNormal, Int.mul_comm, Int.mul_neg]
    omega
  unfold reflectedDisplacementScaled
  rw [dot_scaled_difference, orthogonal, Int.mul_zero, Int.sub_zero]

theorem reflection_negates_normal_component (axis relative : Point) :
    dot (reflectedDisplacementScaled axis relative) (leftNormal axis) =
      -(dot (leftNormal axis) (leftNormal axis) * dot relative (leftNormal axis)) := by
  unfold reflectedDisplacementScaled
  rw [dot_scaled_difference]
  have reorder (a b : Int) : (2 * a) * b = 2 * (b * a) := by
    rw [Int.mul_assoc, Int.mul_comm a b]
  rw [reorder]
  omega

end Reflection

section CubicBezier

structure Cubic where
  start : Point
  startHandle : Point
  endHandle : Point
  finish : Point

def Cubic.reversed (c : Cubic) : Cubic :=
  ⟨c.finish, c.endHandle, c.startHandle, c.start⟩

-- 媒介変数を t = right / (left + right) とする。各補間段階では分子だけを計算するため、3段を経た最終結果の分母は (left + right)^3 になる。
def blend (left right : Int) (a b : Point) : Point :=
  (a.scale left).add (b.scale right)

def Cubic.pointNumerator (c : Cubic) (left right : Int) : Point :=
  let mix := blend left right
  let a := mix c.start c.startHandle
  let b := mix c.startHandle c.endHandle
  let d := mix c.endHandle c.finish
  mix (mix a b) (mix b d)

private theorem blend_swap (left right : Int) (a b : Point) :
    blend right left b a = blend left right a b := by
  simp [blend, Point.add, Point.scale, Int.add_comm]

theorem cubic_reversal_changes_parameter_to_its_complement (c : Cubic) (left right : Int) :
    c.reversed.pointNumerator right left = c.pointNumerator left right := by
  simp only [Cubic.reversed, Cubic.pointNumerator, blend_swap right left]

theorem cubic_interpolates_start (c : Cubic) : c.pointNumerator 1 0 = c.start := by
  cases c
  simp [Cubic.pointNumerator, blend, Point.scale, Point.add]

theorem cubic_interpolates_end (c : Cubic) : c.pointNumerator 0 1 = c.finish := by
  cases c
  simp [Cubic.pointNumerator, blend, Point.scale, Point.add]

-- 3組の制御点の差を3倍した値に、2次のド・カステリョー法を適用して一階微分を求める。
-- 補間が2段なので、共通分母は (left + right)^2 になる。
def Cubic.derivativeNumerator (c : Cubic) (left right : Int) : Point :=
  let mix := blend left right
  let a := (c.startHandle.sub c.start).scale 3
  let b := (c.endHandle.sub c.startHandle).scale 3
  let d := (c.finish.sub c.endHandle).scale 3
  mix (mix a b) (mix b d)

theorem cubic_derivative_at_start (c : Cubic) :
    c.derivativeNumerator 1 0 = (c.startHandle.sub c.start).scale 3 := by
  simp [Cubic.derivativeNumerator, blend, Point.scale, Point.add]

theorem cubic_derivative_at_end (c : Cubic) :
    c.derivativeNumerator 0 1 = (c.finish.sub c.endHandle).scale 3 := by
  simp [Cubic.derivativeNumerator, blend, Point.scale, Point.add]

theorem moving_bezier_endpoint_and_handle_preserves_tangent (endpoint handle delta : Point) :
    (handle.add delta).sub (endpoint.add delta) = handle.sub endpoint := by
  simp only [Point.add, Point.sub, Point.mk.injEq]
  exact ⟨by omega, by omega⟩

def stationaryMidpointCurve : Cubic :=
  ⟨⟨0, 0⟩, ⟨2, 0⟩, ⟨0, 0⟩, ⟨2, 0⟩⟩

theorem distinct_bezier_endpoint_handles_allow_an_interior_stationary_point :
    let c := stationaryMidpointCurve
    c.start ≠ c.startHandle ∧ c.finish ≠ c.endHandle ∧
      c.derivativeNumerator 1 1 = ⟨0, 0⟩ := by
  decide

end CubicBezier

section ArcPlacement

-- 保存した位置比率を分子と分母で表し、始点からの符号付き角変位を求める。
-- 分母は正とし、結果はその分母を掛けた度数で表す。
def arcAngleNumerator (start sweep numerator denominator : Int) : Int :=
  start * denominator + sweep * numerator

theorem reversing_arc_preserves_position_with_complementary_ratio (start sweep n d : Int) :
    arcAngleNumerator (start + sweep) (-sweep) (d - n) d =
      arcAngleNumerator start sweep n d := by
  simp only [arcAngleNumerator, Int.add_mul, Int.mul_sub, Int.neg_mul]
  omega

theorem same_arc_endpoint_does_not_imply_same_stitch_midpoint :
    normalizeAngle (arcAngleNumerator 0 270 1 1) =
      normalizeAngle (arcAngleNumerator 0 (-90) 1 1) ∧
    arcAngleNumerator 0 270 1 2 % 720 ≠
      arcAngleNumerator 0 (-90) 1 2 % 720 := by
  decide

-- 正の掃引が1周未満の円弧で、旧 Core の配置を再現する。
-- 始点からの角度差を1周に折り返して掃引の上限で切り詰めると、近い始点を見落とす場合がある。
def clampedForwardArcOffset (start sweep clickAngle : Int) : Int :=
  min ((clickAngle - start) % 360) sweep

def squaredDistance (a b : Point) : Int :=
  let delta := a.sub b
  dot delta delta

theorem quarter_arc_start_is_nearest_to_point_below_center (p : Point)
    (onCircle : p.x * p.x + p.y * p.y = 100) (aboveCenter : 0 ≤ p.y) :
    squaredDistance ⟨0, -10⟩ ⟨10, 0⟩ ≤ squaredDistance ⟨0, -10⟩ p := by
  simp only [squaredDistance, Point.sub, dot, Int.zero_sub, Int.neg_mul, Int.mul_neg,
    Int.sub_mul, Int.mul_sub, Int.mul_comm]
  omega

theorem arc_projection_clamps_to_end_even_when_only_start_is_in_range :
    clampedForwardArcOffset 0 90 (-90) = 90 ∧
    squaredDistance ⟨0, -10⟩ ⟨10, 0⟩ ≤ 15 * 15 ∧
    15 * 15 < squaredDistance ⟨0, -10⟩ ⟨0, 10⟩ := by
  decide

end ArcPlacement

/-- 二乗が等しい整数の候補は、絶対値が同じ正負の値に尽きる。 -/
theorem equal_squares_give_two_branches (x reach : Int) (equal : x*x = reach*reach) :
    x = reach ∨ x = -reach := by
  have product : (x - reach) * (x + reach) = 0 := by
    rw [Int.mul_add, Int.sub_mul, Int.sub_mul, Int.mul_comm reach x]
    omega
  rcases Int.mul_eq_zero.mp product with positive | negative
  · exact Or.inl (by omega)
  · exact Or.inr (by omega)

/-- 二乗は符号にかかわらず非負になる。 -/
theorem square_nonnegative (x : Int) : 0 ≤ x*x := by
  by_cases nonnegative : 0 ≤ x
  · exact Int.mul_nonneg nonnegative nonnegative
  · exact Int.mul_nonneg_of_nonpos_of_nonpos (by omega) (by omega)

/-- 両端点に接続する円弧の中心は、両端から等距離にある。 -/
abbrev compatibleArcCenter (center start finish : Point) : Prop :=
  start ≠ finish ∧ squaredDistance center start = squaredDistance center finish

example : compatibleArcCenter ⟨0, 37⟩ ⟨-20, 0⟩ ⟨20, 0⟩ := by decide
example : ¬compatibleArcCenter ⟨3, 37⟩ ⟨-20, 0⟩ ⟨20, 0⟩ := by decide

end KawaCAD.Geometry

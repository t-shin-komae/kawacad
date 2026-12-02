import models.ShapeSelection

/-!
# 駆動寸法を変更できる具体例

固定点と既存拘束を保てる座標を構成し、寸法変更に成立する解があることを示す。
1つの成立例は解の存在を示すが、解の一意性、優先順位、数値ソルバーがその解を発見することまでは保証しない。
-/

namespace KawaCAD.FeasibleUpdates
open EditContract (classifyEdit SearchEvidence Outcome)
open KawaCAD.Constraints

abbrev Position := Point Int

def target (id : Id) : PointTarget := .entity id

private def context (entities : List (Id × Entity Int)) (anchors : List (Id × Position))
    (size : Int) : Context Int where
  entity := fun id => (entities.find? (fun pair => pair.1 == id)).map Prod.snd
  offsetLine := fun _ _ => none
  offsetCircle := fun _ => none
  parameter := fun id => if id = "size" then some size else none
  fixedBefore := fun t => match t with
    | .entity id => (anchors.find? (fun pair => pair.1 == id)).map Prod.snd
    | .control .. => none
  -- この例の拘束には角度が含まれないため、三角関数の値は判定に使われない。
  sinDegrees := fun _ => 0
  cosDegrees := fun _ => 1

def distanceWithSupport : List (Constraint Int) :=
  [.fixed (target "a"), .distance (target "a") (target "b") (.parameter "size"),
    .pointOnLine (target "b") (.entity "edge")]

def supportContext (size bx shift : Int) : Context Int :=
  context [("a", .point ⟨0,0⟩), ("b", .point ⟨bx,12⟩),
    ("edge", .line (⟨shift,12⟩, ⟨shift + 20,12⟩))] [("a", ⟨0,0⟩)] size

-- 支持線分には水平方向へ平行移動する自由度が残る。
-- 直線上拘束は支持直線への所属を要求するので、交点が線分の端点の外側にあっても成立する。
theorem point_on_line_change_has_solutions_with_free_segment_translation (shift : Int) :
    allSatisfied (supportContext 15 9 shift) distanceWithSupport := by
  simp [allSatisfied, distanceWithSupport, supportContext, context, target, holds, has,
    pointAt, positiveLength, Length.resolve, normSq, dot, sub, supportedLine, lineAt,
    signedAreaToLine, direction, cross]
  exact ⟨⟨shift,12⟩, ⟨shift + 20,12⟩, ⟨rfl,rfl⟩, by simp⟩

theorem current_point_on_line_state_is_feasible :
    allSatisfied (supportContext 13 5 0) distanceWithSupport := by
  simp [allSatisfied, distanceWithSupport, supportContext, context, target, holds, has,
    pointAt, positiveLength, Length.resolve, normSq, dot, sub, supportedLine, lineAt,
    signedAreaToLine, direction, cross]
  exact ⟨⟨0,12⟩, ⟨20,12⟩, ⟨rfl,rfl⟩, by decide⟩

theorem preferred_point_when_the_support_line_stays_at_its_old_height :
    let problem := KawaCAD.ShapeSelection.circleSlice 5 12 15
    problem.covers [9, -9] ∧
      KawaCAD.ShapeSelection.decideUpdate problem [9,-9] true = .accepted 9 := by
  exact ⟨KawaCAD.ShapeSelection.circle_slice_branches_are_exhaustive 5 12 15 9 (by decide),
    by decide⟩

def circleRules : List (Constraint Int) :=
  [.radius "left" (.parameter "size"), .pointOnCircle (target "b") "left",
   .radius "right" (.parameter "size"), .pointOnCircle (target "b") "right"]

def twoCircleContext (size : Int) (position : Position) : Context Int :=
  context [("b", .point position), ("left", .circle ⟨⟨-4,0⟩,size⟩),
    ("right", .circle ⟨⟨4,0⟩,size⟩)] [] size

theorem two_tangent_circles_open_two_valid_branches :
    allSatisfied (twoCircleContext 4 ⟨0,0⟩) circleRules ∧
    allSatisfied (twoCircleContext 5 ⟨0,3⟩) circleRules ∧
    allSatisfied (twoCircleContext 5 ⟨0,-3⟩) circleRules := by
  simp [allSatisfied, twoCircleContext, circleRules, context, target, holds, has, radiusAt,
    pointAt, circleAt, positiveLength, Length.resolve, normSq, dot, sub]

theorem common_point_cannot_stay_on_the_line_of_centers_after_expansion (x : Int)
    (left : (x+4)*(x+4) = 25) (right : (x-4)*(x-4) = 25) : False := by
  simp only [Int.add_mul, Int.mul_add, Int.sub_mul, Int.mul_sub, Int.mul_comm] at left right
  have zero : x = 0 := by omega
  subst x
  contradiction

def fixedCircleRules (reverse : Bool) : List (Constraint Int) :=
  [.fixed (target "a"), .pointOnCircle (target "a") "circle",
    if reverse then .distance (target "b") (target "a") (.parameter "size")
    else .distance (target "a") (target "b") (.parameter "size")]

def fixedCircleContext (size : Int) (a b : Position) : Context Int :=
  context [("a", .point a), ("b", .point b), ("circle", .circle ⟨⟨0,0⟩,5⟩)]
    [("a", ⟨-5,0⟩)] size

-- A と参照円を元の状態に保ったまま、B は複数の方向へ移動できる。
-- 距離拘束の2つの対象を入れ替えても、成立条件は変わらない。
theorem moving_the_free_point_can_preserve_the_fixed_point_in_both_target_orders :
    allSatisfied (fixedCircleContext 20 ⟨-5,0⟩ ⟨-25,0⟩) (fixedCircleRules true) ∧
    allSatisfied (fixedCircleContext 20 ⟨-5,0⟩ ⟨-25,0⟩) (fixedCircleRules false) ∧
    allSatisfied (fixedCircleContext 20 ⟨-5,0⟩ ⟨-5,20⟩) (fixedCircleRules true) := by
  simp [allSatisfied, fixedCircleContext, fixedCircleRules, context, target, holds, has, pointAt,
    circleAt, positiveLength, Length.resolve, normSq, dot, sub]

def fixedEndRules : List (Constraint Int) :=
  [.fixed (.control "edge" (.endpoint .finish)), .segmentLength "edge" (.parameter "size")]

def fixedEndContext (size : Int) (start : Position) : Context Int :=
  { context [("edge", .line (start, ⟨10,0⟩))] [] size with
    fixedBefore := fun t => if t = .control "edge" (.endpoint .finish) then some ⟨10,0⟩ else none }

theorem line_length_can_change_in_more_than_one_direction_around_fixed_end :
    allSatisfied (fixedEndContext 10 ⟨0,0⟩) fixedEndRules ∧
    allSatisfied (fixedEndContext 20 ⟨-10,0⟩) fixedEndRules ∧
    allSatisfied (fixedEndContext 20 ⟨10,20⟩) fixedEndRules := by
  simp [allSatisfied, fixedEndContext, fixedEndRules, context, holds, has, pointAt,
    End.select, lineAt, direction, positiveLength, Length.resolve, normSq, dot, sub]

  exact ⟨⟨⟨0,0⟩, ⟨10,0⟩, ⟨rfl,rfl⟩, by decide⟩,
    ⟨⟨-10,0⟩, ⟨10,0⟩, ⟨rfl,rfl⟩, by decide⟩,
    ⟨⟨10,20⟩, ⟨10,0⟩, ⟨rfl,rfl⟩, by decide⟩⟩

def twoDistanceRules : List (Constraint Int) :=
  [.fixed (target "a"), .fixed (target "c"),
    .distance (target "a") (target "b") (.parameter "size"),
    .distance (target "c") (target "b") (.fixedMm 5)]

def twoDistanceContext (size : Int) (b : Position) : Context Int :=
  context [("a", .point ⟨0,0⟩), ("c", .point ⟨0,8⟩), ("b", .point b)]
    [("a",⟨0,0⟩), ("c",⟨0,8⟩)] size

theorem two_distances_can_move_to_a_tangent_solution :
    allSatisfied (twoDistanceContext 5 ⟨3,4⟩) twoDistanceRules ∧
    allSatisfied (twoDistanceContext 3 ⟨0,3⟩) twoDistanceRules := by
  simp [allSatisfied, twoDistanceContext, twoDistanceRules, context, target, holds, has,
    pointAt, positiveLength, Length.resolve, normSq, dot, sub]

-- 固定2点からの距離の組が両立しない例。ほかの図形や支持線分に自由度が残っていても、この距離の矛盾は解消できない。
theorem two_distances_really_conflict_if_their_sum_is_too_small (x y : Int)
    (first : x*x + y*y = 4) (second : x*x + (y-8)*(y-8) = 25) : False := by
  simp only [Int.sub_mul, Int.mul_sub, Int.mul_comm] at second
  omega

theorem driving_distance_witness_justifies_acceptance :
    let admitted := fun x : Int =>
      Constraints.allSatisfied (FeasibleUpdates.supportContext 15 x 0) FeasibleUpdates.distanceWithSupport
    classifyEdit true (SearchEvidence.witness (admitted := admitted) 9
      (FeasibleUpdates.point_on_line_change_has_solutions_with_free_segment_translation 0)) =
        Outcome.accepted 9 := rfl

private theorem component_le_radius (x y radius : Int) (positive : 0 ≤ radius)
    (distance : x*x + y*y = radius*radius) : y ≤ radius := by
  by_cases h : y ≤ radius
  · exact h
  · have product : 0 < (y-radius)*(y+radius) := Int.mul_pos (by omega) (by omega)
    rw [Int.mul_add, Int.sub_mul, Int.sub_mul, Int.mul_comm radius y] at product
    have nonnegative := Geometry.square_nonnegative x
    omega

-- 共通分母を払って整数の式にする。この証明は有理座標のすべての候補を対象とする。
-- 座標格子の細かさや数値探索の手順には依存しない。
theorem impossible_distance_pair_at_any_rational_scale (x y denominator : Int)
    (positive : 0 < denominator)
    (first : x*x + y*y = (2*denominator)*(2*denominator))
    (second : x*x + (y-8*denominator)*(y-8*denominator) =
      (5*denominator)*(5*denominator)) : False := by
  have upper := component_le_radius x y (2*denominator) (by omega) first
  have flipped : x*x + (8*denominator-y)*(8*denominator-y) =
      (5*denominator)*(5*denominator) := by
    have neg : 8*denominator-y = -(y-8*denominator) := by omega
    rw [neg, Int.neg_mul, Int.mul_neg, Int.neg_neg]
    exact second
  have lower := component_le_radius x (8*denominator-y) (5*denominator) (by omega) flipped
  omega

/-- 半径13の円周は、中心を弦のどちら側に置いても2つの固定点を通せる。 -/
theorem two_fixed_points_allow_two_circle_centers (y : Int) (side : y = 12 ∨ y = -12) :
    let sketch := context
      [("a", .point ⟨0,0⟩), ("b", .point ⟨10,0⟩), ("c", .circle ⟨⟨5,y⟩,13⟩)]
      [("a", ⟨0,0⟩), ("b", ⟨10,0⟩)] 13
    allSatisfied sketch [.fixed (target "a"), .fixed (target "b"),
      .pointOnCircle (target "a") "c", .pointOnCircle (target "b") "c",
      .radius "c" (.parameter "size")] := by
  rcases side with h | h <;> subst y <;>
    simp [allSatisfied, context, target, holds, has, pointAt, circleAt, radiusAt,
      positiveLength, Length.resolve, normSq, dot, sub]

/-- 半円の両端を固定して半径を5から13に変える。新しい円弧の端点方向は
    分母13を払ったベクトルで表し、変更後の端点が同じ座標に戻ることを確かめる。 -/
theorem arc_radius_increase_can_preserve_both_endpoints :
    let center : Position := ⟨0,12⟩
    let start : Position := ⟨5,-12⟩
    let finish : Position := ⟨-5,-12⟩
    normSq start = 13 * 13 ∧ normSq finish = 13 * 13 ∧
      add center start = ⟨5,0⟩ ∧ add center finish = ⟨-5,0⟩ ∧
      dot start finish = 119 := by decide

/-- 2点を固定して水平距離をすべて指定しても、第3点の高さは自由に選べる。 -/
theorem fixed_points_and_horizontal_distances_leave_vertical_motion (y : Int) :
    let sketch := context
      [("a", .point ⟨0,0⟩), ("b", .point ⟨10,0⟩), ("c", .point ⟨20,y⟩)]
      [("a", ⟨0,0⟩), ("b", ⟨10,0⟩)] 0
    allSatisfied sketch [.fixed (target "a"), .fixed (target "b"),
      .horizontalDistance (target "a") (target "b") (.fixedMm 10),
      .horizontalDistance (target "b") (target "c") (.fixedMm 10),
      .horizontalDistance (target "a") (target "c") (.fixedMm 20)] := by
  simp [allSatisfied, context, target, holds, has, pointAt, positiveLength, Length.resolve]

/-- 5点すべての組に座標差を指定しても、全点共通の並進と各点の直交方向の座標は自由に選べる。 -/
theorem axis_distance_cycles_leave_six_free_coordinates
    (vertical : Bool) (origin a b c d e : Int) :
    let position := fun x y : Int => if vertical then (⟨y,x⟩ : Position) else ⟨x,y⟩
    let points := [("a", .point (position origin a)), ("b", .point (position (origin+10) b)),
      ("c", .point (position (origin+20) c)), ("d", .point (position (origin+30) d)),
      ("e", .point (position (origin+40) e))]
    let distances : List (Id × Id × Int) :=
      [("a","b",10), ("a","c",20), ("a","d",30), ("a","e",40), ("b","c",10),
        ("b","d",20), ("b","e",30), ("c","d",10), ("c","e",20), ("d","e",10)]
    let rules := distances.map fun (u,v,mm) =>
      if vertical then Constraint.verticalDistance (target u) (target v) (.fixedMm mm)
      else Constraint.horizontalDistance (target u) (target v) (.fixedMm mm)
    allSatisfied (context points [] 0) rules := by
  cases vertical <;>
    simp [allSatisfied, context, target, holds, has, pointAt, positiveLength, Length.resolve] <;>
    omega

end KawaCAD.FeasibleUpdates

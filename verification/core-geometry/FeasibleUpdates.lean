import ShapeSelection

namespace KawaCAD.FeasibleUpdates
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
  -- These examples have no angular constraints.
  sinDegrees := fun _ => 0
  cosDegrees := fun _ => 1

def distanceWithSupport : List (Constraint Int) :=
  [.fixed (target "a"), .distance (target "a") (target "b") (.parameter "size"),
    .pointOnLine (target "b") (.entity "edge")]

def supportContext (size bx shift : Int) : Context Int :=
  context [("a", .point ⟨0,0⟩), ("b", .point ⟨bx,12⟩),
    ("edge", .line (⟨shift,12⟩, ⟨shift + 20,12⟩))] [("a", ⟨0,0⟩)] size

-- A free horizontal translation of the supporting segment remains; the
-- rule is incidence on its supporting line, including beyond its ends.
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
      KawaCAD.ShapeSelection.decideUpdate problem [9,-9] true = .accept 9 := by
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

-- Several directions for B are feasible while A and the reference circle
-- keep their current positions. The choice of distance target order
-- leaves the mathematical condition unchanged.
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

-- Control case: the radius and axis tests are both geometrically relevant.
-- Freedom on an unrelated or movable line cannot resolve an inconsistent
-- distance pair.
theorem two_distances_really_conflict_if_their_sum_is_too_small (x y : Int)
    (first : x*x + y*y = 4) (second : x*x + (y-8)*(y-8) = 25) : False := by
  simp only [Int.sub_mul, Int.mul_sub, Int.mul_comm] at second
  omega

end KawaCAD.FeasibleUpdates

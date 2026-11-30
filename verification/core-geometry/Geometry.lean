import Std

namespace KawaCAD.Geometry

/-- Exact coordinates on an integer grid. Each model states its scale. -/
structure Point where
  x : Int
  y : Int
  deriving DecidableEq

abbrev Edge := Point × Point

def loopPairs (items : List α) : List (α × α) :=
  items.zip (items.drop 1 ++ items.take 1)

abbrev nondegenerate (edge : Edge) : Prop := edge.1 ≠ edge.2

-- An inward offset of a rectangle must leave room between each pair of
-- opposite offset support lines. The strict inequalities exclude collapse.
abbrev rectangleInsetValid (width height distance : Int) : Prop :=
  0 < distance ∧ distance < width - distance ∧ distance < height - distance

def rectangleInsetHasInterior (width height distance : Int) : Prop :=
  ∃ x y : Int, 2 * distance < x ∧ x < 2 * (width - distance) ∧
    2 * distance < y ∧ y < 2 * (height - distance)

-- Witness coordinates are in half-millimetres so every positive grid width
-- admits a strictly interior point.
theorem rectangle_inset_has_interior_iff (width height distance : Int)
    (positive : 0 < distance) :
    rectangleInsetValid width height distance ↔
      rectangleInsetHasInterior width height distance := by
  constructor
  · rintro ⟨_, horizontal, vertical⟩
    exact ⟨width, height, by omega, by omega, by omega, by omega⟩
  · rintro ⟨x, y, left, right, bottom, top⟩
    exact ⟨positive, by omega, by omega⟩

/-- Intersections of the four adjacent inward-shifted support lines. -/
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

-- The trim contact points must leave a positive interval on a shared edge.
theorem fillet_shared_edge_has_positive_remainder_iff (length left right : Int) :
    0 < length - left - right ↔ left + right < length := by omega

def rightAngleSquareFilletFits (width radius : Int) : Bool :=
  decide (0 < radius ∧ 0 < width - radius - radius)

theorem square_fillet_requires_positive_radius_below_half_width (width radius : Int) :
    rightAngleSquareFilletFits width radius = true ↔ 0 < radius ∧ 2*radius < width := by
  simp only [rightAngleSquareFilletFits, decide_eq_true_eq]
  omega

-- Closed fillet on an already ordered path of distinct line segments.
def closedFilletPreflight (edges : List Edge) : Bool :=
  decide (3 ≤ edges.length) &&
    edges.all (fun edge => decide (nondegenerate edge)) &&
    (loopPairs edges).all (fun (first, next) => decide (first.2 = next.1))

def cross (a b : Point) : Int := a.x * b.y - a.y * b.x

def direction (edge : Edge) : Point :=
  ⟨edge.2.x - edge.1.x, edge.2.y - edge.1.y⟩

-- The convexity gate in the resolver, before testing the radius or trims.
def closedFilletConvexityGate (edges : List Edge) : Bool :=
  let doubleArea := (edges.map (fun edge => cross edge.1 edge.2)).sum
  let orientation : Int := if 0 < doubleArea then 1 else -1
  decide (doubleArea ≠ 0) &&
    (loopPairs edges).all fun (first, next) =>
      decide (0 < orientation * cross (direction first) (direction next))

def concaveContour : List Edge :=
  loopPairs [⟨0, 0⟩, ⟨10, 0⟩, ⟨10, 10⟩, ⟨5, 5⟩, ⟨0, 10⟩]

theorem concave_contour_passes_preflight_but_fails_convexity :
    closedFilletPreflight concaveContour = true ∧
      closedFilletConvexityGate concaveContour = false := by
  decide

-- Integer degrees. The endpoint direction wraps, while an arc's signed
-- sweep records the amount and direction of travel.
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

def dot (a b : Point) : Int := a.x * b.x + a.y * b.y

section SupportingLines

def Point.add (a b : Point) : Point := ⟨a.x + b.x, a.y + b.y⟩

def Point.sub (a b : Point) : Point := ⟨a.x - b.x, a.y - b.y⟩

def Point.scale (k : Int) (p : Point) : Point := ⟨k * p.x, k * p.y⟩

-- The parameter is numerator / denominator. Endpoints are included in the
-- test, and no rounding or assumption about the sign of the denominator is needed.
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

-- Transverse intersections of the supporting lines have parameters
-- t = firstNumerator / denominator and u = secondNumerator / denominator.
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

-- Clearing the common denominator makes this identity exact for all
-- integer-coordinate inputs, even when the point has fractional coordinates.
theorem intersection_parameters_give_same_point (first second : Edge) :
    let p := intersectionParameters first second
    (first.1.scale p.denominator).add ((direction first).scale p.firstNumerator) =
      (second.1.scale p.denominator).add ((direction second).scale p.secondNumerator) := by
  rcases first with ⟨⟨ax, ay⟩, aEnd⟩
  rcases second with ⟨⟨bx, byy⟩, bEnd⟩
  unfold intersectionParameters
  dsimp only
  -- State the identity in terms of the two direction vectors.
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

-- Trim/extend needs the target's supporting line, but the boundary is finite.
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

-- In nanometres the 1e-6 mm² cutoff is 1,000,000 nm².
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

-- Input is relative to any point on the axis. The output is multiplied by
-- the squared norm of the axis direction to keep the coordinates exact.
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

-- For t = right / (left + right), each interpolation returns its
-- numerator. After three steps the denominator is (left + right)^3.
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

-- First derivative evaluated by quadratic de Casteljau on the three
-- scaled differences. Its denominator is (left + right)^2.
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

-- Signed angular displacement for a stored ratio numerator / denominator.
-- The denominator is positive; the result is in scaled degrees.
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

-- For a positive sweep smaller than one turn, Core wraps the click's angle
-- from the start and clamps the angular offset to the sweep.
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

end KawaCAD.Geometry

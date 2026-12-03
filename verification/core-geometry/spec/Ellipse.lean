import spec.Geometry

/-!
# 楕円の軸寸法と向き

軸は作図順で識別する。長さは共通の整数単位、角度は整数の度で表す。
ここでは編集結果の条件を定める。
-/

namespace KawaCAD.Geometry

structure Ellipse where
  center : Point
  firstAxis : Int
  secondAxis : Int
  angleDegrees : Int

inductive EllipseAxis where
  | first
  | second

def Ellipse.length (e : Ellipse) : EllipseAxis → Int
  | .first => e.firstAxis
  | .second => e.secondAxis

def EllipseAxis.other : EllipseAxis → EllipseAxis
  | .first => .second
  | .second => .first

/-- 無向の第1軸は半回転ごとに同じ向きになる。 -/
def sameEllipseDirection (a b : Int) : Prop := a % 180 = b % 180

theorem ellipse_direction_repeats_at_half_turn (degrees : Int) :
    sameEllipseDirection degrees (degrees + 180) := by
  unfold sameEllipseDirection
  omega

def Ellipse.Valid (e : Ellipse) : Prop := 0 < e.firstAxis ∧ 0 < e.secondAxis

/-- 単独の軸寸法を駆動したときに成立すべき条件。 -/
def Ellipse.AxisEdit (before after : Ellipse) (axis : EllipseAxis) (value : Int) : Prop :=
  after.Valid ∧ after.center = before.center ∧
  sameEllipseDirection after.angleDegrees before.angleDegrees ∧
  after.length axis = value ∧ after.length axis.other = before.length axis.other

theorem ellipse_axis_edit_requires_positive_length {before after : Ellipse}
    {axis : EllipseAxis} {value : Int} (success : before.AxisEdit after axis value) :
    0 < value := by
  rcases success with ⟨⟨first, second⟩, _, _, length, _⟩
  cases axis
  · exact length ▸ first
  · exact length ▸ second

theorem ellipse_second_axis_edit_preserves_first_even_when_lengths_cross
    {before after : Ellipse} {value : Int}
    (success : before.AxisEdit after .second value) :
    after.firstAxis = before.firstAxis ∧ after.secondAxis = value :=
  ⟨success.2.2.2.2, success.2.2.2.1⟩

/-- 中心・両軸の寸法・角度が指定されると、同じ軸順で形状が一意になる。 -/
def Ellipse.SameShapeParameters (a b : Ellipse) : Prop :=
  a.center = b.center ∧ a.firstAxis = b.firstAxis ∧ a.secondAxis = b.secondAxis ∧
  sameEllipseDirection a.angleDegrees b.angleDegrees

end KawaCAD.Geometry

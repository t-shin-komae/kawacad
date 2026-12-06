import Std

/-!
# 幾何拘束の成立条件

拘束の入力形式、参照先の解決、候補形状に対する成立条件を記述する。候補の生成手順や反復回数には依存しない。
対象の種類や接続などの追加条件と、座標を代入した後の成立条件を分けて扱う。
-/

namespace KawaCAD.Constraints

/-- `Constraint` の評価に使う図形、参照先、寸法式を定義する。各拘束は、
参照先が解決でき、かつ対応する幾何関係が成り立つときに満たされる。 -/

abbrev Id := String

structure Point (S : Type) where
  x : S
  y : S
  deriving DecidableEq

abbrev Segment (S : Type) := Point S × Point S

structure Circle (S : Type) where
  center : Point S
  radius : S

/-- 軸は作図順で識別し、長さは軸の端から端までの寸法で表す。 -/
structure Ellipse (S : Type) where
  center : Point S
  firstAxis : S
  secondAxis : S
  angleDegrees : S

inductive EllipseAxis where
  | first | second

def Ellipse.length (e : Ellipse S) : EllipseAxis → S
  | .first => e.firstAxis
  | .second => e.secondAxis

def EllipseAxis.other : EllipseAxis → EllipseAxis
  | .first => .second
  | .second => .first

def Ellipse.Valid [OfNat S 0] [LT S] (e : Ellipse S) : Prop :=
  0 < e.firstAxis ∧ 0 < e.secondAxis

/-- 無向の第1軸は半回転ごとに同じ向きになる。 -/
def sameEllipseDirection [Add S] [Mul S] [NatCast S] (a b : S) : Prop :=
  ∃ turns : Nat, a = b + ((180 : Nat) : S) * (turns : S) ∨
    b = a + ((180 : Nat) : S) * (turns : S)

inductive End where
  | start | finish
  deriving DecidableEq

def End.select (side : End) (a b : α) : α :=
  match side with
  | .start => a
  | .finish => b

inductive Control where
  | endpoint (side : End)
  | center
  | handle (side : End)
  deriving DecidableEq

inductive PointTarget where
  | entity (id : Id)
  | control (id : Id) (control : Control)
  deriving DecidableEq

def PointTarget.owner : PointTarget → Id
  | .entity id | .control id _ => id

structure EndpointTarget where
  id : Id
  side : End
  deriving DecidableEq

inductive LineTarget where
  | entity (id : Id)
  | offsetEdge (offset source : Id)
  deriving DecidableEq

inductive OrientationTarget where
  | line (id : Id)
  | points (first second : PointTarget)
  deriving DecidableEq

inductive AngleTarget where
  | lines (first second : Id)
  | arc (id : Id)
  deriving DecidableEq

inductive Length (S : Type) where
  | fixedMm (mm : S)
  | parameter (id : Id)
  deriving DecidableEq

def Length.resolve (parameters : Id → Option S) : Length S → Option S
  | .fixedMm mm => some mm
  | .parameter id => parameters id

def Length.freeze (id : Id) (replacement : S) : Length S → Length S
  | .parameter used => if id = used then .fixedMm replacement else .parameter used
  | .fixedMm mm => .fixedMm mm

def withoutParameter (parameters : Id → Option S) (id : Id) : Id → Option S :=
  fun key => if id = key then none else parameters key

theorem freeze_preserves_resolved_length (parameters : Id → Option S) (id : Id)
    (current : S) (found : parameters id = some current) (value : Length S) :
    (value.freeze id current).resolve (withoutParameter parameters id) =
      value.resolve parameters := by
  cases value with
  | fixedMm _ => rfl
  | parameter key =>
    by_cases matching : id = key
    · subst key
      simp [Length.freeze, Length.resolve, found]
    · simp [Length.freeze, Length.resolve, withoutParameter, matching]

-- 対象の個数と指定できる値の種類を型で表す。角度は度で指定し、長さのパラメーターとは区別する。
/-- 対応する対象の種類や参照形式も含めた、文書で表現できる拘束の種類。 -/
inductive Constraint (S : Type) where
  | coincident (first second : PointTarget)
  | horizontal (target : OrientationTarget)
  | vertical (target : OrientationTarget)
  | parallel (first second : Id)
  | perpendicular (first second : Id)
  | tangent (line arc : EndpointTarget)
  | smoothJoin (reference bezier : EndpointTarget)
  | symmetric (first second : PointTarget) (axis : Id)
  | regularPolygon (sides : List Id)
  | distance (first second : PointTarget) (value : Length S)
  | horizontalDistance (first second : PointTarget) (value : Length S)
  | verticalDistance (first second : PointTarget) (value : Length S)
  | pointLineDistance (point : PointTarget) (line : Id) (value : Length S)
  | lineLineDistance (first second : Id) (value : Length S)
  | pointOnLine (point : PointTarget) (line : LineTarget)
  | midpoint (point : PointTarget) (line : Id)
  | pointOnCircle (point : PointTarget) (circle : Id)
  | segmentLength (line : Id) (value : Length S)
  | angle (target : AngleTarget) (degrees : S)
  | fixed (point : PointTarget)
  | diameter (circle : Id) (value : Length S)
  | radius (circleOrArc : Id) (value : Length S)
  | ellipseAxis (id : Id) (axis : EllipseAxis) (value : Length S)
  | ellipseAngle (id : Id) (degrees : S)
  | equalSegmentLength (first second : Id)

def Constraint.mapLength (f : Length S → Length S) : Constraint S → Constraint S
  | .distance a b v => .distance a b (f v)
  | .horizontalDistance a b v => .horizontalDistance a b (f v)
  | .verticalDistance a b v => .verticalDistance a b (f v)
  | .pointLineDistance p line v => .pointLineDistance p line (f v)
  | .lineLineDistance a b v => .lineLineDistance a b (f v)
  | .segmentLength line v => .segmentLength line (f v)
  | .diameter circle v => .diameter circle (f v)
  | .radius shape v => .radius shape (f v)
  | .ellipseAxis id axis v => .ellipseAxis id axis (f v)
  | rule => rule

inductive NewValue (S : Type) where
  | length (value : Length S)
  | degrees (value : S)

def Constraint.withValue (rule : Constraint S) (value : NewValue S) : Option (Constraint S) :=
  match rule, value with
  | .angle targets _, .degrees degrees => some (.angle targets degrees)
  | .distance a b _, .length mm => some (.distance a b mm)
  | .horizontalDistance a b _, .length mm => some (.horizontalDistance a b mm)
  | .verticalDistance a b _, .length mm => some (.verticalDistance a b mm)
  | .pointLineDistance p line _, .length mm => some (.pointLineDistance p line mm)
  | .lineLineDistance a b _, .length mm => some (.lineLineDistance a b mm)
  | .segmentLength line _, .length mm => some (.segmentLength line mm)
  | .diameter circle _, .length mm => some (.diameter circle mm)
  | .radius shape _, .length mm => some (.radius shape mm)
  | .ellipseAxis id axis _, .length mm => some (.ellipseAxis id axis mm)
  | .ellipseAngle id _, .degrees degrees => some (.ellipseAngle id degrees)
  | _, _ => none

theorem angle_rejects_length_parameter (target : AngleTarget) (degrees : S) (parameter : Id) :
    (Constraint.angle target degrees).withValue (.length (.parameter parameter)) = none := rfl

inductive Entity (S : Type) where
  | point (position : Point S)
  | line (segment : Segment S)
  | centerLine (segment : Segment S)
  | circle (circle : Circle S)
  | arc (circle : Circle S) (startDegrees sweepDegrees : S)
  | bezier (start startHandle endHandle finish : Point S)
  | ellipse (ellipse : Ellipse S)

/-- ある候補文書における参照解決と数学的演算の解釈。
    座標演算と度単位の三角関数を与え、固定点の基準 `fixedBefore` は編集前の位置から取る。
    候補自身の座標で固定点の基準を上書きしない。 -/
structure Context (S : Type) where
  entity : Id → Option (Entity S)
  offsetLine : Id → Id → Option (Segment S)
  offsetCircle : Id → Option (Circle S)
  parameter : Id → Option S
  fixedBefore : PointTarget → Option (Point S)
  sinDegrees : S → S
  cosDegrees : S → S

section Geometry
variable {S : Type} [Add S] [Sub S] [Mul S] [Neg S] [Div S]
  [OfNat S 0] [OfNat S 2] [OfNat S 360] [NatCast S] [LT S]

def add (a b : Point S) : Point S := ⟨a.x + b.x, a.y + b.y⟩
def sub (a b : Point S) : Point S := ⟨a.x - b.x, a.y - b.y⟩
def scale (k : S) (a : Point S) : Point S := ⟨k * a.x, k * a.y⟩
def dot (a b : Point S) : S := a.x * b.x + a.y * b.y
def cross (a b : Point S) : S := a.x * b.y - a.y * b.x
def normSq (a : Point S) : S := dot a a
def direction (s : Segment S) : Point S := sub s.2 s.1
def normal (a : Point S) : Point S := ⟨-a.y, a.x⟩

def radial (c : Context S) (degrees : S) : Point S :=
  ⟨c.cosDegrees degrees, c.sinDegrees degrees⟩

def rotate (c : Context S) (degrees : S) (p : Point S) : Point S :=
  let unit := radial c degrees
  ⟨unit.x * p.x - unit.y * p.y, unit.y * p.x + unit.x * p.y⟩

def arcPoint (c : Context S) (circle : Circle S) (start sweep : S) (side : End) : Point S :=
  add circle.center (scale circle.radius (radial c (side.select start (start + sweep))))

def pointAt (c : Context S) : PointTarget → Option (Point S)
  | .entity id => do
      match ← c.entity id with
      | .point p => some p
      | _ => none
  | .control id control => do
      match ← c.entity id, control with
      | .line (a, b), .endpoint side | .centerLine (a, b), .endpoint side => some (side.select a b)
      | .circle circle, .center | .arc circle _ _, .center => some circle.center
      | .ellipse ellipse, .center => some ellipse.center
      | .arc circle start sweep, .endpoint side => some (arcPoint c circle start sweep side)
      | .bezier a _ _ b, .endpoint side => some (side.select a b)
      | .bezier _ a b _, .handle side => some (side.select a b)
      | _, _ => none

def lineAt (c : Context S) (id : Id) : Option (Segment S) := do
  match ← c.entity id with
  | .line s | .centerLine s => some s
  | _ => none

def circleAt (c : Context S) (id : Id) : Option (Circle S) := do
  match ← c.entity id with
  | .circle circle => some circle
  | _ => none

def radiusAt (c : Context S) (id : Id) : Option S := do
  match ← c.entity id with
  | .circle circle | .arc circle _ _ => some circle.radius
  | _ => none

def ellipseAt (c : Context S) (id : Id) : Option (Ellipse S) := do
  let .ellipse ellipse ← c.entity id | none
  return ellipse

def orientationAt (c : Context S) : OrientationTarget → Option (Segment S)
  | .line id => lineAt c id
  | .points first second => do
      return (← pointAt c first, ← pointAt c second)

inductive EndpointKind where
  | line | arc | bezier
  deriving DecidableEq

def endpointAt (c : Context S) (target : EndpointTarget) :
    Option (EndpointKind × Point S × Point S) := do
  let side := target.side
  let pos ← pointAt c (.control target.id (.endpoint side))
  match ← c.entity target.id with
  | .line (a,b) | .centerLine (a,b) => return (.line, pos, sub (side.select b a) pos)
  | .arc circle _ sweep =>
      -- ここでは接線の向きだけを使う。円弧の進行方向は符号付き掃引角から求める。
      return (.arc, pos, scale (side.select sweep (-sweep)) (normal (sub pos circle.center)))
  | .bezier _ a b _ => return (.bezier, pos, sub (side.select a b) pos)
  | _ => none

def positiveLength (c : Context S) (value : Length S) (check : S → Prop) : Prop :=
  ∃ mm, value.resolve c.parameter = some mm ∧ 0 < mm ∧ check mm

theorem resolved_zero_is_not_positive (c : Context Int) (value : Length Int)
    (resolved : value.resolve c.parameter = some 0) :
    ¬ positiveLength c value (fun _ => True) := by
  rintro ⟨mm, h, positive, _⟩
  have zero : mm = 0 := Option.some.inj (h.symm.trans resolved)
  omega

def has (value : Option α) (check : α → Prop) : Prop :=
  ∃ resolved, value = some resolved ∧ check resolved

def connectedAngle (c : Context S) (a b : Segment S) (degrees : S) : Prop :=
  ∃ shared otherA otherB,
    (a = (shared, otherA) ∨ a = (otherA, shared)) ∧
    (b = (shared, otherB) ∨ b = (otherB, shared)) ∧
    let u := rotate c degrees (sub otherA shared)
    let v := sub otherB shared
    cross u v = 0 ∧ 0 < dot u v

def closedRegular (c : Context S) (ids : List Id) : Prop :=
  (ids.length = 5 ∨ ids.length = 6 ∨ ids.length = 8) ∧ ids.Nodup ∧
  ∃ (center initial : Point S) (step : S),
    0 < normSq initial ∧
    (step = 360 / (ids.length : S) ∨ step = -(360 / (ids.length : S))) ∧
    ∀ i : Fin ids.length, has (c.entity ids[i.val]) fun entity =>
      let vertex := fun (index : Nat) => add center (rotate c ((index : S) * step) initial)
      match entity with
      | .line line => line = (vertex i.val, vertex (i.val + 1))
      | _ => False

def supportedLine (c : Context S) : LineTarget → Option (Segment S)
  | .entity id => lineAt c id
  | .offsetEdge offset source => c.offsetLine offset source

def signedAreaToLine (point : Point S) (line : Segment S) : S :=
  cross (direction line) (sub point line.1)

def perpendicularDistance (p : Point S) (line : Segment S) (mm : S) : Prop :=
  let area := signedAreaToLine p line
  area * area = mm * mm * normSq (direction line)

def smoothConnection (p q u v : Point S) : Prop :=
  p = q ∧ cross u v = 0 ∧ dot u v < 0

/-- 候補図形が各拘束を満たすための条件。距離は二乗長で表す。
    図形自体の妥当性と固定点の編集前座標は呼び出し元が用意し、
    図形・参照先が存在しない場合や対象の種類が合わない場合は不成立とする。 -/
def holds (c : Context S) : Constraint S → Prop
  | .coincident a b =>
      has (pointAt c a) fun p => pointAt c b = some p
  | .horizontal t => has (orientationAt c t) fun (a, b) => a.y = b.y
  | .vertical t => has (orientationAt c t) fun (a, b) => a.x = b.x
  | .parallel a b =>
      has (lineAt c a) fun u => has (lineAt c b) fun v => cross (direction u) (direction v) = 0
  | .perpendicular a b =>
      has (lineAt c a) fun u => has (lineAt c b) fun v => dot (direction u) (direction v) = 0
  | .tangent line arc =>
      has (endpointAt c line) fun (lineKind, p, u) =>
        has (endpointAt c arc) fun (arcKind, q, v) =>
          lineKind = .line ∧ arcKind = .arc ∧ smoothConnection p q u v
  | .smoothJoin reference follower =>
      reference.id ≠ follower.id ∧
      has (endpointAt c reference) fun (_, p, u) =>
        has (endpointAt c follower) fun (kind, q, v) =>
          kind = .bezier ∧ smoothConnection p q u v
  | .symmetric a b axis =>
      has (pointAt c a) fun p => has (pointAt c b) fun q =>
        has (lineAt c axis) fun line =>
          cross (direction line) (sub (add p q) (scale 2 line.1)) = 0 ∧
            dot (direction line) (sub q p) = 0
  | .regularPolygon ids => closedRegular c ids
  | .distance a b value =>
      has (pointAt c a) fun p => has (pointAt c b) fun q =>
        positiveLength c value fun mm => normSq (sub p q) = mm * mm
  | .horizontalDistance a b value =>
      has (pointAt c a) fun p => has (pointAt c b) fun q =>
        positiveLength c value fun mm => p.x - q.x = mm ∨ p.x - q.x = -mm
  | .verticalDistance a b value =>
      has (pointAt c a) fun p => has (pointAt c b) fun q =>
        positiveLength c value fun mm => p.y - q.y = mm ∨ p.y - q.y = -mm
  | .pointLineDistance p line value =>
      has (pointAt c p) fun point => has (lineAt c line) fun edge =>
        positiveLength c value (perpendicularDistance point edge)
  | .lineLineDistance a b value =>
      has (lineAt c a) fun u => has (lineAt c b) fun v =>
        cross (direction u) (direction v) = 0 ∧
          positiveLength c value (perpendicularDistance v.1 u)
  | .pointOnLine p line =>
      has (pointAt c p) fun point => has (supportedLine c line) fun edge =>
        signedAreaToLine point edge = 0
  | .midpoint p id =>
      p.owner ≠ id ∧
      has (pointAt c p) fun point => has (c.entity id) fun entity =>
        match entity with
        | .line (a, b) => scale 2 point = add a b
        | _ => False
  | .pointOnCircle p id =>
      has (pointAt c p) fun point =>
        has (circleAt c id <|> c.offsetCircle id) fun circle =>
          normSq (sub point circle.center) = circle.radius * circle.radius
  | .segmentLength line value =>
      has (lineAt c line) fun edge =>
        positiveLength c value fun mm => normSq (direction edge) = mm * mm
  | .angle (.lines a b) degrees =>
      has (lineAt c a) fun u => has (lineAt c b) fun v => connectedAngle c u v degrees
  | .angle (.arc id) degrees =>
      has (c.entity id) fun entity =>
        match entity with
        | .arc _ _ sweep => sweep = degrees
        | _ => False
  | .fixed target => has (c.fixedBefore target) fun expected => pointAt c target = some expected
  | .diameter id value =>
      has (circleAt c id) fun circle => positiveLength c value fun mm => 2 * circle.radius = mm
  | .radius id value =>
      has (radiusAt c id) fun radius => positiveLength c value fun mm => radius = mm
  | .ellipseAxis id axis value =>
      has (ellipseAt c id) fun ellipse =>
        positiveLength c value fun mm => ellipse.length axis = mm
  | .ellipseAngle id degrees =>
      has (ellipseAt c id) fun ellipse => sameEllipseDirection ellipse.angleDegrees degrees
  | .equalSegmentLength a b =>
      has (lineAt c a) fun u => has (lineAt c b) fun v =>
        normSq (direction u) = normSq (direction v)

-- 拘束の追加可否は、座標の伝播前に判定することがある。
-- 一致拘束で同じ論理点になっていれば、現在の座標が揃う前でも共有端点として扱える。
def tangentAdmissible (c : Context S) (linked : PointTarget → PointTarget → Prop)
    (line arc : EndpointTarget) : Prop :=
  has (endpointAt c line) fun (lineKind, p, _) =>
    has (endpointAt c arc) fun (arcKind, q, _) =>
      lineKind = .line ∧ arcKind = .arc ∧
      (p = q ∨ linked (.control line.id (.endpoint line.side))
                      (.control arc.id (.endpoint arc.side)))

/-- 文書内の拘束をすべて満たすこと。リスト内の順序は条件に影響しない。 -/
def allSatisfied (c : Context S) (constraints : List (Constraint S)) : Prop :=
  ∀ rule ∈ constraints, holds c rule

theorem freeze_preserves_constraint_satisfaction (c : Context S) (id : Id) (current : S)
    (found : c.parameter id = some current) (rule : Constraint S) :
    holds { c with parameter := withoutParameter c.parameter id }
      (rule.mapLength (Length.freeze id current)) ↔ holds c rule := by
  have resolve := freeze_preserves_resolved_length c.parameter id current found
  cases rule <;> try rfl
  case angle target _ => cases target <;> rfl
  all_goals simp [Constraint.mapLength, holds, positiveLength, resolve, lineAt, pointAt,
    radiusAt, circleAt, ellipseAt, arcPoint, radial]

theorem satisfaction_independent_of_constraint_order (c : Context S)
    {before after : List (Constraint S)} (reordered : before.Perm after) :
    allSatisfied c before ↔ allSatisfied c after := by
  simp only [allSatisfied]
  constructor <;> intro h rule member
  · exact h rule (reordered.mem_iff.mpr member)
  · exact h rule (reordered.mem_iff.mp member)

theorem missing_fixed_anchor_is_unsatisfied (c : Context S) (target : PointTarget)
    (missing : c.fixedBefore target = none) : ¬ holds c (.fixed target) := by
  simp [holds, has, missing]

theorem unresolved_offset_edge_is_unsatisfied (c : Context S) (target : PointTarget)
    (offset source : Id) (missing : c.offsetLine offset source = none) :
    ¬ holds c (.pointOnLine target (.offsetEdge offset source)) := by
  simp [holds, has, supportedLine, missing]

end Geometry

/-! ## 線分長を駆動する対象 -/

/-- 線分長と、その線分の両端を指定した2点距離は、同じ線分の長さを指定する。
    寸法の値やパラメーターの参照先は、対象の同一性に影響しない。 -/
def drivenSegmentLength (isLine : Id → Bool) : Constraint S → Option Id
  | .segmentLength id _ => if isLine id then some id else none
  | .distance (.control a (.endpoint .start)) (.control b (.endpoint .finish)) _
  | .distance (.control a (.endpoint .finish)) (.control b (.endpoint .start)) _ =>
      if a = b ∧ isLine a then some a else none
  | _ => none

theorem segment_length_and_endpoints_drive_same_quantity (isLine : Id → Bool)
    (id : Id) (lineExists : isLine id = true) (length distance : Length S) :
    drivenSegmentLength isLine (.segmentLength id length) = some id ∧
    drivenSegmentLength isLine (.distance (.control id (.endpoint .start))
      (.control id (.endpoint .finish)) distance) = some id ∧
    drivenSegmentLength isLine (.distance (.control id (.endpoint .finish))
      (.control id (.endpoint .start)) distance) = some id := by
  simp [drivenSegmentLength, lineExists]

theorem different_segments_drive_different_quantities (isLine : Id → Bool) (a b : Id)
    (lineA : isLine a = true) (lineB : isLine b = true) (different : a ≠ b) (value : Length S) :
    drivenSegmentLength isLine (.segmentLength a value) ≠
      drivenSegmentLength isLine (.segmentLength b value) := by
  simpa [drivenSegmentLength, lineA, lineB] using different

/-- 線分長の二乗は両端の直線距離の二乗に等しく、端点を逆順にしても等しい。 -/
theorem length_squared_eq_distance_of_endpoints (a b : Point Int) :
    normSq (direction (a, b)) = normSq (sub a b) ∧
    normSq (direction (a, b)) = normSq (sub b a) := by
  have dx : a.x - b.x = -(b.x - a.x) := by omega
  have dy : a.y - b.y = -(b.y - a.y) := by omega
  simp [normSq, dot, direction, sub, dx, dy, Int.neg_mul_neg]

end KawaCAD.Constraints

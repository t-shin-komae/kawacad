import spec.Constraints

/-!
# 派生図形の幾何条件

接続順と進行方向を持つ元図形に対して、候補の支持図形、接続、トリム範囲を比較する。
交点の求め方、候補の探索順、生成した区間への ID の付け方は条件に含めない。
-/

namespace KawaCAD.EditSpecification

inductive OffsetDirection where
  | left | right | inward | outward
  deriving DecidableEq

/-- 度数法の三角関数と、面積計算で使う円周率を数学的な解釈として与える。 -/
structure Angles (S : Type) where
  sinDegrees : S → S
  cosDegrees : S → S
  pi : S

end KawaCAD.EditSpecification

namespace KawaCAD.DerivedSpecification
open Constraints
open EditSpecification (Angles OffsetDirection)

/-- オフセット・フィレットの幾何条件で扱う元図形の区間表現。
接続や単純性はこの表現上の点・接線から定義する。 -/
inductive Span (S : Type) where
  | line (edge : Segment S)
  | arc (circle : Circle S) (start sweep : S)
  | bezier (a b c d : Point S)

def Span.ofEntity : Entity S → Option (Span S)
  | .line edge | .centerLine edge => some (.line edge)
  | .arc circle start sweep => some (.arc circle start sweep)
  | .bezier a b c d => some (.bezier a b c d)
  | _ => none

section
variable {S : Type} [Add S] [Sub S] [Mul S] [Neg S] [Div S]
  [OfNat S 0] [OfNat S 2] [NatCast S] [LT S] [LE S]

private def one : S := ((1 : Nat) : S)

private def radial (angles : Angles S) (degrees : S) : Point S :=
  ⟨angles.cosDegrees degrees, angles.sinDegrees degrees⟩

def lerp (a b : Point S) (t : S) : Point S := add a (scale t (sub b a))

def Span.at (angles : Angles S) (t : S) : Span S → Point S
  | .line (a,b) => lerp a b t
  | .arc circle start sweep =>
      add circle.center (scale circle.radius (radial angles (start + sweep * t)))
  | .bezier a b c d =>
      let ab := lerp a b t
      let bc := lerp b c t
      let cd := lerp c d t
      lerp (lerp ab bc t) (lerp bc cd t) t

/-- 接線を、曲線の進行方向を向くベクトルで表す。正の定数倍は同じ向きとする。 -/
def Span.tangent (angles : Angles S) (t : S) : Span S → Point S
  | .line edge => direction edge
  | .arc _ start sweep => scale sweep (normal (radial angles (start + sweep * t)))
  | .bezier a b c d =>
      lerp (lerp (sub b a) (sub c b) t) (lerp (sub c b) (sub d c) t) t

def Span.reversed : Span S → Span S
  | .line (a,b) => .line (b,a)
  | .arc circle start sweep => .arc circle (start + sweep) (-sweep)
  | .bezier a b c d => .bezier d c b a

/-- 経路が囲む符号付き面積の2倍。曲線部分も端点を結ぶ直線で近似せず積分する。 -/
def Span.signedAreaTwice (angles : Angles S) (span : Span S) : S :=
  match span with
  | .line (a,b) => cross a b
  | .arc circle _ sweep =>
      cross circle.center (sub (span.at angles one) (span.at angles 0)) +
        circle.radius * circle.radius * angles.pi * sweep / ((180 : Nat) : S)
  | .bezier a b c d =>
      let u := scale ((3 : Nat) : S) (sub b a)
      let v := scale ((3 : Nat) : S) (add (sub c (scale 2 b)) a)
      -- 三次の係数は d - 3c + 3b - a。
      let w := sub (add d (scale ((3 : Nat) : S) b)) (add a (scale ((3 : Nat) : S) c))
      cross a (sub d a) + cross u v / ((3 : Nat) : S) +
        cross u w / 2 + cross v w / ((5 : Nat) : S)

private def adjacent (closed : Bool) (spans : List α) : List (α × α) :=
  spans.zip (spans.drop 1 ++ if closed then spans.take 1 else [])

/-- 区間列の隣接端点が一致し、閉じた輪郭なら最後と最初も接続すること。 -/
def connected (angles : Angles S) (closed : Bool) (spans : List (Span S)) : Prop :=
  spans ≠ [] ∧ ∀ pair ∈ adjacent closed spans,
    pair.1.at angles one = pair.2.at angles 0

/-- 区間内部どうしが交差・重複せず、閉輪郭の始終点と隣接端点でだけ接すること。
    非隣接区間の接触や自己交差は異なる経路位置での一致として除外する。 -/
def simple (angles : Angles S) (closed : Bool) (spans : List (Span S)) : Prop :=
  ∀ a ∈ spans.zipIdx, ∀ b ∈ spans.zipIdx, ∀ t u : S,
    0 ≤ t → t ≤ one → 0 ≤ u → u ≤ one → a.1.at angles t = b.1.at angles u →
    let p := (a.2 : S) + t
    let q := (b.2 : S) + u
    p = q ∨ (closed = true ∧ ((p = 0 ∧ q = (spans.length : S)) ∨
      (q = 0 ∧ p = (spans.length : S))))

private def area (angles : Angles S) (spans : List (Span S)) : S :=
  (spans.map (Span.signedAreaTwice angles)).foldl (· + ·) 0

private def sameDirection (a b : Point S) : Prop :=
  cross a b = 0 ∧ 0 < dot a b

private def signedNormal (tangent delta : Point S) (distance : S) : Prop :=
  dot tangent delta = 0 ∧ normSq delta = distance * distance ∧
    0 < cross tangent delta * distance

/-- 単独線分では両端を同じ法線ベクトルだけ移す。距離の符号が進行方向に対する側を表す。 -/
def lineOffset (distance : S) (source result : Segment S) : Prop :=
  let displacement := sub result.1 source.1
  signedNormal (direction source) displacement distance ∧ sub result.2 source.2 = displacement

/-- 左右は元経路の進行方向、内外は閉輪郭の巡回方向で決まる。 -/
def offsetSide (angles : Angles S) (kind : OffsetDirection) (closed : Bool)
    (spans : List (Span S)) (distance leftDistance : S) : Prop :=
  match kind with
  | .left => leftDistance = distance
  | .right => leftDistance = -distance
  | .inward => closed = true ∧
      ((0 < area angles spans ∧ leftDistance = distance) ∨
        (area angles spans < 0 ∧ leftDistance = -distance))
  | .outward => closed = true ∧
      ((0 < area angles spans ∧ leftDistance = -distance) ∨
        (area angles spans < 0 ∧ leftDistance = distance))

structure Section (S : Type) where
  source : Span S
  body : List (Span S)
  joint : List (Span S)

private def follows (angles : Angles S) (declared ordered : List (Span S)) : Prop :=
  (∀ pair ∈ declared.zip ordered, pair.2 = pair.1 ∨ pair.2 = pair.1.reversed) ∧
    declared.length = ordered.length ∧
    (connected angles false declared → ordered = declared)

/-- 区間の対応を証拠として与え、候補が元経路を順にたどることを検査する。
    左右指定では、先に確定した接続順に従い、接続に必要な区間の向きだけをそろえる。 -/
def followsPath (angles : Angles S) (side : Option OffsetDirection)
    (declared ordered : List (Span S)) : Prop :=
  match side with
  | some .left | some .right => follows angles declared ordered
  | _ => ∃ permuted, declared.Perm permuted ∧ follows angles permuted ordered

private def sectionsFit (angles : Angles S) (closed : Bool)
    (source result : List (Span S))
    (body : Bool → Bool → Span S → List (Span S) → Prop)
    (joint : Section S → Section S → Prop) : Prop :=
  connected angles closed source ∧ connected angles closed result ∧
    (closed = true → simple angles true source ∧ simple angles true result) ∧
    ∃ sections : List (Section S),
      sections.map (·.source) = source ∧
      sections.flatMap (fun part => part.body ++ part.joint) = result ∧
      (∀ item ∈ sections.zipIdx, body (!closed && item.2 == 0)
        (!closed && item.2 + 1 == sections.length) item.1.source item.1.body) ∧
      (∀ pair ∈ adjacent closed sections, joint pair.1 pair.2) ∧
      (closed = false → ∀ last, sections.getLast? = some last → last.joint = [])

/-- 円弧のトリムは同じ支持円上にあり、掃引方向と元のパラメーター区間を保つ。 -/
private def arcPortion (angles : Angles S) (circle : Circle S) (start sweep u v : S)
    (result : Span S) : Prop :=
  ∃ θ, radial angles θ = radial angles (start + sweep * u) ∧
    result = .arc circle θ (sweep * (v - u))

/-- 曲線の部分区間と近似線分を、両端と進行順を保つ対応で比較する。
    距離は全区間で評価し、曲線と線分の進み方が異なる場合も扱う。 -/
inductive curveOffset (angles : Angles S) (curve : Span S)
    (distance tolerance : S) : S → List (Span S) → Prop where
  | done : curveOffset angles curve distance tolerance one []
  | span {u v : S} {edge : Segment S} {rest : List (Span S)} (along : S → S) :
      u < v → v ≤ one →
      along 0 = 0 → along one = one →
      (∀ t w : S, 0 ≤ t → t ≤ w → w ≤ one → along t ≤ along w) →
      (∀ t : S, 0 ≤ t → t ≤ one →
        let s := u + t * (v - u)
        let tangent := curve.tangent angles s
        0 < dot tangent (direction edge) ∧
        ∃ n, signedNormal tangent n distance ∧
          normSq (sub (lerp edge.1 edge.2 (along t)) (add (curve.at angles s) n)) ≤
            tolerance * tolerance) →
      curveOffset angles curve distance tolerance v rest →
      curveOffset angles curve distance tolerance u (.line edge :: rest)

private def offsetArcRadius (original sweep distance result : S) : Prop :=
  (0 < sweep ∧ result + distance = original) ∨
    (sweep < 0 ∧ result = original + distance)

private def offsetBody (angles : Angles S) (closed : Bool) (distance tolerance : S)
    (source : Span S) (body : List (Span S)) : Prop :=
  match source with
  | .line edge =>
      ∃ u v n, u < v ∧ (closed = false → u = 0 ∧ v = one) ∧
        signedNormal (direction edge) n distance ∧
        body = [.line (add (lerp edge.1 edge.2 u) n, add (lerp edge.1 edge.2 v) n)]
  | .arc circle start sweep =>
      ∃ r, offsetArcRadius circle.radius sweep distance r ∧
        ((0 < r ∧ ∃ u v result, 0 ≤ u ∧ u < v ∧ v ≤ one ∧
          (closed = false → u = 0 ∧ v = one) ∧
          arcPortion angles ⟨circle.center,r⟩ start sweep u v result ∧ body = [result]) ∨
          (closed = true ∧ r ≤ 0 ∧ body = []))
  | .bezier .. => curveOffset angles source distance tolerance 0 body

private def offsetJoint (angles : Angles S) (closed : Bool) (distance : S)
    (a b : Section S) : Prop :=
  let tangentJoin := sameDirection (a.source.tangent angles one) (b.source.tangent angles 0)
  -- 丸めた角が内側オフセットで消える場合は、接していた直線同士で一周を保つ。
  (a.body = [] → (∃ edge, b.source = .line edge) ∧ tangentJoin) ∧
  (b.body = [] → (∃ edge, a.source = .line edge) ∧ tangentJoin) ∧
  (a.joint = [] ∨
    (a.body ≠ [] ∧ b.body ≠ [] ∧ ¬ tangentJoin ∧
      (match a.source, b.source with
        | .line u, .line v => closed = false ∨ cross (direction u) (direction v) = 0
        | _, _ => True) ∧
      ∃ circle start sweep, a.joint = [.arc circle start sweep] ∧
        circle.center = a.source.at angles one ∧ 0 < circle.radius ∧
        circle.radius * circle.radius = distance * distance ∧
        0 < sweep * sweep ∧ sweep * sweep ≤ ((180 : Nat) : S) * ((180 : Nat) : S)))

/-- 閉じたオフセットの結果は、元の巡回方向を保つ単純な一周とする。
    消滅や分断で一周を構成できない候補も、この条件を満たさない。 -/
def offsetPath (angles : Angles S) (side : OffsetDirection) (distance tolerance : S)
    (source result : List (Span S)) : Prop :=
  ∃ ordered closed signed,
    followsPath angles (some side) source ordered ∧
    (closed = true ↔ connected angles true ordered) ∧
    offsetSide angles side closed ordered distance signed ∧
    sectionsFit angles closed ordered result (fun _ _ => offsetBody angles closed signed tolerance)
      (offsetJoint angles closed signed) ∧
    (closed = true → 0 < area angles ordered * area angles result)

theorem inward_offset_result_is_simple (angles : Angles S) (distance tolerance : S)
    (source result : List (Span S)) (valid : offsetPath angles .inward distance tolerance source result) :
    simple angles true result := by
  obtain ⟨_, closed, _, _, _, side, fits, _⟩ := valid
  exact (fits.2.2.1 side.1).2

private def concentricRadius (side : OffsetDirection) (distance original result : S) : Prop :=
  0 < result ∧ match side with
  | .inward | .right => result + distance = original
  | .outward | .left => result = original + distance

private def singleLineOffset (side : OffsetDirection) (distance : S) (source : Segment S)
    (result : List (Entity S)) : Prop :=
  ∃ edge, result.mapM Span.ofEntity = some [.line edge] ∧
    match side with
    | .left => lineOffset distance source edge
    | .right => lineOffset (-distance) source edge
    | _ => False

/-- 出力が入力の指定側・距離に沿うオフセットで、接続した単純な輪郭になる条件。 -/
def offset (angles : Angles S) (side : OffsetDirection) (distance tolerance : S)
    (source result : List (Entity S)) : Prop :=
  match source with
  | [.line edge] | [.centerLine edge] => singleLineOffset side distance edge result
  | [.circle base] =>
      ∃ r, concentricRadius side distance base.radius r ∧ result = [.circle ⟨base.center,r⟩]
  | [.arc base start sweep] =>
      ∃ r, concentricRadius side distance base.radius r ∧
        result = [.arc ⟨base.center,r⟩ start sweep]
  | _ => ∃ a b, source.mapM Span.ofEntity = some a ∧ result.mapM Span.ofEntity = some b ∧
      offsetPath angles side distance tolerance a b

theorem single_left_offset_iff (angles : Angles S) (distance tolerance : S)
    (source result : Segment S) :
    offset angles .left distance tolerance [.line source] [.line result] ↔
      lineOffset distance source result := by
  simp [offset, singleLineOffset, Span.ofEntity]

private def filletBody (angles : Angles S) (first last : Bool)
    (source : Span S) (kept : List (Span S)) : Prop :=
  ∃ u v piece, 0 ≤ u ∧ u < v ∧ v ≤ one ∧
    (if first then u = 0 else 0 < u) ∧ (if last then v = one else v < one) ∧
    kept = [piece] ∧
    match source with
    | .line (a,b) => piece = .line (lerp a b u, lerp a b v)
    | .arc c start sweep => arcPortion angles c start sweep u v piece
    | _ => False

private def filletJoint (angles : Angles S) (radius : S) (a b : Section S) : Prop :=
  ∃ entry exit circle start sweep,
    a.body = [entry] ∧ b.body = [exit] ∧ a.joint = [.arc circle start sweep] ∧
    circle.radius = radius ∧
    0 < sweep * sweep ∧ sweep * sweep < ((180 : Nat) : S) * ((180 : Nat) : S) ∧
    sameDirection (entry.tangent angles one) ((Span.arc circle start sweep).tangent angles 0) ∧
    sameDirection ((Span.arc circle start sweep).tangent angles one) (exit.tangent angles 0)

private def straight : Span S → Prop
  | .line _ => True
  | _ => False

private def strictlyConvex (angles : Angles S) (spans : List (Span S)) : Prop :=
  ∀ edge ∈ spans, ∀ vertex ∈ spans.map (Span.at angles 0),
    vertex ≠ edge.at angles 0 → vertex ≠ edge.at angles one →
      0 < area angles spans * cross (edge.tangent angles 0) (sub vertex (edge.at angles 0))

/-- 入力輪郭の角を指定半径で丸めた結果に求める条件。結果の接続、
単純性、接線の向き、半径、元輪郭に沿う順序を判定する。 -/
def fillet (angles : Angles S) (closed : Bool) (radius : S)
    (source result : List (Entity S)) : Prop :=
  ∃ a b ordered, source.mapM Span.ofEntity = some a ∧ result.mapM Span.ofEntity = some b ∧
    followsPath angles none a ordered ∧
    ((∀ e ∈ ordered, straight e) ∧ (if closed then 3 ≤ ordered.length else 2 ≤ ordered.length) ∨
      (closed = false ∧ ∃ edge circle start sweep, ordered = [.line edge, .arc circle start sweep] ∨
        ordered = [.arc circle start sweep, .line edge])) ∧
    (closed = true → strictlyConvex angles ordered) ∧
    sectionsFit angles closed ordered b (filletBody angles) (filletJoint angles radius)

end
end KawaCAD.DerivedSpecification

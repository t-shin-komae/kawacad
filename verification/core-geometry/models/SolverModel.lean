import spec.Recalculation
import models.RecalculationModel

/-!
# 段階的な投影処理の参考モデル

拘束の適用、形状の補正、一致座標の伝播を段階として受け取り、指定の回数内で反復する。
製品仕様に求解順を定めるためではなく、特定の探索手順や停止条件の影響を調べるために使う。
-/

namespace KawaCAD.SolverModel

open Recalculation (Failure)

-- 段階的な投影を試すための参考モデル。
-- 編集を確定できる条件は、ここで使う投影順・反復回数・打ち切り規則に依存しない。
structure SolverPasses (G : Type) where
  ordinary : G → Except Failure G
  pairedAxisDistances : G → Except Failure G
  tangent : G → Except Failure G
  preserveCoincidentLineShapes : G → Except Failure G
  rectangularChains : G → Except Failure G
  midpoint : G → Except Failure G
  polygon : G → G → Except Failure G
  offsetLines : G → Except Failure G
  circles : G → Except Failure G
  propagateCoincidence : G → G → Except Failure G
  earlyNonCoincidentConflict : G → Bool
  equivalent : G → G → Bool

def SolverPasses.step (passes : SolverPasses G) (previous : G) : Except Failure G := do
  let g ← passes.ordinary previous
  let g ← passes.pairedAxisDistances g
  let g ← passes.tangent g
  let g ← passes.preserveCoincidentLineShapes g
  let g ← passes.rectangularChains g
  let g ← passes.midpoint g
  let g ← passes.polygon previous g
  let g ← passes.offsetLines g
  passes.circles g

-- 使わない処理段階には恒等関数を渡す。途中で返った候補も、確定前に成立条件を確認する必要がある。
def iterateSolver (passes : SolverPasses G) : Nat → G → Except Failure G
  | 0, _ => .error .didNotConverge
  | fuel + 1, before => do
      let g ← passes.step before
      if passes.earlyNonCoincidentConflict g then return g
      let propagated ← passes.propagateCoincidence before g
      if passes.equivalent before propagated then return propagated
      iterateSolver passes fuel propagated

theorem exhausted_solver_rejects (passes : SolverPasses G) (input : G) :
    iterateSolver passes 0 input = .error .didNotConverge := rfl

end KawaCAD.SolverModel

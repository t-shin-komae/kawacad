#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 || ( $# -eq 1 && $1 != --strict ) ]]; then
  echo 'usage: bash verification/core-geometry/check.sh [--strict]' >&2
  exit 2
fi

cd "$(dirname "$0")/../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
export LEAN_PATH="$build${LEAN_PATH:+:$LEAN_PATH}"
mkdir -p "$build/spec" "$build/models" "$build/conformance"

for module in spec.Geometry spec.PatternElements spec.Constraints spec.Ellipse spec.DerivedGeometry \
  spec.EditSpecification spec.Recalculation spec.EditContract spec.GeometryPolicy spec.ShapeSelection \
  models.PatternElementsRegression models.RecalculationModel \
  models.ShapeSelection models.SolverModel models.NumericalSolver models.DegreesOfFreedom \
  models.DerivedGeometry models.DerivedGeometryRegression models.RecalculationRegression \
  models.FeasibleUpdates models.FurtherFindings models.ReferenceEdits \
  models.LineEdits models.DrivingEdits; do
  lean -o "$build/${module//.//}.olean" "verification/core-geometry/${module//.//}.lean"
done

cargo run --quiet --locked -p kawacad-core --example lean_conformance > "$build/observations.json"
if [[ $# -eq 1 ]]; then
  set -- strict
fi
lean --run verification/core-geometry/conformance/CoreConformance.lean "$build/observations.json" "$@"

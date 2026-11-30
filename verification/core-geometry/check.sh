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

for module in Geometry Constraints EditSpecification Recalculation SolverModel NumericalSolver DegreesOfFreedom DerivedGeometry \
  EditContract GeometryPolicy ShapeSelection RecalculationRegression FeasibleUpdates FurtherFindings \
  ReferenceEdits LineEdits DrivingEdits; do
  lean -o "$build/$module.olean" "verification/core-geometry/$module.lean"
done

cargo run --quiet --locked -p kawacad-core --example lean_conformance > "$build/observations.json"
if [[ $# -eq 1 ]]; then
  set -- strict
fi
lean --run verification/core-geometry/CoreConformance.lean "$build/observations.json" "$@"

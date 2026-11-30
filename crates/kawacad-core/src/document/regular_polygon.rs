use super::*;

pub(in crate::document) fn polygon_sides(
    entities: &[Entity],
    constraint: &Constraint,
) -> CommandResult<Vec<LineSegment>> {
    let invalid = || CommandError::InvalidValue {
        field: "regular polygon",
        reason: "expected five, six, or eight distinct line segments in boundary order",
    };
    let targets = &constraint.targets;
    if !matches!(targets.len(), 5 | 6 | 8) {
        return Err(invalid());
    }
    let mut ids = BTreeSet::new();
    targets
        .iter()
        .map(|target| {
            let ConstraintTarget::Entity(id) = target else {
                return Err(invalid());
            };
            if !ids.insert(id) {
                return Err(invalid());
            }
            find_entity(entities, id)
                .and_then(|entity| match entity.kind {
                    EntityKind::LineSegment(line) => Some(line),
                    _ => None,
                })
                .ok_or_else(invalid)
        })
        .collect()
}

fn unit_vertices(count: usize, orientation: f64) -> Vec<Point2> {
    (0..count)
        .map(|index| {
            let angle = orientation * std::f64::consts::TAU * index as f64 / count as f64;
            Point2::new(angle.cos(), angle.sin())
        })
        .collect()
}

fn center(sides: &[LineSegment]) -> Point2 {
    let n = sides.len() as f64;
    Point2::new(
        sides
            .iter()
            .map(|side| side.start.x_mm + side.end.x_mm)
            .sum::<f64>()
            / (2.0 * n),
        sides
            .iter()
            .map(|side| side.start.y_mm + side.end.y_mm)
            .sum::<f64>()
            / (2.0 * n),
    )
}

fn units(sides: &[LineSegment]) -> Vec<Point2> {
    let area = sides
        .iter()
        .map(|side| cross_product(side.start, side.end))
        .sum::<f64>();
    unit_vertices(sides.len(), if area < 0.0 { -1.0 } else { 1.0 })
}

fn complex_product(first: Point2, second: Point2) -> Point2 {
    Point2::new(
        first.x_mm * second.x_mm - first.y_mm * second.y_mm,
        first.x_mm * second.y_mm + first.y_mm * second.x_mm,
    )
}

fn difference(a: Point2, b: Point2) -> Point2 {
    Point2::new(a.x_mm - b.x_mm, a.y_mm - b.y_mm)
}

fn relative_transform(vector: Point2, unit: Point2) -> Point2 {
    let denominator = dot_product(unit, unit);
    Point2::new(
        dot_product(unit, vector) / denominator,
        cross_product(unit, vector) / denominator,
    )
}

fn vertex(origin: Point2, transform: Point2, unit: Point2) -> Point2 {
    let offset = complex_product(transform, unit);
    Point2::new(origin.x_mm + offset.x_mm, origin.y_mm + offset.y_mm)
}

fn project_polygon(
    entities: &mut [Entity],
    polygon: &Constraint,
    unit: &[Point2],
    origin: Point2,
    transform: Point2,
) -> CommandResult {
    for (index, target) in polygon.targets.iter().enumerate() {
        let id = constraint_target_entity_id(target);
        let entity =
            find_entity_mut(entities, id).ok_or_else(|| CommandError::missing("entity", id))?;
        entity.kind = EntityKind::LineSegment(LineSegment {
            start: vertex(origin, transform, unit[index]),
            end: vertex(origin, transform, unit[(index + 1) % unit.len()]),
        });
        entity.validate().map_err(CommandError::InvalidEntity)?;
    }
    Ok(())
}

pub(in crate::document) fn polygon_is_regular(
    entities: &[Entity],
    constraint: &Constraint,
) -> bool {
    let Ok(sides) = polygon_sides(entities, constraint) else {
        return false;
    };
    let unit = units(&sides);
    let origin = center(&sides);
    let transform = difference(sides[0].start, origin);
    sides.iter().enumerate().all(|(index, side)| {
        points_close(side.start, vertex(origin, transform, unit[index]))
            && points_close(
                side.end,
                vertex(origin, transform, unit[(index + 1) % unit.len()]),
            )
    })
}

pub(in crate::document) fn polygon_constraint_for_side<'a>(
    constraints: &'a [Constraint],
    id: &str,
) -> Option<&'a Constraint> {
    constraints.iter().find(|constraint| {
        constraint.kind == ConstraintKind::RegularPolygon
            && constraint
                .targets
                .iter()
                .any(|target| constraint_target_entity_id(target) == id)
    })
}

pub(in crate::document) fn apply_polygon_side_edit(
    before: &[Entity],
    after: &mut [Entity],
    polygon: &Constraint,
    edited_side: &str,
) -> CommandResult {
    let original = polygon_sides(before, polygon)?;
    let changed = polygon_sides(after, polygon)?;
    let index = polygon
        .targets
        .iter()
        .position(|target| constraint_target_entity_id(target) == edited_side)
        .expect("edited side belongs to polygon");
    let old = original[index];
    let new = changed[index];
    let start_delta = difference(new.start, old.start);
    let end_delta = difference(new.end, old.end);
    let mut origin = center(&original);
    let unit = units(&original);
    let next = (index + 1) % unit.len();
    let transform = if points_close(start_delta, end_delta) {
        origin.x_mm += start_delta.x_mm;
        origin.y_mm += start_delta.y_mm;
        difference(original[0].start, center(&original))
    } else if points_close(new.start, old.start) {
        relative_transform(difference(new.end, origin), unit[next])
    } else if points_close(new.end, old.end) {
        relative_transform(difference(new.start, origin), unit[index])
    } else {
        relative_transform(
            difference(new.end, new.start),
            difference(unit[next], unit[index]),
        )
    };
    project_polygon(after, polygon, &unit, origin, transform)
}

pub(in crate::document) fn apply_regular_polygons(
    parameters: &[Parameter],
    previous: &[Entity],
    entities: &mut [Entity],
    constraints: &[Constraint],
) -> CommandResult {
    for polygon in constraints
        .iter()
        .filter(|item| item.kind == ConstraintKind::RegularPolygon)
    {
        let original = polygon_sides(previous, polygon)?;
        let sides = polygon_sides(entities, polygon)?;
        let unit = units(&original);
        let mut origin = center(&sides);
        let mut transform = Point2::new(0.0, 0.0);
        for (index, side) in sides.iter().enumerate() {
            let next = (index + 1) % unit.len();
            for (point, reference) in [(side.start, unit[index]), (side.end, unit[next])] {
                let offset = difference(point, origin);
                transform.x_mm += dot_product(reference, offset);
                transform.y_mm += cross_product(reference, offset);
            }
        }
        transform.x_mm /= 2.0 * sides.len() as f64;
        transform.y_mm /= 2.0 * sides.len() as f64;

        let mut anchors = Vec::new();
        for (index, side) in polygon.targets.iter().enumerate() {
            let id = constraint_target_entity_id(side);
            for (point, vertex_index) in [
                (ControlPointKind::Start, index),
                (ControlPointKind::End, (index + 1) % unit.len()),
            ] {
                let target = ConstraintTarget::ControlPoint {
                    entity_id: id.to_owned(),
                    point,
                };
                if constraints.iter().any(|item| {
                    item.kind == ConstraintKind::Fixed && item.targets == [target.clone()]
                }) {
                    anchors.push((vertex_index, point_for_target(previous, &target)?));
                }
            }
        }
        if let Some((first, position)) = anchors.first().copied() {
            if let Some((second, other)) =
                anchors.iter().copied().find(|(index, _)| *index != first)
            {
                transform = relative_transform(
                    difference(other, position),
                    difference(unit[second], unit[first]),
                );
            }
            origin = difference(position, complex_product(transform, unit[first]));
        }
        if let Some(dimension) = constraints.iter().find(|item| {
            item.kind == ConstraintKind::SegmentLength
                && item
                    .targets
                    .first()
                    .is_some_and(|target| polygon.targets.contains(target))
        }) {
            let radius =
                resolve_length_value_mm(parameters, dimension.value.as_ref(), "segment length")?
                    / (2.0 * (std::f64::consts::PI / sides.len() as f64).sin());
            let length = transform.x_mm.hypot(transform.y_mm);
            if length <= GEOMETRY_EPSILON_MM {
                return Err(CommandError::InvalidValue {
                    field: "regular polygon",
                    reason: "radius must be positive",
                });
            }
            // Driving an edge length preserves orientation and center unless another constraint
            // moves the polygon. The ordinary segment-length pass is skipped for these sides.
            transform.x_mm *= radius / length;
            transform.y_mm *= radius / length;
            if let Some((first, position)) = anchors.first().copied() {
                origin = difference(position, complex_product(transform, unit[first]));
            }
        }
        if let Some((index, axis)) = constraints.iter().find_map(|item| {
            let axis = match item.kind {
                ConstraintKind::Horizontal => Point2::new(1.0, 0.0),
                ConstraintKind::Vertical => Point2::new(0.0, 1.0),
                _ => return None,
            };
            let [target] = item.targets.as_slice() else {
                return None;
            };
            polygon
                .targets
                .iter()
                .position(|side| side == target)
                .map(|index| (index, axis))
        }) {
            let chord = difference(unit[(index + 1) % unit.len()], unit[index]);
            let current = complex_product(transform, chord);
            let axis = align_direction(axis, current);
            let length = current.x_mm.hypot(current.y_mm);
            transform =
                relative_transform(Point2::new(axis.x_mm * length, axis.y_mm * length), chord);
            if let Some((first, position)) = anchors.first().copied() {
                origin = difference(position, complex_product(transform, unit[first]));
            }
        }
        project_polygon(entities, polygon, &unit, origin, transform)?;
    }
    Ok(())
}

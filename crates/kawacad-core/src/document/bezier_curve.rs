use super::*;

pub(in crate::document) const CURVE_TOLERANCE_MM: f64 = 0.02;

pub(in crate::document) struct SmoothJoin {
    pub position: Point2,
    pub direction: Point2,
    pub follower_position: Point2,
    pub follower_direction: Point2,
    pub follower_length: f64,
}

fn endpoint_inward_vector(
    entity: &Entity,
    point: ControlPointKind,
) -> CommandResult<(Point2, Point2)> {
    let invalid = || CommandError::InvalidValue {
        field: "smooth join",
        reason: "select endpoints of two shapes, including a Bézier curve",
    };
    let start = match point {
        ControlPointKind::Start => true,
        ControlPointKind::End => false,
        _ => return Err(invalid()),
    };
    let position = point_from_entity_control_point(entity, point)?;
    let vector = match entity.kind {
        EntityKind::LineSegment(line) | EntityKind::CenterLine(line) => {
            let opposite = if start { line.end } else { line.start };
            Point2::new(opposite.x_mm - position.x_mm, opposite.y_mm - position.y_mm)
        }
        EntityKind::Arc(arc) => {
            let sign = if start { 1.0 } else { -1.0 } * arc.sweep_angle_rad.signum();
            Point2::new(
                -(position.y_mm - arc.center.y_mm) * sign,
                (position.x_mm - arc.center.x_mm) * sign,
            )
        }
        EntityKind::CubicBezier(curve) => {
            let handle = if start {
                curve.start_handle
            } else {
                curve.end_handle
            };
            Point2::new(handle.x_mm - position.x_mm, handle.y_mm - position.y_mm)
        }
        _ => return Err(invalid()),
    };
    Ok((position, vector))
}

pub(in crate::document) fn smooth_join_targets(
    entities: &[Entity],
    targets: &[ConstraintTarget],
) -> CommandResult<SmoothJoin> {
    let invalid = || CommandError::InvalidValue {
        field: "smooth join",
        reason: "the second endpoint must belong to a different Bézier curve",
    };
    let [ConstraintTarget::ControlPoint {
        entity_id: first,
        point: first_point,
    }, ConstraintTarget::ControlPoint {
        entity_id: second,
        point: second_point,
    }] = targets
    else {
        return Err(invalid());
    };
    if first == second {
        return Err(invalid());
    }
    let reference = find_entity(entities, first).ok_or_else(invalid)?;
    let follower = find_entity(entities, second).ok_or_else(invalid)?;
    if !matches!(follower.kind, EntityKind::CubicBezier(_)) {
        return Err(invalid());
    }
    let (position, tangent) = endpoint_inward_vector(reference, *first_point)?;
    let (follower_position, follower_tangent) = endpoint_inward_vector(follower, *second_point)?;
    let unit = |vector: Point2| normalized_direction(Point2::new(0.0, 0.0), vector);
    Ok(SmoothJoin {
        position,
        direction: unit(tangent),
        follower_position,
        follower_direction: unit(follower_tangent),
        follower_length: follower_tangent.x_mm.hypot(follower_tangent.y_mm),
    })
}

pub(in crate::document) fn apply_smooth_join(
    entities: &mut [Entity],
    constraint: &Constraint,
) -> CommandResult {
    let join = smooth_join_targets(entities, &constraint.targets)?;
    let ConstraintTarget::ControlPoint { entity_id, point } = &constraint.targets[1] else {
        unreachable!("smooth join target is an endpoint");
    };
    let entity = find_entity_mut(entities, entity_id).expect("validated follower");
    let EntityKind::CubicBezier(curve) = &mut entity.kind else {
        unreachable!("smooth join follower is a Bézier curve");
    };
    let is_start = *point == ControlPointKind::Start;
    curve.set_endpoint(is_start, join.position);
    let handle = Point2::new(
        join.position.x_mm - join.direction.x_mm * join.follower_length,
        join.position.y_mm - join.direction.y_mm * join.follower_length,
    );
    if is_start {
        curve.start_handle = handle;
    } else {
        curve.end_handle = handle;
    }
    entity.validate().map_err(CommandError::InvalidEntity)
}

pub(in crate::document) fn offset_bezier_points(
    curve: CubicBezier,
    distance: f64,
) -> CommandResult<Vec<Point2>> {
    fn offset_at(curve: CubicBezier, distance: f64, t: f64) -> CommandResult<Point2> {
        let p = curve.point(t);
        let tangent = curve.derivative(t);
        let speed = tangent.x_mm.hypot(tangent.y_mm);
        if speed <= GEOMETRY_EPSILON_MM {
            return Err(CommandError::InvalidValue {
                field: "offset source",
                reason: "the Bézier curve has a cusp",
            });
        }
        Ok(Point2::new(
            p.x_mm - distance * tangent.y_mm / speed,
            p.y_mm + distance * tangent.x_mm / speed,
        ))
    }
    fn bounded_chord_error(curve: CubicBezier, offset: f64, a: f64, b: f64) -> f64 {
        let second_difference = |p: Point2, q: Point2, r: Point2| {
            Point2::new(
                6. * (r.x_mm - 2. * q.x_mm + p.x_mm),
                6. * (r.y_mm - 2. * q.y_mm + p.y_mm),
            )
        };
        let first = second_difference(curve.start, curve.start_handle, curve.end_handle);
        let last = second_difference(curve.start_handle, curve.end_handle, curve.end);
        let jerk = Point2::new(last.x_mm - first.x_mm, last.y_mm - first.y_mm);
        let accel = |t: f64| Point2::new(first.x_mm + jerk.x_mm * t, first.y_mm + jerk.y_mm * t);
        let magnitude = |p: Point2| p.x_mm.hypot(p.y_mm);
        let interval = b - a;
        let start_accel = accel(a);
        let acceleration = magnitude(start_accel).max(magnitude(accel(b)));
        let start_velocity = curve.derivative(a);
        let middle_velocity = curve.derivative((a + b) / 2.);
        let end_velocity = curve.derivative(b);
        let mut speed = magnitude(middle_velocity) - acceleration * interval / 2.;
        if magnitude(middle_velocity) > GEOMETRY_EPSILON_MM {
            // The velocity is quadratic. Its projections lie within the
            // projections of the three Bernstein control vectors.
            let axis = normalized_direction(Point2::new(0., 0.), middle_velocity);
            let velocity_control = Point2::new(
                start_velocity.x_mm + start_accel.x_mm * interval / 2.,
                start_velocity.y_mm + start_accel.y_mm * interval / 2.,
            );
            let projected = [start_velocity, velocity_control, end_velocity]
                .map(|velocity| dot_product(axis, velocity));
            speed = speed.max(projected[0].min(projected[1]).min(projected[2]));
        }
        if speed <= GEOMETRY_EPSILON_MM {
            return f64::INFINITY;
        }
        // For the velocity angle θ, θ' = cross(v, a) / |v|². Bounding
        // this numerator separately avoids treating tangential acceleration
        // as a change in the normal direction. The numerator is quadratic.
        let cross_start = cross_product(start_velocity, start_accel);
        let cross_end = cross_product(end_velocity, accel(b));
        let cross_rate_start = cross_product(start_velocity, jerk);
        let cross_rate_end = cross_product(end_velocity, jerk);
        let cross_control = cross_start + cross_rate_start * interval / 2.;
        let cross_bound = cross_start
            .abs()
            .max(cross_control.abs())
            .max(cross_end.abs());
        let cross_rate_bound = cross_rate_start.abs().max(cross_rate_end.abs());
        let angle_rate = cross_bound / speed / speed;
        let angle_acceleration =
            cross_rate_bound / speed / speed + 2. * angle_rate * acceleration / speed;
        let normal_acceleration = angle_acceleration + angle_rate.powi(2);
        // Linear interpolation of the offset has error at most M Δt²/8.
        (acceleration + offset.abs() * normal_acceleration) * interval.powi(2) / 8.
    }

    fn subdivide(
        curve: CubicBezier,
        distance: f64,
        range: [(f64, Point2); 2],
        depth: usize,
        points: &mut Vec<Point2>,
    ) -> CommandResult {
        // Preserve the former segment budget while allowing local refinement.
        if depth > 28 || points.len() > (1 << 15) {
            return Err(CommandError::InvalidValue {
                field: "offset distance",
                reason: "the Bézier offset cannot be resolved at this distance",
            });
        }
        let [(a, start), (b, end)] = range;
        let mid = (a + b) / 2.0;
        let middle = offset_at(curve, distance, mid)?;
        let chord = LineSegment::new(start, end);
        let first_quarter = offset_at(curve, distance, (a + mid) / 2.0)?;
        let last_quarter = offset_at(curve, distance, (mid + b) / 2.0)?;
        let ordered = [start, first_quarter, middle, last_quarter, end]
            .windows(2)
            .all(|pair| {
                dot_product(
                    direction(LineSegment::new(pair[0], pair[1])),
                    direction(chord),
                ) > 0.0
            });
        if ordered && bounded_chord_error(curve, distance, a, b) <= CURVE_TOLERANCE_MM {
            let original = LineSegment::new(curve.point(a), curve.point(b));
            if dot_product(direction(chord), direction(original)) <= 0.0 {
                return Err(CommandError::InvalidValue {
                    field: "offset distance",
                    reason: "the Bézier offset folds back at this distance",
                });
            }
            points.push(end);
            return Ok(());
        }
        subdivide(
            curve,
            distance,
            [(a, start), (mid, middle)],
            depth + 1,
            points,
        )?;
        subdivide(
            curve,
            distance,
            [(mid, middle), (b, end)],
            depth + 1,
            points,
        )
    }
    let start = offset_at(curve, distance, 0.0)?;
    let end = offset_at(curve, distance, 1.0)?;
    // An exactly straight, forward curve has no geometric chord error even
    // when the rate of travel changes rapidly near a short endpoint handle.
    let control_edges = [
        LineSegment::new(curve.start, curve.start_handle),
        LineSegment::new(curve.start_handle, curve.end_handle),
        LineSegment::new(curve.end_handle, curve.end),
    ];
    let chord = Point2::new(
        curve.end.x_mm - curve.start.x_mm,
        curve.end.y_mm - curve.start.y_mm,
    );
    let tangents = control_edges.map(|edge| {
        Point2::new(
            edge.end.x_mm - edge.start.x_mm,
            edge.end.y_mm - edge.start.y_mm,
        )
    });
    if tangents
        .into_iter()
        .all(|tangent| cross_product(chord, tangent) == 0.)
    {
        let [first, middle, last] = tangents.map(|tangent| dot_product(chord, tangent));
        // The quadratic derivative in Bernstein form is strictly positive
        // when its two end coefficients are positive and b > -sqrt(a*c).
        if first > 0. && last > 0. && middle > -(first.sqrt() * last.sqrt()) {
            return Ok(vec![start, end]);
        }
    }
    let mut points = vec![start];
    subdivide(curve, distance, [(0.0, start), (1.0, end)], 0, &mut points)?;
    Ok(points)
}

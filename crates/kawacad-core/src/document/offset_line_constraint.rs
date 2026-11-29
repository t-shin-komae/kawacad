use super::*;

pub(in crate::document) fn is_offset_line_constraint(constraint: &Constraint) -> bool {
    constraint.kind == ConstraintKind::PointOnLine
        && constraint
            .targets
            .iter()
            .any(|target| matches!(target, ConstraintTarget::OffsetLine { .. }))
}

pub(in crate::document) fn offset_line_for_target(
    document: &ProjectDocument,
    target: &ConstraintTarget,
) -> CommandResult<LineSegment> {
    let ConstraintTarget::OffsetLine {
        offset_id,
        source_id,
    } = target
    else {
        return line_for_entity_target(&document.entities, target);
    };
    let offset = document
        .derived_element(offset_id)
        .ok_or_else(|| CommandError::broken_reference("constraint", "offset", offset_id))?;
    let mut lines = document
        .offset_line_edges(offset)?
        .into_iter()
        .filter(|(_, root)| root == source_id);
    match (lines.next(), lines.next()) {
        (Some((edge, _)), None) => match edge.kind {
            EntityKind::LineSegment(line) | EntityKind::CenterLine(line) => Ok(line),
            _ => unreachable!("offset line metadata is only recorded for lines"),
        },
        _ => Err(CommandError::InvalidValue {
            field: "constraint targets",
            reason: "offset must have exactly one straight edge from the specified source",
        }),
    }
}

pub(in crate::document) fn offset_line_constraint_targets<'a>(
    document: &ProjectDocument,
    targets: &'a [ConstraintTarget],
) -> CommandResult<(&'a ConstraintTarget, Point2, LineSegment)> {
    let (point_target, line_target, offset_id) = match targets {
        [point, line @ ConstraintTarget::OffsetLine { offset_id, .. }]
        | [line @ ConstraintTarget::OffsetLine { offset_id, .. }, point] => {
            (point, line, offset_id)
        }
        _ => {
            return Err(CommandError::InvalidValue {
                field: "constraint targets",
                reason: "offset line constraint requires a point and one offset edge",
            })
        }
    };
    let offset = document.derived_element(offset_id);
    if offset.is_some_and(|offset| {
        offset_depends_on(
            document,
            offset,
            constraint_target_entity_id(point_target),
            &mut BTreeSet::new(),
        )
    }) {
        return Err(CommandError::InvalidValue {
            field: "constraint targets",
            reason: "a point cannot drive the offset it follows",
        });
    }
    Ok((
        point_target,
        point_for_target(&document.entities, point_target)?,
        offset_line_for_target(document, line_target)?,
    ))
}

fn offset_depends_on<'a>(
    document: &'a ProjectDocument,
    element: &'a DerivedElement,
    entity_id: &str,
    visited: &mut BTreeSet<&'a str>,
) -> bool {
    visited.insert(&element.id)
        && derived_element_source_ids(element).any(|id| {
            id == entity_id
                || document
                    .derived_element(id)
                    .is_some_and(|parent| offset_depends_on(document, parent, entity_id, visited))
        })
}

pub(in crate::document) fn offset_line_pending_removal(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> bool {
    constraint.targets.iter().any(|target| match target {
        ConstraintTarget::OffsetLine { offset_id, .. } => document
            .derived_element(offset_id)
            .is_some_and(|offset| document.resolve_derived_element(offset).is_err()),
        _ => false,
    })
}

pub(in crate::document) fn apply_offset_line_constraints(
    document: &ProjectDocument,
    parameters: &[Parameter],
    entities: &mut [Entity],
    constraints: &[Constraint],
) -> CommandResult {
    let mut working = document.clone();
    working.parameters = parameters.to_vec();
    working.entities = entities.to_vec();
    for constraint in constraints
        .iter()
        .filter(|item| is_offset_line_constraint(item))
    {
        let (target, point, line) =
            match offset_line_constraint_targets(&working, &constraint.targets) {
                Err(_) if offset_line_pending_removal(&working, constraint) => continue,
                result => result?,
            };
        set_point_for_target(
            &mut working.entities,
            target,
            project_point_onto_line(point, line),
        )?;
    }
    entities.clone_from_slice(&working.entities);
    Ok(())
}

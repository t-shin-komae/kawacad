use super::support::{point, point_entity};
use kawacad_core::command::{CommandError, DocumentCommand as Cmd};
use kawacad_core::constraints::ConstraintTarget;
use kawacad_core::derived::DerivedElementKind;
use kawacad_core::document::ProjectDocument;
use kawacad_core::geometry::{Entity, EntityKind, Point2};
use kawacad_core::snapshot::CanvasViewMode;
use serde::Serialize;

#[derive(Serialize)]
pub(super) struct Observation {
    id: &'static str,
    error: Option<String>,
    error_kind: Option<&'static str>,
    preview_agrees: bool,
    state_unchanged: bool,
    history_agrees: bool,
    reloadable: Option<bool>,
    preflight: Option<bool>,
    entity_ids_before: Vec<String>,
    figures: Vec<Figure>,
    parameter: Option<f64>,
    derived_ids: Vec<String>,
    remaining_degrees: Vec<usize>,
    marker_positions: Vec<[f64; 2]>,
    marker_count: usize,
    reference_nodes: Vec<ReferenceNode>,
    dimension_label_offsets: Vec<[f64; 2]>,
}

#[derive(Serialize)]
struct Figure {
    id: String,
    layer: Option<String>,
    style: Option<String>,
    kind: &'static str,
    points: Vec<[f64; 2]>,
    radius: Option<f64>,
    start_degrees: Option<f64>,
    sweep_degrees: Option<f64>,
    ellipse_axes: Option<[f64; 2]>,
    ellipse_angle_degrees: Option<f64>,
}

#[derive(Serialize)]
struct ReferenceNode {
    id: String,
    targets: Vec<String>,
    kind: &'static str,
}

fn target_ids(targets: &[ConstraintTarget]) -> Vec<String> {
    targets
        .iter()
        .flat_map(|target| match target {
            ConstraintTarget::Entity(id) | ConstraintTarget::ControlPoint { entity_id: id, .. } => {
                vec![id.clone()]
            }
            ConstraintTarget::OffsetLine {
                offset_id,
                source_id,
            } => {
                vec![offset_id.clone(), source_id.clone()]
            }
        })
        .collect()
}

fn references(doc: &ProjectDocument) -> Vec<ReferenceNode> {
    doc.entities()
        .iter()
        .map(|entity| ReferenceNode {
            id: entity.id.clone(),
            targets: vec![],
            kind: "entity",
        })
        .chain(doc.derived_elements().iter().map(|element| {
            let (kind, sources) = match &element.kind {
                DerivedElementKind::OffsetCurve(offset) => ("offset", &offset.source_entity_ids),
                DerivedElementKind::Fillet(fillet) => ("fillet", &fillet.source_entity_ids),
            };
            ReferenceNode {
                id: element.id.clone(),
                targets: sources.clone(),
                kind,
            }
        }))
        .chain(doc.constraints().iter().map(|rule| ReferenceNode {
            id: rule.id.clone(),
            targets: target_ids(&rule.targets),
            kind: "constraint",
        }))
        .chain(
            doc.measurement_annotations()
                .iter()
                .map(|annotation| ReferenceNode {
                    id: annotation.id.clone(),
                    targets: target_ids(&annotation.targets),
                    kind: "measurement",
                }),
        )
        .chain(
            doc.stitch_start_points()
                .iter()
                .map(|marker| ReferenceNode {
                    id: marker.id.clone(),
                    targets: vec![marker.target_id.clone()],
                    kind: "stitch",
                }),
        )
        .chain(doc.parts().iter().map(|part| {
            ReferenceNode {
                id: part.id.clone(),
                targets: part
                    .entity_ids
                    .iter()
                    .chain(&part.free_text_ids)
                    .cloned()
                    .collect(),
                kind: "part",
            }
        }))
        .chain(doc.free_texts().iter().map(|text| ReferenceNode {
            id: text.id.clone(),
            targets: vec![],
            kind: "freeText",
        }))
        .collect()
}

fn coordinates(p: Point2) -> [f64; 2] {
    [p.x_mm, p.y_mm]
}

fn figure(entity: Entity) -> Figure {
    let start_degrees = match entity.kind {
        EntityKind::Arc(arc) => Some(arc.start_angle_rad.to_degrees()),
        _ => None,
    };
    let (ellipse_axes, ellipse_angle_degrees) = match entity.kind {
        EntityKind::Ellipse(e) => (
            Some([2.0 * e.first_radius_mm, 2.0 * e.second_radius_mm]),
            Some(e.angle_rad.to_degrees()),
        ),
        _ => (None, None),
    };
    let (kind, points, radius, sweep_degrees) = match entity.kind {
        EntityKind::Ellipse(e) => ("ellipse", vec![coordinates(e.center)], None, None),
        EntityKind::Point(p) => ("point", vec![coordinates(p)], None, None),
        EntityKind::StitchGuide(ref holes) => (
            "stitchGuide",
            holes
                .iter()
                .map(|hole| coordinates(hole.position))
                .collect(),
            None,
            None,
        ),
        EntityKind::LineSegment(l) | EntityKind::CenterLine(l) => (
            "line",
            vec![coordinates(l.start), coordinates(l.end)],
            None,
            None,
        ),
        EntityKind::Circle(c) => (
            "circle",
            vec![coordinates(c.center)],
            Some(c.radius_mm),
            None,
        ),
        EntityKind::Arc(a) => (
            "arc",
            vec![coordinates(a.center)],
            Some(a.radius_mm),
            Some(a.sweep_angle_rad.to_degrees()),
        ),
        EntityKind::CubicBezier(c) => (
            "bezier",
            [c.start, c.start_handle, c.end_handle, c.end]
                .map(coordinates)
                .to_vec(),
            None,
            None,
        ),
    };
    Figure {
        id: entity.id,
        layer: entity.layer_id,
        style: entity.style_id,
        kind,
        points,
        radius,
        start_degrees,
        sweep_degrees,
        ellipse_axes,
        ellipse_angle_degrees,
    }
}

fn state(doc: &ProjectDocument) -> serde_json::Value {
    serde_json::to_value(doc).expect("serialize document state without validating")
}

fn history_states(doc: &ProjectDocument, redo: bool) -> Vec<serde_json::Value> {
    let mut cursor = doc.clone();
    let mut states = Vec::new();
    while if redo {
        cursor.can_redo()
    } else {
        cursor.can_undo()
    } {
        let result = if redo { cursor.redo() } else { cursor.undo() };
        result.expect("read history");
        states.push(state(&cursor));
    }
    states
}

pub(super) fn add(doc: &mut ProjectDocument, cmd: Cmd) {
    doc.apply_command(cmd).expect("prepare scenario");
}

pub(super) fn observe(
    id: &'static str,
    doc: ProjectDocument,
    cmd: Cmd,
    preflight: Option<bool>,
) -> Observation {
    observe_with_options(id, doc, cmd, preflight, true)
}

pub(super) fn observe_edit(id: &'static str, doc: ProjectDocument, cmd: Cmd) -> Observation {
    observe_with_options(id, doc, cmd, None, false)
}

pub(super) fn observe_with_options(
    id: &'static str,
    mut doc: ProjectDocument,
    cmd: Cmd,
    preflight: Option<bool>,
    check_reload: bool,
) -> Observation {
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("unrelated-probe", point(99., -99.))),
    );
    // Exercise rollback of a populated redo stack.
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("redo-probe", point(99., 99.))),
    );
    doc.undo().expect("prepare redo history");
    let before = doc.clone();
    let preview = doc.preview_command(cmd.clone());
    let result = doc.apply_command(cmd);

    let preview_agrees = match (&preview, &result) {
        (Ok(candidate), Ok(())) => state(candidate) == state(&doc),
        (Err(left), Err(right)) => left == right,
        _ => false,
    };
    let history_agrees = if result.is_ok() {
        let mut cursor = doc.clone();
        !doc.can_redo()
            && cursor.undo().is_ok()
            && state(&cursor) == state(&before)
            && history_states(&cursor, false) == history_states(&before, false)
            && cursor.redo().is_ok()
            && state(&cursor) == state(&doc)
    } else {
        history_states(&doc, false) == history_states(&before, false)
            && history_states(&doc, true) == history_states(&before, true)
    };
    let reloadable = check_reload.then(|| {
        doc.to_json_pretty_string()
            .is_ok_and(|json| ProjectDocument::from_json_str(&json).is_ok())
    });
    let error_kind = result.as_ref().err().map(|error| match error {
        CommandError::Constraint(error) => match error.code {
            kawacad_core::command::ConstraintCommandErrorCode::Conflicting => "conflict",
            kawacad_core::command::ConstraintCommandErrorCode::Duplicate => "duplicateConstraint",
            _ => "invalidConstraint",
        },
        CommandError::DuplicateId { .. } => "duplicateId",
        CommandError::UnresolvedDimension
        | CommandError::InvalidValue {
            field: "constraint",
            reason:
                "constraint solving did not converge" | "constraint propagation did not converge",
        } => "unresolved",
        CommandError::InvalidValue { .. } => "invalidValue",
        CommandError::DimensionSideChangeRequiresConfirmation => "confirmationRequired",
        _ => "other",
    });
    let error = result.err().map(|error| format!("{error:?}"));
    Observation {
        id,
        error,
        error_kind,
        preflight,
        preview_agrees,
        state_unchanged: state(&before) == state(&doc)
            && before.document_warnings() == doc.document_warnings(),
        history_agrees,
        reloadable,
        entity_ids_before: before.entities().iter().map(|e| e.id.clone()).collect(),
        figures: doc
            .drawing_snapshot(CanvasViewMode::EditDisplay)
            .entities
            .into_iter()
            .map(figure)
            .collect(),
        parameter: doc.parameter("p").map(|p| p.value_mm),
        derived_ids: doc
            .derived_elements()
            .iter()
            .map(|d| d.id.clone())
            .collect(),
        remaining_degrees: doc
            .entity_constraint_statuses()
            .iter()
            .filter(|status| status.entity_id != "unrelated-probe")
            .map(|s| s.remaining_dof)
            .collect(),
        marker_positions: doc
            .canvas_projection(CanvasViewMode::EditDisplay)
            .stitch_start_points
            .into_iter()
            .map(|m| coordinates(m.position_mm))
            .collect(),
        marker_count: doc.stitch_start_points().len(),
        reference_nodes: references(&doc),
        dimension_label_offsets: doc
            .dimension_constraint_annotations()
            .iter()
            .map(|annotation| coordinates(annotation.label_offset_mm))
            .collect(),
    }
}

mod support;

use kawacad_core::command::{CommandError, ConstraintCommandErrorCode, DocumentCommand as Cmd};
use kawacad_core::constraints::{
    Constraint, ConstraintKind as K, ConstraintTarget, ConstraintValue as V, ControlPointKind as CP,
};
use kawacad_core::document::ProjectDocument;
use kawacad_core::measurement::MeasurementAnnotationKind as M;
use support::*;

fn add(doc: &mut ProjectDocument, cmd: Cmd) {
    doc.apply_command(cmd).unwrap();
}

fn length(id: &str, entity: &str, value: V) -> Constraint {
    constraint(
        id,
        K::SegmentLength,
        vec![entity_target(entity)],
        Some(value),
    )
}

fn ends(entity: &str, reverse: bool) -> Vec<ConstraintTarget> {
    let mut targets = vec![
        point_target(entity, CP::Start),
        point_target(entity, CP::End),
    ];
    if reverse {
        targets.reverse();
    }
    targets
}

fn edge_fixture(center_line: bool) -> ProjectDocument {
    let edge = if center_line {
        center_line_entity
    } else {
        line_entity
    };
    let mut doc = document("driving-dimensions");
    add(
        &mut doc,
        Cmd::AddEntity(edge("a", point(0., 0.), point(10., 0.))),
    );
    add(
        &mut doc,
        Cmd::AddEntity(edge("b", point(0., 5.), point(10., 5.))),
    );
    add(
        &mut doc,
        Cmd::AddParameter(parameter("param", "width", 10.)),
    );
    doc
}

fn assert_duplicate(doc: &mut ProjectDocument, command: Cmd, existing_id: &str) {
    let before = doc.clone();
    for result in [
        doc.prepare_command(command.clone()).unwrap_err(),
        doc.apply_command(command).unwrap_err(),
    ] {
        let CommandError::Constraint(error) = result else {
            panic!("expected a constraint error, got {result:?}");
        };
        assert_eq!(error.code, ConstraintCommandErrorCode::Duplicate);
        assert_eq!(error.existing_constraint_id.as_deref(), Some(existing_id));
    }
    assert_eq!(doc, &before);
    assert_eq!(doc.can_undo(), before.can_undo());
    assert_eq!(doc.can_redo(), before.can_redo());
}

#[test]
fn segment_length_and_endpoint_distance_share_one_driving_dimension() {
    for center_line in [false, true] {
        for reverse_ends in [false, true] {
            for distance_added_first in [false, true] {
                let mut doc = edge_fixture(center_line);
                let segment = length("length", "a", V::FixedMm(10.));
                let distance = constraint(
                    "distance",
                    K::Distance,
                    ends("a", reverse_ends),
                    Some(V::Parameter("param".to_owned())),
                );
                let (first, second) = if distance_added_first {
                    (distance, segment)
                } else {
                    (segment, distance)
                };
                let first_id = first.id.clone();
                add(&mut doc, Cmd::AddConstraint(first));
                assert_duplicate(&mut doc, Cmd::AddConstraint(second.clone()), &first_id);
                assert_duplicate(
                    &mut doc,
                    Cmd::AddConstraint(Constraint {
                        value: Some(V::FixedMm(12.)),
                        ..second
                    }),
                    &first_id,
                );
            }
        }
    }
}

#[test]
fn rejecting_a_retargeted_dimension_or_measurement_conversion_keeps_document_and_history() {
    let mut doc = edge_fixture(false);
    add(
        &mut doc,
        Cmd::AddConstraint(length("existing", "a", V::FixedMm(10.))),
    );
    add(
        &mut doc,
        Cmd::AddConstraint(length("other", "b", V::FixedMm(10.))),
    );
    let measure = measurement_annotation("readout", M::Distance, ends("a", true));
    add(&mut doc, Cmd::AddMeasurementAnnotation(measure.clone()));
    assert_eq!(
        doc.evaluate_measurement_by_id("readout").unwrap().value,
        V::FixedMm(10.)
    );
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("previous-edit", point(20., 20.))),
    );
    doc.undo().unwrap();
    assert!(doc.can_undo() && doc.can_redo());

    let mut baseline = doc.clone();
    let duplicate = constraint("other", K::Distance, ends("a", true), Some(V::FixedMm(10.)));
    assert_duplicate(&mut doc, Cmd::UpdateConstraint(duplicate), "existing");
    assert_duplicate(
        &mut doc,
        Cmd::ConvertMeasurementToConstraint {
            annotation_id: "readout".to_owned(),
            constraint_id: "converted".to_owned(),
        },
        "existing",
    );
    assert_eq!(doc.measurement_annotations(), &[measure]);
    doc.undo().unwrap();
    baseline.undo().unwrap();
    assert_eq!(doc, baseline);
    for _ in 0..2 {
        doc.redo().unwrap();
        baseline.redo().unwrap();
        assert_eq!(doc, baseline);
    }
}

#[test]
fn separate_quantities_can_have_independent_dimensions_with_equal_values() {
    let mut doc = edge_fixture(false);
    add(
        &mut doc,
        Cmd::AddConstraint(length("a-length", "a", V::FixedMm(10.))),
    );
    add(
        &mut doc,
        Cmd::AddConstraint(constraint(
            "b-distance",
            K::Distance,
            ends("b", false),
            Some(V::FixedMm(10.)),
        )),
    );
    add(
        &mut doc,
        Cmd::AddConstraint(constraint(
            "a-horizontal-span",
            K::HorizontalDistance,
            ends("a", false),
            Some(V::FixedMm(10.)),
        )),
    );
    assert_eq!(doc.constraints().len(), 3);
}

#[test]
fn existing_zero_dimension_round_trips_but_cannot_be_reassigned() {
    let mut doc = document("legacy-zero");
    for (id, y) in [("a", 0.), ("b", 10.)] {
        add(&mut doc, Cmd::AddEntity(point_entity(id, point(0., y))));
    }
    let legacy = constraint(
        "legacy",
        K::HorizontalDistance,
        vec![entity_target("a"), entity_target("b")],
        Some(V::FixedMm(0.)),
    );
    let mut json = serde_json::to_value(&doc).unwrap();
    json["constraints"] = serde_json::json!([legacy]);
    let mut loaded = ProjectDocument::from_json_str(&json.to_string()).unwrap();
    assert_eq!(loaded.constraints()[0].value, Some(V::FixedMm(0.)));
    add(
        &mut loaded,
        Cmd::AddEntity(point_entity("c", point(5., 5.))),
    );
    let saved = loaded.to_json_pretty_string().unwrap();
    assert_eq!(
        ProjectDocument::from_json_str(&saved)
            .unwrap()
            .constraints()[0]
            .value,
        Some(V::FixedMm(0.))
    );
    assert!(matches!(
        loaded.apply_command(Cmd::SetConstraintValue {
            constraint_id: "legacy".into(),
            value: V::FixedMm(0.),
        }),
        Err(CommandError::InvalidValue { .. })
    ));
}

mod support;

use kawacad_core::command::{CommandError, ConstraintCommandErrorCode, DocumentCommand as Cmd};
use kawacad_core::constraints::{
    ConstraintKind as K, ConstraintTarget, ConstraintValue as V, ControlPointKind as CP,
};
use kawacad_core::document::{ProjectDocument, SideChangeKind};
use kawacad_core::geometry::EntityKind;
use support::*;

fn add(doc: &mut ProjectDocument, cmd: Cmd) {
    doc.apply_command(cmd).unwrap();
}

fn rule(
    doc: &mut ProjectDocument,
    id: &str,
    kind: K,
    targets: Vec<ConstraintTarget>,
    mm: Option<f64>,
) {
    add(
        doc,
        Cmd::AddConstraint(constraint(id, kind, targets, mm.map(V::FixedMm))),
    );
}

fn set(id: &str, mm: f64) -> Cmd {
    Cmd::SetConstraintValue {
        constraint_id: id.into(),
        value: V::FixedMm(mm),
    }
}

fn side_fixture(reverse: bool, with_proof: bool) -> ProjectDocument {
    let mut doc = document("dimension-side");
    let (a, b) = (point(0., -10.), point(0., 10.));
    add(
        &mut doc,
        Cmd::AddEntity(line_entity(
            "reference",
            if reverse { b } else { a },
            if reverse { a } else { b },
        )),
    );
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("point", point(1., 0.))),
    );
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("anchor", point(-2., 0.))),
    );
    for (id, target) in [
        ("fixed-start", point_target("reference", CP::Start)),
        ("fixed-end", point_target("reference", CP::End)),
        ("fixed-anchor", entity_target("anchor")),
    ] {
        rule(&mut doc, id, K::Fixed, vec![target], None);
    }
    if with_proof {
        rule(
            &mut doc,
            "reach",
            K::Distance,
            vec![entity_target("point"), entity_target("anchor")],
            Some(3.),
        );
    }
    let mut targets = vec![entity_target("point"), entity_target("reference")];
    if reverse {
        targets.reverse();
    }
    rule(&mut doc, "offset", K::PointLineDistance, targets, Some(1.));
    doc
}

#[test]
fn shortest_length_change_keeps_the_free_segments_midpoint() {
    let mut doc = document("midpoint-of-edited-line");
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(0., 0.), point(10., 0.))),
    );
    rule(
        &mut doc,
        "length",
        K::SegmentLength,
        vec![entity_target("edge")],
        Some(10.),
    );
    let preview = doc.preview_command(set("length", 20.)).unwrap();
    add(&mut doc, set("length", 20.));
    assert_eq!(doc, preview);
    let EntityKind::LineSegment(line) = doc.entity("edge").unwrap().kind else {
        panic!("line")
    };
    assert_approx_eq(line.start.x_mm, -5.);
    assert_approx_eq(line.end.x_mm, 15.);
}

#[test]
fn certified_side_change_needs_confirmation_and_commits_exact_preview() {
    for reverse in [false, true] {
        let mut doc = side_fixture(reverse, true);
        let before = doc.clone();
        let edit = set("offset", 5.);
        assert_eq!(
            doc.apply_command(edit.clone()),
            Err(CommandError::DimensionSideChangeRequiresConfirmation)
        );
        assert_eq!(doc, before);
        let canceled = doc.prepare_command(edit.clone()).unwrap();
        assert!(!canceled.side_changes().is_empty());
        drop(canceled);
        assert_eq!(doc, before);
        let preview = doc.prepare_command(edit).unwrap();
        assert_eq!(preview.side_changes().len(), 1);
        let change = &preview.side_changes()[0];
        assert_eq!(change.kind, SideChangeKind::PointLineDistance);
        assert_approx_eq(change.before.x_mm, 1.);
        assert_approx_eq(change.after.x_mm, -5.);
        let expected = preview.document().clone();
        doc.commit_preview(preview).unwrap();
        assert_eq!(doc, expected);
        doc.undo().unwrap();
        assert_eq!(doc, before);
        doc.redo().unwrap();
        assert_eq!(doc, expected);
    }
}

#[test]
fn valid_current_side_beats_an_unconfirmed_flip() {
    for reverse in [false, true] {
        let doc = side_fixture(reverse, false);
        let preview = doc.prepare_command(set("offset", 5.)).unwrap();
        assert!(preview.side_changes().is_empty());
        let EntityKind::Point(p) = preview.document().entity("point").unwrap().kind else {
            panic!("point")
        };
        assert_approx_eq(p.x_mm, 5.);
    }
}

#[test]
fn approval_cannot_overwrite_an_intervening_edit() {
    let mut doc = side_fixture(false, true);
    let preview = doc.prepare_command(set("offset", 5.)).unwrap();
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("another-point", point(100., 0.))),
    );
    let edited = doc.clone();
    assert!(doc.commit_preview(preview).is_err());
    assert_eq!(doc, edited);
}

#[test]
fn side_is_measured_against_the_reference_at_each_state() {
    let mut doc = document("moving-reference");
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(1., -5.), point(1., 5.))),
    );
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("point", point(0., 0.))),
    );
    rule(
        &mut doc,
        "fixed-point",
        K::Fixed,
        vec![entity_target("point")],
        None,
    );
    rule(
        &mut doc,
        "vertical",
        K::Vertical,
        vec![entity_target("edge")],
        None,
    );
    rule(
        &mut doc,
        "offset",
        K::PointLineDistance,
        vec![entity_target("point"), entity_target("edge")],
        Some(1.),
    );
    let preview = doc.prepare_command(set("offset", 5.)).unwrap();
    assert!(preview.side_changes().is_empty());
    let EntityKind::LineSegment(edge) = preview.document().entity("edge").unwrap().kind else {
        panic!("expected line");
    };
    assert_approx_eq(edge.start.x_mm, 5.);
    assert_approx_eq(edge.end.x_mm, 5.);
    assert_eq!(doc.entity("point"), preview.document().entity("point"));
}

#[test]
fn a_flip_without_a_proof_does_not_change_geometry_or_history() {
    let mut doc = document("unproven-side");
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(0., -10.), point(0., 10.))),
    );
    for (id, x) in [("point", 1.), ("anchor", -2.), ("fixed", -2.)] {
        add(&mut doc, Cmd::AddEntity(point_entity(id, point(x, 0.))));
    }
    for (id, target) in [
        ("fixed-start", point_target("edge", CP::Start)),
        ("fixed-end", point_target("edge", CP::End)),
        ("fixed-anchor", entity_target("fixed")),
    ] {
        rule(&mut doc, id, K::Fixed, vec![target], None);
    }
    rule(
        &mut doc,
        "alias",
        K::Coincident,
        vec![entity_target("anchor"), entity_target("fixed")],
        None,
    );
    rule(
        &mut doc,
        "reach",
        K::Distance,
        vec![entity_target("point"), entity_target("anchor")],
        Some(3.),
    );
    rule(
        &mut doc,
        "offset",
        K::PointLineDistance,
        vec![entity_target("point"), entity_target("edge")],
        Some(1.),
    );
    let mut expected = doc.clone();
    assert_eq!(
        doc.apply_command(set("offset", 5.)),
        Err(CommandError::UnresolvedDimension)
    );
    assert_eq!(doc, expected);
    doc.undo().unwrap();
    expected.undo().unwrap();
    assert_eq!(doc, expected);
    doc.redo().unwrap();
    expected.redo().unwrap();
    assert_eq!(doc, expected);
}

#[test]
fn both_sides_outside_a_fixed_radius_prove_a_conflict() {
    let mut doc = side_fixture(false, true);
    let before = doc.clone();
    assert!(matches!(doc.apply_command(set("offset", 7.)),
        Err(CommandError::Constraint(error)) if error.code == ConstraintCommandErrorCode::Conflicting));
    assert_eq!(doc, before);
}

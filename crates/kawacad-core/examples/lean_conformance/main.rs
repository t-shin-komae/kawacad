// Records observations from the public Core API for the Lean checker.
mod driving_dimensions;
mod observation;

#[path = "../../tests/support.rs"]
mod support;

use kawacad_core::command::{DocumentCommand as Cmd, SelectionReference, StitchGuideGroup};
use kawacad_core::constraints::{ConstraintKind as K, ConstraintValue as V, ControlPointKind};
use kawacad_core::derived::{DerivedElement, Fillet, OffsetCurve, OffsetDirection};
use kawacad_core::document::{DerivedElementPreflightKind, ProjectDocument};
use kawacad_core::free_text::FreeText;
use kawacad_core::geometry::{Ellipse, Entity, EntityKind, Point2};
use kawacad_core::measurement::MeasurementAnnotationKind;
use kawacad_core::stitch_start_points::{
    StitchEndpointDistance, StitchLineEndpoint, StitchStartPoint,
};
use observation::{add, observe, observe_edit, observe_with_options, Observation};
use support::*;

fn rule(id: &str, kind: K, ids: &[&str], value: Option<V>) -> Cmd {
    Cmd::AddConstraint(constraint(
        id,
        kind,
        ids.iter().copied().map(entity_target).collect(),
        value,
    ))
}

fn param() -> Option<V> {
    Some(V::Parameter("p".into()))
}

fn add_param(doc: &mut ProjectDocument, value: f64) {
    add(doc, Cmd::AddParameter(parameter("p", "size", value)));
}

fn set(value_mm: f64) -> Cmd {
    Cmd::SetParameterValue {
        parameter_id: "p".into(),
        value_mm,
    }
}

fn zero_dimension(id: &'static str) -> Observation {
    let mut doc = document(id);
    for (name, x) in [
        ("a", 0.),
        ("b", if id == "zero-convert" { 0. } else { 10. }),
    ] {
        add(&mut doc, Cmd::AddEntity(point_entity(name, point(x, 0.))));
    }
    let targets = vec![entity_target("a"), entity_target("b")];
    add_param(&mut doc, if id == "zero-bind" { 0. } else { 10. });
    let rule = || rule("length", K::Distance, &["a", "b"], param());
    if matches!(
        id,
        "zero-update" | "zero-set-parameter" | "zero-update-parameter" | "zero-delete-parameter"
    ) {
        add(&mut doc, rule());
    }
    if id == "zero-bind" {
        add(
            &mut doc,
            self::rule("length", K::Distance, &["a", "b"], Some(V::FixedMm(10.))),
        );
    }
    let command = match id {
        "zero-add" => Cmd::AddConstraint(constraint(
            "length",
            K::Distance,
            targets,
            Some(V::FixedMm(0.)),
        )),
        "zero-bind" => Cmd::SetConstraintParameter {
            constraint_id: "length".into(),
            parameter_id: "p".into(),
        },
        "zero-update" => Cmd::SetConstraintValue {
            constraint_id: "length".into(),
            value: V::FixedMm(0.),
        },
        "zero-set-parameter" => set(0.),
        "zero-update-parameter" => Cmd::UpdateParameter(parameter("p", "size", 0.)),
        "zero-delete-parameter" => Cmd::DeleteParameter {
            parameter_id: "p".into(),
            replacement_value_mm: 0.,
        },
        "zero-convert" => {
            add(
                &mut doc,
                Cmd::AddMeasurementAnnotation(measurement_annotation(
                    "zero-readout",
                    MeasurementAnnotationKind::Distance,
                    targets,
                )),
            );
            Cmd::ConvertMeasurementToConstraint {
                annotation_id: "zero-readout".into(),
                constraint_id: "length".into(),
            }
        }
        _ => unreachable!(),
    };
    observe_edit(id, doc, command)
}

fn support_distance(id: &'static str, reversed: bool) -> Observation {
    let mut doc = document(id);
    for e in [
        point_entity("a", point(0., 0.)),
        point_entity("b", point(5., 12.)),
        line_entity("edge", point(0., 12.), point(20., 12.)),
    ] {
        add(&mut doc, Cmd::AddEntity(e));
    }
    add_param(&mut doc, 13.);
    add(&mut doc, rule("fixed", K::Fixed, &["a"], None));
    let mut rules = [
        rule("distance", K::Distance, &["a", "b"], param()),
        rule("on-line", K::PointOnLine, &["b", "edge"], None),
    ];
    if reversed {
        rules.reverse();
    }
    for c in rules {
        add(&mut doc, c);
    }
    observe(id, doc, set(15.), None)
}

fn fixed_circle(id: &'static str, reversed: bool) -> Observation {
    let mut doc = document(id);
    for e in [
        point_entity("a", point(-5., 0.)),
        point_entity("b", point(-15., 0.)),
        circle_entity("circle", point(0., 0.), 5.),
    ] {
        add(&mut doc, Cmd::AddEntity(e));
    }
    add_param(&mut doc, 10.);
    add(&mut doc, rule("fixed", K::Fixed, &["a"], None));
    add(
        &mut doc,
        rule("circle-rule", K::PointOnCircle, &["a", "circle"], None),
    );
    add(
        &mut doc,
        rule(
            "distance",
            K::Distance,
            if reversed { &["b", "a"] } else { &["a", "b"] },
            param(),
        ),
    );
    observe(id, doc, set(20.), None)
}

fn two_circles(scenario: &'static str, fixed_centers: bool) -> Observation {
    let mut doc = document(scenario);
    add(&mut doc, Cmd::AddEntity(point_entity("b", point(0., 0.))));
    add_param(&mut doc, 4.);
    for (id, x) in [("left", -4.), ("right", 4.)] {
        add(
            &mut doc,
            Cmd::AddEntity(circle_entity(id, point(x, 0.), 4.)),
        );
        if fixed_centers {
            add(
                &mut doc,
                Cmd::AddConstraint(constraint(
                    &format!("fixed-{id}"),
                    K::Fixed,
                    vec![point_target(id, ControlPointKind::Center)],
                    None,
                )),
            );
        }
        add(
            &mut doc,
            rule(&format!("radius-{id}"), K::Radius, &[id], param()),
        );
        add(
            &mut doc,
            rule(&format!("on-{id}"), K::PointOnCircle, &["b", id], None),
        );
    }
    observe(scenario, doc, set(5.), None)
}

fn two_distances(id: &'static str, value: f64) -> Observation {
    let mut doc = document(id);
    for (id, p) in [
        ("a", point(0., 0.)),
        ("c", point(0., 8.)),
        ("b", point(3., 4.)),
    ] {
        add(&mut doc, Cmd::AddEntity(point_entity(id, p)));
    }
    add_param(&mut doc, 5.);
    add(&mut doc, rule("fixed-a", K::Fixed, &["a"], None));
    add(&mut doc, rule("fixed-c", K::Fixed, &["c"], None));
    add(&mut doc, rule("dist-a", K::Distance, &["a", "b"], param()));
    add(
        &mut doc,
        rule("dist-c", K::Distance, &["c", "b"], Some(V::FixedMm(5.))),
    );
    observe(id, doc, set(value), None)
}

fn unproven_side_change() -> Observation {
    let id = "unproven-side-change";
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(0., -10.), point(0., 10.))),
    );
    for (id, x) in [("point", 1.), ("anchor", -2.), ("fixed", -2.)] {
        add(&mut doc, Cmd::AddEntity(point_entity(id, point(x, 0.))));
    }
    for (id, target) in [
        ("fixed-start", point_target("edge", ControlPointKind::Start)),
        ("fixed-end", point_target("edge", ControlPointKind::End)),
        ("fixed-anchor", entity_target("fixed")),
    ] {
        add(
            &mut doc,
            Cmd::AddConstraint(constraint(id, K::Fixed, vec![target], None)),
        );
    }
    add(
        &mut doc,
        rule("alias", K::Coincident, &["anchor", "fixed"], None),
    );
    add(
        &mut doc,
        rule(
            "reach",
            K::Distance,
            &["point", "anchor"],
            Some(V::FixedMm(3.)),
        ),
    );
    add_param(&mut doc, 1.);
    add(
        &mut doc,
        rule("offset", K::PointLineDistance, &["point", "edge"], param()),
    );
    observe(id, doc, set(5.), None)
}

fn fixed_end(id: &'static str, cmd: Cmd) -> Observation {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(0., 0.), point(10., 0.))),
    );
    add_param(&mut doc, 10.);
    add(
        &mut doc,
        Cmd::AddConstraint(constraint(
            "fixed",
            K::Fixed,
            vec![point_target("edge", ControlPointKind::End)],
            None,
        )),
    );
    add(
        &mut doc,
        rule("length", K::SegmentLength, &["edge"], param()),
    );
    observe(id, doc, cmd, None)
}

fn offset(ids: Vec<String>, distance: f64) -> Cmd {
    Cmd::AddDerivedElement(DerivedElement::offset_curve(
        "offset",
        None,
        OffsetCurve {
            source_entity_ids: ids,
            source_resolved_entity_ids: vec![],
            distance: V::FixedMm(distance),
            direction: OffsetDirection::Inward,
        },
    ))
}

fn circle_offset_with_marker(id: &str) -> ProjectDocument {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(circle_entity("base", point(0., 0.), 5.)),
    );
    add(&mut doc, offset(vec!["base".into()], 3.));
    add(
        &mut doc,
        Cmd::AddStitchStartPoint(StitchStartPoint::new("marker", "offset", None, 0.5)),
    );
    doc
}

fn lost_offset(id: &'static str, cmd: Cmd) -> Observation {
    let mut doc = circle_offset_with_marker(id);
    add_param(&mut doc, 5.);
    add(&mut doc, rule("radius", K::Radius, &["base"], param()));
    observe(id, doc, cmd, None)
}

fn coincidences(id: &'static str, closed: bool, fixed: bool) -> Observation {
    let mut doc = document(id);
    for id in ["a", "b", "c", "d"] {
        add(&mut doc, Cmd::AddEntity(point_entity(id, point(0., 0.))));
    }
    if fixed {
        add(&mut doc, rule("fixed", K::Fixed, &["a"], None));
    }
    add(&mut doc, rule("ab", K::Coincident, &["a", "b"], None));
    add(&mut doc, rule("bc", K::Coincident, &["b", "c"], None));
    if closed {
        add(&mut doc, rule("cd", K::Coincident, &["c", "d"], None));
        observe(id, doc, rule("da", K::Coincident, &["d", "a"], None), None)
    } else {
        observe(id, doc, rule("cd", K::Coincident, &["c", "d"], None), None)
    }
}

fn closed_path(doc: &mut ProjectDocument, points: &[(f64, f64)]) -> Vec<String> {
    points
        .iter()
        .enumerate()
        .map(|(i, &(x, y))| {
            let (end_x, end_y) = points[(i + 1) % points.len()];
            let id = format!("edge-{i}");
            add(
                doc,
                Cmd::AddEntity(line_entity(&id, point(x, y), point(end_x, end_y))),
            );
            id
        })
        .collect()
}

fn square_offset(id: &'static str, width: f64, distance: f64, update: bool) -> Observation {
    let mut doc = document(id);
    let ids = closed_path(
        &mut doc,
        &[(0., 0.), (width, 0.), (width, width), (0., width)],
    );
    let cmd = if update {
        add(&mut doc, offset(ids, 2.));
        Cmd::SetDerivedDistance {
            derived_element_id: "offset".into(),
            value: V::FixedMm(distance),
        }
    } else {
        offset(ids, distance)
    };
    observe(id, doc, cmd, None)
}

fn closed_fillet(
    id: &'static str,
    outline: &[(f64, f64)],
    radius: f64,
    check_reload: bool,
) -> Observation {
    let mut doc = document(id);
    let ids = closed_path(&mut doc, outline);
    let preflight =
        doc.preflight_derived_element(DerivedElementPreflightKind::Fillet, None, ids.clone(), None);
    let ids = preflight
        .as_ref()
        .map_or(ids, |result| result.source_entity_ids.clone());
    observe_with_options(
        id,
        doc,
        Cmd::AddDerivedElement(DerivedElement::fillet(
            "fillet",
            None,
            Fillet {
                source_entity_ids: ids,
                radius: V::FixedMm(radius),
                closed: true,
            },
        )),
        Some(preflight.is_ok()),
        check_reload,
    )
}

fn sweep(id: &'static str, degrees: f64) -> Observation {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(arc_entity("arc", point(0., 0.), 10., 0., 1.)),
    );
    add(
        &mut doc,
        rule("long", K::Angle, &["arc"], Some(V::FixedDegrees(270.))),
    );
    observe(
        id,
        doc,
        rule("second", K::Angle, &["arc"], Some(V::FixedDegrees(degrees))),
        None,
    )
}

fn stitch(id: &'static str, clockwise: bool, click: Point2, max_distance_mm: f64) -> Observation {
    let mut doc = document(id);
    let sweep = if clockwise {
        -std::f64::consts::FRAC_PI_2
    } else {
        std::f64::consts::FRAC_PI_2
    };
    add(
        &mut doc,
        Cmd::AddEntity(arc_entity("arc", point(0., 0.), 10., 0., sweep)),
    );
    observe(
        id,
        doc,
        Cmd::PlaceStitchStartPoint {
            id: "marker".into(),
            position: click,
            candidate_target_ids: vec!["arc".into()],
            max_distance_mm,
        },
        None,
    )
}

fn fixed_stitch_distance(id: &'static str, left: f64) -> Observation {
    let mut doc = document(id);
    let line = |x| line_entity("seam", point(20., 0.), point(x, 0.));
    add(&mut doc, Cmd::AddEntity(line(0.)));
    let mut marker = StitchStartPoint::new("marker", "seam", None, 0.9);
    marker.endpoint_distance = Some(StitchEndpointDistance {
        endpoint: StitchLineEndpoint::End,
        distance_mm: 2.,
    });
    add(&mut doc, Cmd::AddStitchStartPoint(marker));
    observe(id, doc, Cmd::UpdateEntity(line(left)), None)
}

fn with_line_offset(doc: &mut ProjectDocument, id: &str, source: &str) {
    add(
        doc,
        Cmd::AddDerivedElement(DerivedElement::offset_curve(
            id,
            None,
            OffsetCurve {
                source_entity_ids: vec![source.into()],
                source_resolved_entity_ids: vec![],
                distance: V::FixedMm(2.),
                direction: OffsetDirection::Left,
            },
        )),
    );
}

fn edit_line(end: f64) -> Entity {
    line_entity("entity:edge", point(0., 0.), point(end, 0.))
        .on_layer("layer:cut-line")
        .with_style("style:outer-cut-line")
}

fn reference_fixture(id: &str, length_constraint: bool) -> ProjectDocument {
    let mut doc = document(id);
    add(&mut doc, Cmd::AddEntity(edit_line(10.)));
    with_line_offset(&mut doc, "derived:offset", "entity:edge");
    let (kind, value) = if length_constraint {
        (K::SegmentLength, Some(V::FixedMm(10.)))
    } else {
        (K::Horizontal, None)
    };
    add(
        &mut doc,
        rule("constraint:edge", kind, &["entity:edge"], value),
    );
    add(
        &mut doc,
        Cmd::AddMeasurementAnnotation(measurement_annotation(
            "measurement:edge",
            MeasurementAnnotationKind::SegmentLength,
            vec![entity_target("entity:edge")],
        )),
    );
    doc
}

fn selection() -> SelectionReference {
    SelectionReference {
        entity_ids: vec!["entity:edge".into()],
        ..SelectionReference::default()
    }
}

fn duplicate() -> Cmd {
    Cmd::DuplicateSelection {
        selection: selection(),
        id_namespace: "test".into(),
        delta: point(5., 5.),
    }
}

fn paste(id: &'static str, collide: bool) -> Observation {
    let mut doc = document(id);
    let exported = reference_fixture(id, true)
        .export_selection(selection())
        .unwrap();
    let command = Cmd::PasteSelection {
        clipboard_json: exported.clipboard_json,
        id_namespace: "test".into(),
        delta: point(5., 5.),
    };
    if collide {
        add(&mut doc, command.clone());
    }
    observe_edit(id, doc, command)
}

fn delete_references(id: &'static str, nested: bool) -> Observation {
    let mut doc = reference_fixture(id, true);
    if nested {
        with_line_offset(&mut doc, "derived:nested", "derived:offset");
        add(
            &mut doc,
            Cmd::AddStitchStartPoint(StitchStartPoint::new("marker", "derived:nested", None, 0.5)),
        );
    }
    observe_edit(id, doc, Cmd::DeleteEntity("entity:edge".into()))
}

fn line_edit(id: &'static str, end: f64, constrained: bool) -> Observation {
    let mut doc = reference_fixture(id, constrained);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity(
            "entity:boundary",
            point(end, -5.),
            point(end, 5.),
        )),
    );
    observe_edit(id, doc, Cmd::UpdateEntity(edit_line(end)))
}

fn driven_vertical(id: &'static str, previous: f64) -> Observation {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(0., 0.), point(0., previous))),
    );
    add_param(&mut doc, 10.);
    add(
        &mut doc,
        Cmd::AddConstraint(constraint(
            "fixed",
            K::Fixed,
            vec![point_target("edge", ControlPointKind::Start)],
            None,
        )),
    );
    add(&mut doc, rule("vertical", K::Vertical, &["edge"], None));
    add(
        &mut doc,
        rule("length", K::SegmentLength, &["edge"], param()),
    );
    observe_edit(id, doc, set(20.))
}

fn fixed_control(doc: &mut ProjectDocument, id: &str, target: &str, control: ControlPointKind) {
    add(
        doc,
        Cmd::AddConstraint(constraint(
            id,
            K::Fixed,
            vec![point_target(target, control)],
            None,
        )),
    );
}

fn related_fixed_end(id: &'static str, kind: K) -> Observation {
    let mut doc = document(id);
    let reference_end = if kind == K::Perpendicular {
        point(10., 10.)
    } else {
        point(20., 0.)
    };
    for (name, start, end) in [
        ("edge", point(0., 0.), point(10., 0.)),
        ("reference", point(10., 0.), reference_end),
    ] {
        add(&mut doc, Cmd::AddEntity(line_entity(name, start, end)));
        fixed_control(
            &mut doc,
            &format!("{name}-end"),
            name,
            ControlPointKind::End,
        );
    }
    fixed_control(
        &mut doc,
        "reference-start",
        "reference",
        ControlPointKind::Start,
    );
    let angle = (kind == K::Angle).then_some(V::FixedDegrees(180.));
    add(
        &mut doc,
        rule("relation", kind, &["edge", "reference"], angle),
    );
    add_param(&mut doc, 10.);
    add(
        &mut doc,
        rule("length", K::SegmentLength, &["edge"], param()),
    );
    observe(id, doc, set(20.), None)
}

fn point_with_support(id: &'static str, kind: K, reversed: bool) -> Observation {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("origin", point(0., 0.))),
    );
    add(&mut doc, Cmd::AddEntity(point_entity("p", point(0., 10.))));
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(-10., 10.), point(10., 10.))),
    );
    add(&mut doc, rule("fixed", K::Fixed, &["origin"], None));
    let aux = if kind == K::Midpoint {
        rule("support", kind, &["p", "edge"], None)
    } else {
        rule("support", kind, &["origin", "edge"], Some(V::FixedMm(10.)))
    };
    add(&mut doc, aux);
    add_param(&mut doc, 10.);
    let targets = if reversed {
        ["p", "origin"]
    } else {
        ["origin", "p"]
    };
    add(&mut doc, rule("distance", K::Distance, &targets, param()));
    observe(id, doc, set(20.), None)
}

fn arc_with_fixed_endpoint(
    id: &'static str,
    sweep: Option<f64>,
    center_fixed: bool,
) -> Observation {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(arc_entity(
            "arc",
            point(0., 0.),
            5.,
            0.,
            std::f64::consts::FRAC_PI_2,
        )),
    );
    let (endpoint, ratio, kind, old, new) = if let Some(sweep) = sweep {
        (
            ControlPointKind::End,
            1.,
            K::Angle,
            V::FixedDegrees(90.),
            V::FixedDegrees(sweep),
        )
    } else {
        (
            ControlPointKind::Start,
            0.,
            K::Radius,
            V::FixedMm(5.),
            V::FixedMm(10.),
        )
    };
    fixed_control(&mut doc, "fixed", "arc", endpoint);
    if center_fixed {
        fixed_control(&mut doc, "fixed-center", "arc", ControlPointKind::Center);
    }
    add(
        &mut doc,
        Cmd::AddStitchStartPoint(StitchStartPoint::new("anchor", "arc", None, ratio)),
    );
    add(&mut doc, rule("dimension", kind, &["arc"], Some(old)));
    observe(
        id,
        doc,
        Cmd::SetConstraintValue {
            constraint_id: "dimension".into(),
            value: new,
        },
        None,
    )
}

fn free_circle_center() -> Observation {
    let mut doc = document("movable-circle-center");
    add(
        &mut doc,
        Cmd::AddEntity(circle_entity("circle", point(5., 0.), 5.)),
    );
    for (id, x) in [("left", 0.), ("right", 10.)] {
        add(&mut doc, Cmd::AddEntity(point_entity(id, point(x, 0.))));
        add(
            &mut doc,
            rule(&format!("fixed-{id}"), K::Fixed, &[id], None),
        );
        add(
            &mut doc,
            rule(&format!("on-{id}"), K::PointOnCircle, &[id, "circle"], None),
        );
    }
    add_param(&mut doc, 5.);
    add(&mut doc, rule("radius", K::Radius, &["circle"], param()));
    observe("movable-circle-center", doc, set(13.), None)
}

fn radius_with_two_fixed_arc_ends() -> Observation {
    let id = "radius-with-two-fixed-arc-ends";
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(arc_entity(
            "arc",
            point(0., 0.),
            5.,
            0.,
            std::f64::consts::PI,
        )),
    );
    for (name, endpoint, ratio) in [
        ("start", ControlPointKind::Start, 0.),
        ("end", ControlPointKind::End, 1.),
    ] {
        fixed_control(&mut doc, name, "arc", endpoint);
        add(
            &mut doc,
            Cmd::AddStitchStartPoint(StitchStartPoint::new(name, "arc", None, ratio)),
        );
    }
    add_param(&mut doc, 5.);
    add(&mut doc, rule("radius", K::Radius, &["arc"], param()));
    observe(id, doc, set(13.), None)
}

fn fixed_axis_distances(id: &'static str, kind: K, reverse_order: bool) -> Observation {
    let mut doc = document(id);
    for (name, mm) in [("a", 0.), ("b", 10.), ("c", 20.)] {
        let position = if kind == K::HorizontalDistance {
            point(mm, 0.)
        } else {
            point(0., mm)
        };
        add(&mut doc, Cmd::AddEntity(point_entity(name, position)));
    }
    let mut rules = vec![
        rule("fix-a", K::Fixed, &["a"], None),
        rule("fix-b", K::Fixed, &["b"], None),
        rule("ab", kind, &["a", "b"], Some(V::FixedMm(10.))),
        rule("bc", kind, &["b", "c"], Some(V::FixedMm(10.))),
        rule("ac", kind, &["a", "c"], Some(V::FixedMm(20.))),
    ];
    if reverse_order {
        rules.reverse();
    }
    observe(id, doc, Cmd::Compound(rules), None)
}

fn touching_mixed_offset() -> Observation {
    let id = "touching-mixed-offset";
    let mut doc = document(id);
    let vertices = [
        (0., 0.),
        (8., 0.),
        (8., 4.),
        (20., 4.),
        (20., 0.),
        (26., 0.),
        (28., 2.),
        (28., 10.),
        (20., 10.),
        (20., 6.),
        (8., 6.),
        (8., 10.),
        (0., 10.),
    ];
    let mut ids = Vec::new();
    for (index, (&a, &b)) in vertices
        .iter()
        .zip(vertices.iter().cycle().skip(1))
        .enumerate()
    {
        let name = format!("edge-{index}");
        let entity = if index == 5 {
            arc_entity(
                &name,
                point(26., 2.),
                2.,
                -std::f64::consts::FRAC_PI_2,
                std::f64::consts::FRAC_PI_2,
            )
        } else {
            line_entity(&name, point(a.0, a.1), point(b.0, b.1))
        };
        add(&mut doc, Cmd::AddEntity(entity));
        ids.push(name);
    }
    observe(id, doc, offset(ids, 1.), None)
}

fn clipboard_namespace_prefix() -> Observation {
    let id = "clipboard-namespace-prefix";
    let mut source = document(id);
    for (id, x) in [("selected", 3.), ("entity:copy-test:unselected", 100.)] {
        add(&mut source, Cmd::AddEntity(point_entity(id, point(x, 2.))));
    }
    let exported = source
        .export_selection(SelectionReference {
            entity_ids: vec!["selected".into()],
            ..SelectionReference::default()
        })
        .unwrap();
    observe_edit(
        id,
        document(id),
        Cmd::PasteSelection {
            clipboard_json: exported.clipboard_json,
            id_namespace: "test".into(),
            delta: point(5., 5.),
        },
    )
}

fn sharply_curved_bezier(id: &'static str, distance: f64) -> Observation {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(Entity::new(
            "base",
            EntityKind::CubicBezier(kawacad_core::geometry::CubicBezier {
                start: point(0., 0.),
                start_handle: point(2., 1.),
                end_handle: point(19., 18.),
                end: point(20., -5.),
            }),
        )),
    );
    observe(
        id,
        doc,
        Cmd::AddDerivedElement(DerivedElement::offset_curve(
            "offset",
            None,
            OffsetCurve {
                source_entity_ids: vec!["base".into()],
                source_resolved_entity_ids: vec![],
                distance: V::FixedMm(distance),
                direction: OffsetDirection::Left,
            },
        )),
        None,
    )
}

fn equal_length_cycle() -> Observation {
    let id = "equal-length-cycle";
    let mut doc = document(id);
    for (index, name) in ["a", "b", "c"].into_iter().enumerate() {
        let y = index as f64 * 5.;
        add(
            &mut doc,
            Cmd::AddEntity(line_entity(name, point(0., y), point(5., y))),
        );
    }
    add(
        &mut doc,
        rule("ab", K::EqualSegmentLength, &["a", "b"], None),
    );
    add(
        &mut doc,
        rule("bc", K::EqualSegmentLength, &["b", "c"], None),
    );
    observe(
        id,
        doc,
        rule("ca", K::EqualSegmentLength, &["c", "a"], None),
        None,
    )
}

fn fixed_axis_symmetry() -> Observation {
    let id = "symmetric-fixed-second";
    let mut doc = document(id);
    for entity in [
        point_entity("free", point(2., 1.)),
        point_entity("fixed", point(-5., 3.)),
        center_line_entity("axis", point(0., -10.), point(0., 10.)),
    ] {
        add(&mut doc, Cmd::AddEntity(entity));
    }
    add(&mut doc, rule("anchor", K::Fixed, &["fixed"], None));
    for (id, endpoint) in [
        ("start", ControlPointKind::Start),
        ("end", ControlPointKind::End),
    ] {
        add(
            &mut doc,
            Cmd::AddConstraint(constraint(
                id,
                K::Fixed,
                vec![point_target("axis", endpoint)],
                None,
            )),
        );
    }
    observe(
        id,
        doc,
        rule("symmetry", K::Symmetric, &["free", "fixed", "axis"], None),
        None,
    )
}

fn distance_to_second_fixed_line() -> Observation {
    let id = "line-distance-fixed-second";
    let mut doc = document(id);
    for (name, y) in [("free", 0.), ("fixed", 10.)] {
        add(
            &mut doc,
            Cmd::AddEntity(line_entity(name, point(0., y), point(10., y))),
        );
    }
    for (id, endpoint) in [
        ("start", ControlPointKind::Start),
        ("end", ControlPointKind::End),
    ] {
        add(
            &mut doc,
            Cmd::AddConstraint(constraint(
                id,
                K::Fixed,
                vec![point_target("fixed", endpoint)],
                None,
            )),
        );
    }
    add(
        &mut doc,
        rule(
            "distance",
            K::LineLineDistance,
            &["free", "fixed"],
            Some(V::FixedMm(10.)),
        ),
    );
    observe(
        id,
        doc,
        Cmd::SetConstraintValue {
            constraint_id: "distance".into(),
            value: V::FixedMm(15.),
        },
        None,
    )
}

fn tangent_to_fixed_arc() -> Observation {
    let id = "tangent-to-fixed-arc";
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(arc_entity(
            "arc",
            point(0., 0.),
            5.,
            0.,
            std::f64::consts::FRAC_PI_2,
        )),
    );
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("line", point(0., -5.), point(5., 0.))),
    );
    for (id, endpoint) in [
        ("center", ControlPointKind::Center),
        ("start", ControlPointKind::Start),
        ("end", ControlPointKind::End),
    ] {
        add(
            &mut doc,
            Cmd::AddConstraint(constraint(
                id,
                K::Fixed,
                vec![point_target("arc", endpoint)],
                None,
            )),
        );
    }
    let junction = vec![
        point_target("arc", ControlPointKind::Start),
        point_target("line", ControlPointKind::End),
    ];
    add(
        &mut doc,
        Cmd::AddConstraint(constraint("joined", K::Coincident, junction.clone(), None)),
    );
    observe(
        id,
        doc,
        Cmd::AddConstraint(constraint("tangent", K::Tangent, junction, None)),
        None,
    )
}

fn curved_notch(
    id: &'static str,
    notches: &[(f64, f64)],
    width: f64,
    distance: f64,
) -> Observation {
    let mut doc = document(id);
    let mut ids = Vec::new();
    let append = |doc: &mut ProjectDocument, ids: &mut Vec<String>, start: Point2, end: Point2| {
        let id = format!("line-{}", ids.len());
        add(doc, Cmd::AddEntity(line_entity(&id, start, end)));
        ids.push(id);
    };
    append(&mut doc, &mut ids, point(0., 0.), point(width, 0.));
    append(&mut doc, &mut ids, point(width, 0.), point(width, 10.));
    let mut start = point(width, 10.);
    for &(x, radius) in notches {
        append(&mut doc, &mut ids, start, point(x + radius, 10.));
        let id = format!("arc-{}", ids.len());
        add(
            &mut doc,
            Cmd::AddEntity(arc_entity(
                &id,
                point(x, 10.),
                radius,
                0.,
                -std::f64::consts::PI,
            )),
        );
        ids.push(id);
        start = point(x - radius, 10.);
    }
    append(&mut doc, &mut ids, start, point(0., 10.));
    append(&mut doc, &mut ids, point(0., 10.), point(0., 0.));
    add(&mut doc, offset(ids, 0.5));
    observe(
        id,
        doc,
        Cmd::SetDerivedDistance {
            derived_element_id: "offset".into(),
            value: V::FixedMm(distance),
        },
        None,
    )
}

fn offset_with_marker_on_a_disappearing_join() -> Observation {
    let id = "offset-join-marker-cannot-switch-to-arc";
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("base", point(-5., 0.), point(5., 0.))),
    );
    add(
        &mut doc,
        Cmd::AddEntity(arc_entity(
            "arc",
            point(0., 0.),
            5.,
            0.,
            std::f64::consts::PI,
        )),
    );
    add(
        &mut doc,
        Cmd::AddDerivedElement(DerivedElement::offset_curve(
            "offset",
            None,
            OffsetCurve {
                source_entity_ids: vec!["base".into(), "arc".into()],
                source_resolved_entity_ids: vec![],
                distance: V::FixedMm(1.),
                direction: OffsetDirection::Outward,
            },
        )),
    );
    add(
        &mut doc,
        Cmd::AddStitchStartPoint(StitchStartPoint::new("marker", "offset", Some(1), 0.5)),
    );
    observe(
        id,
        doc,
        Cmd::SetDerivedDirection {
            derived_element_id: "offset".into(),
            direction: OffsetDirection::Inward,
        },
        None,
    )
}

fn axis_distance_cycles(id: &'static str, kind: K) -> Observation {
    let mut doc = document(id);
    let ids = ["a", "b", "c", "d", "e"];
    for (i, name) in ids.iter().enumerate() {
        let position = 10. * i as f64;
        let p = if kind == K::HorizontalDistance {
            point(position, 0.)
        } else {
            point(0., position)
        };
        add(&mut doc, Cmd::AddEntity(point_entity(name, p)));
    }
    for (i, a) in ids.iter().enumerate() {
        for (j, b) in ids.iter().enumerate().skip(i + 1) {
            if (i, j) != (3, 4) {
                add(
                    &mut doc,
                    rule(
                        &format!("{a}-{b}"),
                        kind,
                        &[a, b],
                        Some(V::FixedMm(10. * (j - i) as f64)),
                    ),
                );
            }
        }
    }
    observe(
        id,
        doc,
        rule("d-e", kind, &["d", "e"], Some(V::FixedMm(10.))),
        None,
    )
}

fn notched_offset(id: &'static str, update: bool) -> Observation {
    let mut doc = document(id);
    let ids = closed_path(
        &mut doc,
        &[
            (0., 0.),
            (10., 0.),
            (10., 10.),
            (6., 10.),
            (6., 2.),
            (4., 2.),
            (4., 10.),
            (0., 10.),
        ],
    );
    let cmd = if update {
        add(&mut doc, offset(ids, 0.5));
        Cmd::SetDerivedDistance {
            derived_element_id: "offset".into(),
            value: V::FixedMm(1.1),
        }
    } else {
        offset(ids, 1.1)
    };
    observe(id, doc, cmd, None)
}

fn open_fillet(id: &'static str, collinear: bool) -> Observation {
    let mut doc = document(id);
    let a = point(0., 0.);
    let b = point(10., 0.);
    let c = if collinear {
        point(20., 0.)
    } else {
        point(10., 10.)
    };
    add(&mut doc, Cmd::AddEntity(line_entity("a", a, b)));
    add(&mut doc, Cmd::AddEntity(line_entity("b", b, c)));
    let mut sources = vec!["a".into(), "b".into()];
    if !collinear {
        add(
            &mut doc,
            Cmd::AddEntity(line_entity("c", c, point(20., 10.))),
        );
        sources.push("c".into());
    }
    let preflight = doc.preflight_derived_element(
        DerivedElementPreflightKind::Fillet,
        None,
        sources.clone(),
        None,
    );
    let create = Cmd::AddDerivedElement(DerivedElement::fillet(
        "fillet",
        None,
        Fillet {
            source_entity_ids: sources,
            radius: V::FixedMm(1.),
            closed: false,
        },
    ));
    let cmd = if collinear {
        create
    } else {
        add(&mut doc, create);
        add(
            &mut doc,
            Cmd::AddStitchStartPoint(StitchStartPoint::new("marker", "fillet", Some(4), 0.5)),
        );
        Cmd::SetFilletSources {
            derived_element_id: "fillet".into(),
            source_entity_ids: vec!["a".into(), "b".into()],
            closed: false,
        }
    };
    observe(id, doc, cmd, Some(preflight.is_ok()))
}

fn deleted_dimension(id: &'static str, reuse_id: bool) -> Observation {
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("old", point(0., 0.), point(10., 0.))),
    );
    add(
        &mut doc,
        rule(
            "dimension",
            K::SegmentLength,
            &["old"],
            Some(V::FixedMm(10.)),
        ),
    );
    add(
        &mut doc,
        Cmd::MoveDimensionConstraintAnnotation {
            constraint_id: "dimension".into(),
            delta: point(100., 200.),
            label_only: true,
        },
    );
    let delete = Cmd::DeleteEntity("old".into());
    let cmd = if reuse_id {
        Cmd::Compound(vec![
            delete,
            Cmd::AddEntity(line_entity("new", point(0., 10.), point(10., 10.))),
            rule(
                "dimension",
                K::SegmentLength,
                &["new"],
                Some(V::FixedMm(10.)),
            ),
        ])
    } else {
        delete
    };
    observe(id, doc, cmd, None)
}

fn duplicate_constraint_update() -> Observation {
    let mut doc = document("duplicate-constraint-update");
    for (id, x) in [("a", 0.), ("b", 10.), ("c", 20.)] {
        add(&mut doc, Cmd::AddEntity(point_entity(id, point(x, 0.))));
    }
    for (id, targets) in [("first", ["a", "b"]), ("second", ["b", "c"])] {
        add(
            &mut doc,
            rule(id, K::Distance, &targets, Some(V::FixedMm(10.))),
        );
    }
    observe(
        "duplicate-constraint-update",
        doc,
        Cmd::UpdateConstraint(constraint(
            "second",
            K::Distance,
            vec![entity_target("b"), entity_target("a")],
            Some(V::FixedMm(10.)),
        )),
        None,
    )
}

fn duplicate_segment_dimension(from_measurement: bool) -> Observation {
    let id = if from_measurement {
        "duplicate-segment-dimension-from-measurement"
    } else {
        "duplicate-segment-dimension"
    };
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("edge", point(0., 0.), point(6., 8.))),
    );
    add(
        &mut doc,
        rule("length", K::SegmentLength, &["edge"], Some(V::FixedMm(10.))),
    );
    let endpoints = vec![
        point_target("edge", ControlPointKind::End),
        point_target("edge", ControlPointKind::Start),
    ];
    let command = if from_measurement {
        add(
            &mut doc,
            Cmd::AddMeasurementAnnotation(measurement_annotation(
                "readout",
                MeasurementAnnotationKind::Distance,
                endpoints,
            )),
        );
        Cmd::ConvertMeasurementToConstraint {
            annotation_id: "readout".to_owned(),
            constraint_id: "distance".to_owned(),
        }
    } else {
        add_param(&mut doc, 12.);
        Cmd::AddConstraint(constraint("distance", K::Distance, endpoints, param()))
    };
    observe(id, doc, command, None)
}

fn single_offset(id: &'static str, source: Entity, direction: OffsetDirection) -> Observation {
    let mut doc = document(id);
    let source_entity_ids = vec![source.id.clone()];
    add(&mut doc, Cmd::AddEntity(source));
    observe(
        id,
        doc,
        Cmd::AddDerivedElement(DerivedElement::offset_curve(
            "offset",
            None,
            OffsetCurve {
                source_entity_ids,
                source_resolved_entity_ids: Vec::new(),
                distance: V::FixedMm(2.),
                direction,
            },
        )),
        None,
    )
}

fn offset_almost_straight_bezier() -> Observation {
    let id = "curved-bezier-offset-short-handle";
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(Entity::new(
            "base",
            EntityKind::CubicBezier(kawacad_core::geometry::CubicBezier {
                start: point(0., 0.),
                start_handle: point(0.001, 0.),
                end_handle: point(10., 1.),
                end: point(20., 2.),
            }),
        )),
    );
    observe(
        id,
        doc,
        Cmd::AddDerivedElement(DerivedElement::offset_curve(
            "offset",
            None,
            OffsetCurve {
                source_entity_ids: vec!["base".into()],
                source_resolved_entity_ids: vec![],
                distance: V::FixedMm(1.),
                direction: OffsetDirection::Right,
            },
        )),
        None,
    )
}

fn ellipse_edit(id: &'static str, parameter_axis: Option<K>, cmd: Cmd) -> Observation {
    let mut doc = ProjectDocument::new(id);
    add(
        &mut doc,
        Cmd::AddEntity(Entity::new(
            "ellipse",
            EntityKind::Ellipse(Ellipse {
                center: point(10.0, 20.0),
                first_radius_mm: 30.0,
                second_radius_mm: 15.0,
                angle_rad: std::f64::consts::FRAC_PI_6,
            }),
        )),
    );
    add(
        &mut doc,
        Cmd::AddConstraint(constraint(
            "fixed-center",
            K::Fixed,
            vec![point_target("ellipse", ControlPointKind::Center)],
            None,
        )),
    );
    for (id, kind, initial) in [
        ("first-axis", K::EllipseFirstAxis, 60.),
        ("second-axis", K::EllipseSecondAxis, 30.),
    ] {
        let value = if parameter_axis == Some(kind) {
            add_param(&mut doc, initial);
            param()
        } else {
            Some(V::FixedMm(initial))
        };
        add(&mut doc, rule(id, kind, &["ellipse"], value));
    }
    add(
        &mut doc,
        rule(
            "angle",
            K::EllipseAngle,
            &["ellipse"],
            Some(V::FixedDegrees(30.)),
        ),
    );
    observe(id, doc, cmd, None)
}

fn registration_marks(id: &'static str, anchor: Point2) -> Observation {
    let mut doc = document(id);
    for (id, x, radius) in [
        ("outline", 0., 120.),
        ("hole", 0., 100.),
        ("other", 150., 10.),
    ] {
        add(
            &mut doc,
            Cmd::AddEntity(circle_entity(id, point(x, 0.), radius)),
        );
    }
    for (name, entities) in [
        ("cutout", vec!["outline", "hole"]),
        ("other", vec!["other"]),
    ] {
        add(
            &mut doc,
            Cmd::CreatePart {
                id: format!("part:{name}"),
                name: name.to_owned(),
                origin_mm: None,
                entity_ids: entities.into_iter().map(str::to_owned).collect(),
            },
        );
    }
    observe_with_options(
        id,
        doc,
        Cmd::PlaceRegistrationMarks([
            FreeText::new("mark:other", "A", point(150., 0.), 3.),
            FreeText::new("mark:cutout", "A", anchor, 3.),
        ]),
        None,
        true,
    )
}

fn stitch_guides_follow_line() -> Observation {
    let id = "stitch-guide-translation";
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(line_entity("seam", point(0., 0.), point(10., 0.))),
    );
    add(
        &mut doc,
        Cmd::PlaceStitchGuides(vec![StitchGuideGroup {
            target_id: "seam".into(),
            additional_target_ids: vec![],
            points: vec![
                point_entity("guide-a", point(2., 0.)),
                point_entity("guide-b", point(6., 0.)),
            ],
        }]),
    );
    observe(
        id,
        doc,
        Cmd::UpdateEntity(line_entity("seam", point(5., 3.), point(15., 3.))),
        None,
    )
}

fn stitch_guide_ownership() -> Observation {
    let id = "stitch-guide-ownership";
    let mut doc = document(id);
    for (edge, (a, b)) in [
        ("seam", ((0., 0.), (20., 0.))),
        ("right", ((20., 0.), (20., 10.))),
        ("top", ((20., 10.), (0., 10.))),
        ("left", ((0., 10.), (0., 0.))),
    ] {
        add(
            &mut doc,
            Cmd::AddEntity(line_entity(edge, point(a.0, a.1), point(b.0, b.1))),
        );
    }
    add(
        &mut doc,
        Cmd::CreatePart {
            id: "piece".into(),
            name: "Piece".into(),
            origin_mm: None,
            entity_ids: ["seam", "right", "top", "left"]
                .into_iter()
                .map(str::to_owned)
                .collect(),
        },
    );
    observe(
        id,
        doc,
        Cmd::PlaceStitchGuides(vec![StitchGuideGroup {
            target_id: "seam".into(),
            additional_target_ids: vec![],
            points: vec![
                point_entity("guide-a", point(0., 0.)),
                point_entity("guide-b", point(4., 0.)),
            ],
        }]),
        None,
    )
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let square = [(0., 0.), (10., 0.), (10., 10.), (0., 10.)];
    let mut observations = vec![
        zero_dimension("zero-add"),
        zero_dimension("zero-bind"),
        zero_dimension("zero-update"),
        zero_dimension("zero-set-parameter"),
        zero_dimension("zero-update-parameter"),
        zero_dimension("zero-delete-parameter"),
        zero_dimension("zero-convert"),
        support_distance("support-distance", false),
        support_distance("support-distance-reordered", true),
        fixed_circle("fixed-circle", false),
        fixed_circle("fixed-circle-reversed", true),
        two_circles("two-circles", false),
        two_circles("two-fixed-circles", true),
        two_distances("two-distances", 3.),
        two_distances("impossible-distances", 2.),
        unproven_side_change(),
        fixed_end(
            "fixed-end-direct",
            Cmd::SetConstraintValue {
                constraint_id: "length".into(),
                value: V::FixedMm(20.),
            },
        ),
        fixed_end("fixed-end-parameter", set(20.)),
        fixed_end(
            "fixed-end-update",
            Cmd::UpdateParameter(parameter("p", "size", 20.)),
        ),
        fixed_end(
            "fixed-end-delete",
            Cmd::DeleteParameter {
                parameter_id: "p".into(),
                replacement_value_mm: 20.,
            },
        ),
        lost_offset("lost-offset-set", set(2.)),
        lost_offset(
            "lost-offset-update",
            Cmd::UpdateParameter(parameter("p", "size", 2.)),
        ),
        observe(
            "source-invalidates-offset",
            circle_offset_with_marker("source-invalidates-offset"),
            Cmd::UpdateEntity(circle_entity("base", point(0., 0.), 2.)),
            None,
        ),
        coincidences("coincident-chain", false, false),
        coincidences("coincident-cycle", true, false),
        coincidences("coincident-fixed-cycle", true, true),
        square_offset("collapsed-offset", 10., 5., false),
        square_offset("inverted-offset-update", 10., 6., true),
        square_offset("small-miter", 0.0005, 0.0001, false),
        square_offset("scaled-miter", 0.005, 0.001, false),
        single_offset(
            "line-offset-left",
            line_entity("base", point(0., 0.), point(10., 0.)),
            OffsetDirection::Left,
        ),
        single_offset(
            "line-offset-right",
            line_entity("base", point(0., 0.), point(10., 0.)),
            OffsetDirection::Right,
        ),
        single_offset(
            "arc-offset-inward",
            arc_entity("base", point(3., 4.), 5., 0., std::f64::consts::FRAC_PI_2),
            OffsetDirection::Inward,
        ),
        single_offset(
            "bezier-offset-left",
            Entity::new(
                "base",
                EntityKind::CubicBezier(kawacad_core::geometry::CubicBezier {
                    start: point(0., 0.),
                    start_handle: point(2., 0.),
                    end_handle: point(4., 0.),
                    end: point(6., 0.),
                }),
            ),
            OffsetDirection::Left,
        ),
        single_offset(
            "bezier-offset-short-handle",
            Entity::new(
                "base",
                EntityKind::CubicBezier(kawacad_core::geometry::CubicBezier {
                    start: point(0., 0.),
                    start_handle: point(0.001, 0.),
                    end_handle: point(10., 0.),
                    end: point(20., 0.),
                }),
            ),
            OffsetDirection::Left,
        ),
        single_offset(
            "bezier-offset-nonuniform",
            Entity::new(
                "base",
                EntityKind::CubicBezier(kawacad_core::geometry::CubicBezier {
                    start: point(0., 0.),
                    start_handle: point(1., 0.),
                    end_handle: point(2., 0.),
                    end: point(10., 0.),
                }),
            ),
            OffsetDirection::Left,
        ),
        closed_fillet(
            "concave-fillet",
            &[(0., 0.), (10., 0.), (10., 10.), (5., 5.), (0., 10.)],
            1.,
            true,
        ),
        closed_fillet("fillet-fits", &square, 1., false),
        closed_fillet("fillet-overlapping-trims", &square, 5., false),
        sweep("distinct-sweeps", -90.),
        sweep("duplicate-sweep", 270.),
        fixed_stitch_distance("stitch-distance-resize", -10.),
        fixed_stitch_distance("stitch-distance-too-short", 19.),
        stitch("stitch-within-range", false, point(0., -10.), 15.),
        stitch("stitch-nearest-end", false, point(0., -10.), 21.),
        stitch("stitch-outside-range", false, point(0., -10.), 14.),
        stitch("stitch-positive-finish", false, point(-10., 0.), 15.),
        stitch("stitch-negative-start", true, point(0., 10.), 15.),
        stitch("stitch-negative-finish", true, point(-10., 0.), 15.),
        observe_edit(
            "duplicate-references",
            reference_fixture("duplicate-references", true),
            duplicate(),
        ),
        observe_edit(
            "duplicate-atomic",
            reference_fixture("duplicate-atomic", true),
            Cmd::Compound(vec![duplicate(), duplicate()]),
        ),
        paste("paste-references", false),
        paste("paste-id-collision", true),
        delete_references("delete-references", false),
        delete_references("delete-nested-references", true),
        line_edit("trim-references", 6., false),
        line_edit("extend-references", 15., false),
        line_edit("trim-length-conflict", 6., true),
        driven_vertical("vertical-positive-branch", 10.),
        driven_vertical("vertical-negative-branch", -10.),
        related_fixed_end("fixed-end-parallel", K::Parallel),
        related_fixed_end("fixed-end-perpendicular", K::Perpendicular),
        related_fixed_end("fixed-end-line-angle", K::Angle),
        point_with_support("point-line-distance-forward", K::PointLineDistance, false),
        point_with_support("point-line-distance-reversed", K::PointLineDistance, true),
        point_with_support("midpoint-forward", K::Midpoint, false),
        point_with_support("midpoint-reversed", K::Midpoint, true),
        arc_with_fixed_endpoint("fixed-arc-end-sweep", Some(180.), false),
        arc_with_fixed_endpoint("fixed-arc-center-and-end-sweep", Some(270.), true),
        arc_with_fixed_endpoint("fixed-arc-start-radius", None, false),
        free_circle_center(),
        radius_with_two_fixed_arc_ends(),
        fixed_axis_distances(
            "fixed-horizontal-distance-cycle",
            K::HorizontalDistance,
            false,
        ),
        fixed_axis_distances("fixed-vertical-distance-cycle", K::VerticalDistance, true),
        curved_notch("inset-crosses-line-and-arc", &[(10., 8.)], 20., 1.1),
        curved_notch("inset-crosses-two-arcs", &[(16., 3.), (8., 3.)], 24., 1.3),
        offset_with_marker_on_a_disappearing_join(),
        touching_mixed_offset(),
        clipboard_namespace_prefix(),
        sharply_curved_bezier("curved-bezier-offset-error", 0.3),
        offset_almost_straight_bezier(),
        sharply_curved_bezier("curved-bezier-offset-foldback", 2.),
        equal_length_cycle(),
        fixed_axis_symmetry(),
        distance_to_second_fixed_line(),
        tangent_to_fixed_arc(),
        axis_distance_cycles("horizontal-distance-cycles", K::HorizontalDistance),
        axis_distance_cycles("vertical-distance-cycles", K::VerticalDistance),
        notched_offset("self-crossing-offset", false),
        notched_offset("self-crossing-offset-update", true),
        open_fillet("straight-fillet", true),
        open_fillet("fillet-missing-marker-target", false),
        deleted_dimension("deleted-dimension-annotation", false),
        deleted_dimension("reused-dimension-id", true),
        duplicate_constraint_update(),
        duplicate_segment_dimension(false),
        duplicate_segment_dimension(true),
        ellipse_edit(
            "ellipse-second-axis-order",
            Some(K::EllipseSecondAxis),
            set(70.),
        ),
        ellipse_edit(
            "ellipse-first-axis-order",
            Some(K::EllipseFirstAxis),
            set(20.),
        ),
        ellipse_edit(
            "ellipse-angle-period",
            None,
            Cmd::SetConstraintValue {
                constraint_id: "angle".into(),
                value: V::FixedDegrees(225.),
            },
        ),
        ellipse_edit(
            "ellipse-axis-parameter-delete",
            Some(K::EllipseSecondAxis),
            Cmd::DeleteParameter {
                parameter_id: "p".into(),
                replacement_value_mm: 30.,
            },
        ),
        stitch_guide_ownership(),
        stitch_guides_follow_line(),
        registration_marks("registration-inside-circular-hole", point(99.830, 4.9)),
        registration_marks("registration-near-circular-boundary", point(100.0005, 0.)),
        registration_marks("registration-outside-circular-hole", point(99.884, 4.9)),
    ];
    observations.extend(driving_dimensions::scenarios());
    serde_json::to_writer(std::io::stdout().lock(), observations.as_slice())?;
    Ok(())
}

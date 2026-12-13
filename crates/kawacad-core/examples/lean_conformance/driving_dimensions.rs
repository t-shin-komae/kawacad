use super::*;
use kawacad_core::constraints::ConstraintTarget as Target;
use kawacad_core::geometry::CubicBezier;

const START: ControlPointKind = ControlPointKind::Start;
const END: ControlPointKind = ControlPointKind::End;
const CENTER: ControlPointKind = ControlPointKind::Center;

fn add_rule(doc: &mut ProjectDocument, id: &str, kind: K, targets: Vec<Target>, mm: Option<f64>) {
    add(
        doc,
        Cmd::AddConstraint(constraint(id, kind, targets, mm.map(V::FixedMm))),
    );
}

fn update(doc: ProjectDocument, id: &'static str, mm: f64) -> Observation {
    observe(
        id,
        doc,
        Cmd::SetConstraintValue {
            constraint_id: "dimension".into(),
            value: V::FixedMm(mm),
        },
        None,
    )
}

fn equal_rectangles() -> [Observation; 2] {
    let mut doc = document("equal rectangles");
    for (edges, y, height) in [
        (["a", "b", "c", "d"], 0., 94.),
        (["e", "f", "g", "h"], 110., 30.),
    ] {
        let vertices = [
            point(0., y),
            point(246., y),
            point(246., y + height),
            point(0., y + height),
        ];
        for (i, edge) in edges.into_iter().enumerate() {
            add(
                &mut doc,
                Cmd::AddEntity(line_entity(edge, vertices[i], vertices[(i + 1) % 4])),
            );
            let kind = if i % 2 == 0 {
                K::Horizontal
            } else {
                K::Vertical
            };
            add(&mut doc, rule(&format!("axis-{edge}"), kind, &[edge], None));
        }
        for (i, edge) in edges.into_iter().enumerate() {
            add_rule(
                &mut doc,
                &format!("corner-{edge}"),
                K::Coincident,
                vec![
                    point_target(edge, END),
                    point_target(edges[(i + 1) % 4], START),
                ],
                None,
            );
        }
    }
    add(
        &mut doc,
        rule(
            "dimension",
            K::SegmentLength,
            &["a"],
            Some(V::FixedMm(246.)),
        ),
    );
    add(
        &mut doc,
        rule("height", K::SegmentLength, &["d"], Some(V::FixedMm(94.))),
    );
    add(
        &mut doc,
        rule("same-width", K::EqualSegmentLength, &["c", "e"], None),
    );
    let direct = update(doc.clone(), "dimension-equal-rectangles", 250.);
    add_param(&mut doc, 246.);
    add(
        &mut doc,
        Cmd::SetConstraintParameter {
            constraint_id: "dimension".into(),
            parameter_id: "p".into(),
        },
    );
    let linked = observe("parameter-equal-rectangles", doc, set(250.), None);
    [direct, linked]
}

fn symmetry() -> Observation {
    let id = "dimension-symmetry";
    let mut doc = document(id);
    for entity in [
        point_entity("origin", point(0., 0.)),
        point_entity("a", point(-5., 0.)),
        point_entity("b", point(5., 0.)),
        center_line_entity("axis", point(0., -10.), point(0., 10.)),
    ] {
        add(&mut doc, Cmd::AddEntity(entity));
    }
    add(&mut doc, rule("fixed-origin", K::Fixed, &["origin"], None));
    for (id, endpoint) in [("fixed-start", START), ("fixed-end", END)] {
        add_rule(
            &mut doc,
            id,
            K::Fixed,
            vec![point_target("axis", endpoint)],
            None,
        );
    }
    add(
        &mut doc,
        rule(
            "dimension",
            K::HorizontalDistance,
            &["origin", "b"],
            Some(V::FixedMm(5.)),
        ),
    );
    add(
        &mut doc,
        rule("symmetry", K::Symmetric, &["a", "b", "axis"], None),
    );
    update(doc, id, 8.)
}

fn line_distance() -> Observation {
    let id = "dimension-line-distance";
    let mut doc = document(id);
    for (name, y) in [("a", 0.), ("b", 5.)] {
        add(
            &mut doc,
            Cmd::AddEntity(line_entity(name, point(0., y), point(12., y))),
        );
        add(
            &mut doc,
            rule(&format!("horizontal-{name}"), K::Horizontal, &[name], None),
        );
    }
    add_rule(
        &mut doc,
        "fixed-start",
        K::Fixed,
        vec![point_target("b", START)],
        None,
    );
    add(
        &mut doc,
        rule(
            "dimension",
            K::LineLineDistance,
            &["a", "b"],
            Some(V::FixedMm(5.)),
        ),
    );
    update(doc, id, 8.)
}

fn tangent() -> Observation {
    let id = "dimension-tangent";
    let mut doc = document(id);
    for entity in [
        line_entity("line", point(-10., 0.), point(0., 0.)),
        arc_entity(
            "arc",
            point(0., 5.),
            5.,
            -std::f64::consts::FRAC_PI_2,
            std::f64::consts::FRAC_PI_2,
        ),
    ] {
        add(&mut doc, Cmd::AddEntity(entity));
    }
    for (name, endpoint) in [("fixed-start", START), ("fixed-end", END)] {
        add_rule(
            &mut doc,
            name,
            K::Fixed,
            vec![point_target("line", endpoint)],
            None,
        );
    }
    for (name, kind) in [("joint", K::Coincident), ("tangent", K::Tangent)] {
        add_rule(
            &mut doc,
            name,
            kind,
            vec![point_target("line", END), point_target("arc", START)],
            None,
        );
    }
    add(
        &mut doc,
        rule("dimension", K::Radius, &["arc"], Some(V::FixedMm(5.))),
    );
    update(doc, id, 8.)
}

fn bezier(id: &'static str, join: K) -> Observation {
    let mut doc = document(id);
    for entity in [
        point_entity("origin", point(0., 0.)),
        line_entity("line", point(0., 0.), point(5., 0.)),
        Entity::new(
            "curve",
            EntityKind::CubicBezier(CubicBezier {
                start: point(5., 0.),
                start_handle: point(10., 0.),
                end_handle: point(15., 5.),
                end: point(20., 5.),
            }),
        ),
    ] {
        add(&mut doc, Cmd::AddEntity(entity));
    }
    add(&mut doc, rule("fixed-origin", K::Fixed, &["origin"], None));
    add(&mut doc, rule("horizontal", K::Horizontal, &["line"], None));
    add_rule(
        &mut doc,
        "dimension",
        K::HorizontalDistance,
        vec![entity_target("origin"), point_target("curve", START)],
        Some(5.),
    );
    add_rule(
        &mut doc,
        "joint",
        join,
        vec![point_target("line", END), point_target("curve", START)],
        None,
    );
    update(doc, id, 8.)
}

fn ellipse() -> Observation {
    let id = "dimension-ellipse-center";
    let mut doc = document(id);
    for entity in [
        point_entity("origin", point(0., 0.)),
        point_entity("peer", point(5., 0.)),
        Entity::new(
            "ellipse",
            EntityKind::Ellipse(Ellipse {
                center: point(5., 0.),
                first_radius_mm: 12.,
                second_radius_mm: 6.,
                angle_rad: 0.,
            }),
        ),
    ] {
        add(&mut doc, Cmd::AddEntity(entity));
    }
    add(&mut doc, rule("fixed-origin", K::Fixed, &["origin"], None));
    add_rule(
        &mut doc,
        "dimension",
        K::HorizontalDistance,
        vec![entity_target("origin"), point_target("ellipse", CENTER)],
        Some(5.),
    );
    add_rule(
        &mut doc,
        "joint",
        K::Coincident,
        vec![entity_target("peer"), point_target("ellipse", CENTER)],
        None,
    );
    update(doc, id, 8.)
}

fn hexagon() -> Observation {
    let id = "dimension-regular-polygon";
    let mut doc = document(id);
    let edges = ["a", "b", "c", "d", "e", "f"];
    let vertices = std::array::from_fn::<_, 6, _>(|i| {
        let (sin, cos) = (i as f64 * std::f64::consts::TAU / 6.).sin_cos();
        point(5. * cos, 5. * sin)
    });
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("origin", point(0., 0.))),
    );
    for (i, edge) in edges.into_iter().enumerate() {
        add(
            &mut doc,
            Cmd::AddEntity(line_entity(edge, vertices[i], vertices[(i + 1) % 6])),
        );
    }
    add(&mut doc, rule("polygon", K::RegularPolygon, &edges, None));
    add(&mut doc, rule("fixed-origin", K::Fixed, &["origin"], None));
    add_rule(
        &mut doc,
        "dimension",
        K::HorizontalDistance,
        vec![entity_target("origin"), point_target("a", START)],
        Some(5.),
    );
    update(doc, id, 8.)
}

fn offset(circular: bool) -> Observation {
    let id = if circular {
        "dimension-circular-offset"
    } else {
        "dimension-straight-offset"
    };
    let mut doc = document(id);
    add(
        &mut doc,
        Cmd::AddEntity(point_entity("origin", point(0., 0.))),
    );
    let (source, follower, direction, relation, target, dimension) = if circular {
        (
            circle_entity("source", point(1., 0.), 2.),
            point(5., 0.),
            OffsetDirection::Outward,
            K::PointOnCircle,
            entity_target("offset"),
            K::HorizontalDistance,
        )
    } else {
        (
            line_entity("source", point(0., 3.), point(12., 3.)),
            point(5., 5.),
            OffsetDirection::Left,
            K::PointOnLine,
            Target::OffsetLine {
                offset_id: "offset".into(),
                source_id: "source".into(),
            },
            K::VerticalDistance,
        )
    };
    add(&mut doc, Cmd::AddEntity(source));
    add(&mut doc, Cmd::AddEntity(point_entity("follower", follower)));
    add(
        &mut doc,
        Cmd::AddDerivedElement(DerivedElement::offset_curve(
            "offset",
            None,
            OffsetCurve {
                source_entity_ids: vec!["source".into()],
                source_resolved_entity_ids: vec![],
                distance: V::FixedMm(2.),
                direction,
            },
        )),
    );
    add(&mut doc, rule("fixed-origin", K::Fixed, &["origin"], None));
    if !circular {
        add(
            &mut doc,
            rule("horizontal", K::Horizontal, &["source"], None),
        );
    }
    add_rule(
        &mut doc,
        "dimension",
        dimension,
        vec![entity_target("origin"), entity_target("follower")],
        Some(5.),
    );
    add_rule(
        &mut doc,
        "follows-offset",
        relation,
        vec![entity_target("follower"), target],
        None,
    );
    update(doc, id, 8.)
}

pub(super) fn scenarios() -> Vec<Observation> {
    let [rectangles, parameter] = equal_rectangles();
    vec![
        rectangles,
        parameter,
        symmetry(),
        line_distance(),
        tangent(),
        bezier("dimension-bezier-tangent", K::SmoothJoin),
        bezier("dimension-bezier-coincidence", K::Coincident),
        ellipse(),
        hexagon(),
        offset(false),
        offset(true),
    ]
}

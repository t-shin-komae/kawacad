use super::{PrintRenderCommand, PrintRenderData, PrintRenderPage};
use kawacad_core::geometry::Point2;
use kawacad_core::layers::{LayerStyle, LinePattern};

const MM_TO_PT: f64 = 72.0 / 25.4;

pub(super) fn build_pdf(print_data: &PrintRenderData) -> Vec<u8> {
    let mut objects = Vec::new();
    let page_count = print_data.pages.len();
    let font_object_id = 3 + page_count * 2;

    objects.push(b"<< /Type /Catalog /Pages 2 0 R >>".to_vec());

    let kids = (0..page_count)
        .map(|index| format!("{} 0 R", 3 + index * 2))
        .collect::<Vec<_>>()
        .join(" ");
    objects.push(format!("<< /Type /Pages /Kids [{kids}] /Count {page_count} >>").into_bytes());

    for (index, page) in print_data.pages.iter().enumerate() {
        let media_box = format!(
            "[0 0 {:.3} {:.3}]",
            mm_to_pt(page.width_mm),
            mm_to_pt(page.height_mm)
        );
        objects.push(
            format!(
                "<< /Type /Page /Parent 2 0 R /MediaBox {media_box} /Resources << /Font << /F1 {font_object_id} 0 R >> >> /Contents {} 0 R >>",
                4 + index * 2
            )
            .into_bytes(),
        );

        let content = pdf_content_stream(page);
        objects.push(
            format!(
                "<< /Length {} >>\nstream\n{content}\nendstream",
                content.len()
            )
            .into_bytes(),
        );
    }

    objects.push(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>".to_vec());

    let mut pdf = Vec::new();
    pdf.extend_from_slice(b"%PDF-1.4\n%\xFF\xFF\xFF\xFF\n");
    let mut offsets = Vec::with_capacity(objects.len());
    for (index, object) in objects.iter().enumerate() {
        offsets.push(pdf.len());
        pdf.extend_from_slice(format!("{} 0 obj\n", index + 1).as_bytes());
        pdf.extend_from_slice(object);
        pdf.extend_from_slice(b"\nendobj\n");
    }

    let xref_offset = pdf.len();
    pdf.extend_from_slice(format!("xref\n0 {}\n", objects.len() + 1).as_bytes());
    pdf.extend_from_slice(b"0000000000 65535 f \n");
    for offset in offsets {
        pdf.extend_from_slice(format!("{offset:010} 00000 n \n").as_bytes());
    }
    pdf.extend_from_slice(
        format!(
            "trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{xref_offset}\n%%EOF\n",
            objects.len() + 1
        )
        .as_bytes(),
    );
    pdf
}

fn pdf_content_stream(page: &PrintRenderPage) -> String {
    let mut lines = vec!["q".to_string(), pdf_clip_rectangle(page)];
    for command in &page.commands {
        match command {
            PrintRenderCommand::StrokeLine {
                start_mm,
                end_mm,
                style,
                ..
            } => {
                lines.push(pdf_stroke_style(*style));
                let start = page_to_pdf_space(page, *start_mm);
                let end = page_to_pdf_space(page, *end_mm);
                lines.push(format!(
                    "{:.3} {:.3} m {:.3} {:.3} l S",
                    start.x_mm, start.y_mm, end.x_mm, end.y_mm
                ));
            }
            PrintRenderCommand::StrokeCircle {
                center_mm,
                radius_mm,
                style,
            } => {
                lines.push(pdf_stroke_style(*style));
                lines.extend(pdf_circle_commands(page, *center_mm, *radius_mm));
            }
            PrintRenderCommand::StrokeArc {
                center_mm,
                radius_mm,
                start_angle_rad,
                sweep_angle_rad,
                style,
            } => {
                lines.push(pdf_stroke_style(*style));
                lines.extend(pdf_arc_commands(
                    page,
                    *center_mm,
                    *radius_mm,
                    *start_angle_rad,
                    *sweep_angle_rad,
                ));
            }
            PrintRenderCommand::StrokeEllipse { ellipse, style } => {
                lines.push(pdf_stroke_style(*style));
                let (sin, cos) = ellipse.angle_rad.sin_cos();
                let transform = |point: Point2| {
                    let u = point.x_mm * ellipse.first_radius_mm;
                    let v = point.y_mm * ellipse.second_radius_mm;
                    Point2::new(
                        ellipse.center.x_mm + u * cos - v * sin,
                        ellipse.center.y_mm + u * sin + v * cos,
                    )
                };
                let origin = Point2::new(0.0, 0.0);
                let step = std::f64::consts::FRAC_PI_4;
                let segments = (0..8)
                    .flat_map(|i| arc_segments(origin, 1.0, f64::from(i) * step, step))
                    .map(|(start, first, second, end)| {
                        (
                            transform(start),
                            transform(first),
                            transform(second),
                            transform(end),
                        )
                    });
                lines.extend(pdf_curve_commands(page, segments, true));
            }
            PrintRenderCommand::StrokeCubicBezier {
                start_mm,
                start_handle_mm,
                end_handle_mm,
                end_mm,
                style,
            } => {
                lines.push(pdf_stroke_style(*style));
                let [start, first, second, end] =
                    [*start_mm, *start_handle_mm, *end_handle_mm, *end_mm]
                        .map(|point| page_to_pdf_space(page, point));
                lines.push(format!(
                    "{:.3} {:.3} m {:.3} {:.3} {:.3} {:.3} {:.3} {:.3} c S",
                    start.x_mm,
                    start.y_mm,
                    first.x_mm,
                    first.y_mm,
                    second.x_mm,
                    second.y_mm,
                    end.x_mm,
                    end.y_mm,
                ));
            }
            PrintRenderCommand::DrawPoint { center_mm, style } => {
                lines.push(pdf_stroke_style(*style));
                lines.extend(pdf_circle_commands(page, *center_mm, 0.5));
            }
            PrintRenderCommand::DrawText {
                position_mm,
                content,
                font_size_mm,
                ..
            } => {
                let position = page_to_pdf_space(page, *position_mm);
                lines.push(format!(
                    "BT /F1 {:.3} Tf {:.3} {:.3} Td ({}) Tj ET",
                    mm_to_pt(*font_size_mm),
                    position.x_mm,
                    position.y_mm,
                    escape_pdf_text(content)
                ));
            }
        }
    }
    lines.push("Q".to_string());
    lines.join("\n")
}

fn pdf_clip_rectangle(page: &PrintRenderPage) -> String {
    let lower_left = page_to_pdf_space(
        page,
        Point2::new(page.clip_area_mm.left_mm, page.clip_area_mm.bottom_mm),
    );
    let width = mm_to_pt(page.clip_area_mm.right_mm - page.clip_area_mm.left_mm);
    let height = mm_to_pt(page.clip_area_mm.top_mm - page.clip_area_mm.bottom_mm);
    format!(
        "{:.3} {:.3} {:.3} {:.3} re W n",
        lower_left.x_mm, lower_left.y_mm, width, height
    )
}

fn pdf_stroke_style(style: LayerStyle) -> String {
    let dash = match style.pattern {
        LinePattern::Solid => "[] 0 d".to_string(),
        LinePattern::Dashed => "[6 3] 0 d".to_string(),
        LinePattern::Dotted => "[1 2] 0 d".to_string(),
        LinePattern::Construction => "[3 2] 0 d".to_string(),
    };
    format!(
        "{:.3} w {:.3} {:.3} {:.3} RG {dash}",
        mm_to_pt(style.stroke_width_mm),
        style.stroke.red,
        style.stroke.green,
        style.stroke.blue
    )
}

fn pdf_circle_commands(page: &PrintRenderPage, center_mm: Point2, radius_mm: f64) -> Vec<String> {
    pdf_arc_commands(page, center_mm, radius_mm, 0.0, std::f64::consts::TAU)
}

fn pdf_arc_commands(
    page: &PrintRenderPage,
    center_mm: Point2,
    radius_mm: f64,
    start_angle_rad: f64,
    sweep_angle_rad: f64,
) -> Vec<String> {
    pdf_curve_commands(
        page,
        arc_segments(center_mm, radius_mm, start_angle_rad, sweep_angle_rad),
        false,
    )
}

fn pdf_curve_commands(
    page: &PrintRenderPage,
    segments: impl IntoIterator<Item = (Point2, Point2, Point2, Point2)>,
    closed: bool,
) -> Vec<String> {
    let mut commands = Vec::new();
    for (index, (start, first, second, end)) in segments.into_iter().enumerate() {
        if index == 0 {
            let start = page_to_pdf_space(page, start);
            commands.push(format!("{:.3} {:.3} m", start.x_mm, start.y_mm));
        }
        let [first, second, end] = [first, second, end].map(|point| page_to_pdf_space(page, point));
        commands.push(format!(
            "{:.3} {:.3} {:.3} {:.3} {:.3} {:.3} c",
            first.x_mm, first.y_mm, second.x_mm, second.y_mm, end.x_mm, end.y_mm
        ));
    }
    if !commands.is_empty() {
        commands.push(if closed { "h S" } else { "S" }.to_owned());
    }
    commands
}

fn arc_segments(
    center_mm: Point2,
    radius_mm: f64,
    start_angle_rad: f64,
    sweep_angle_rad: f64,
) -> Vec<(Point2, Point2, Point2, Point2)> {
    let segment_count = (sweep_angle_rad.abs() / std::f64::consts::FRAC_PI_2)
        .ceil()
        .max(1.0) as usize;
    let step = sweep_angle_rad / segment_count as f64;
    let mut segments = Vec::with_capacity(segment_count);
    for index in 0..segment_count {
        let start = start_angle_rad + step * index as f64;
        let end = start + step;
        let alpha = (4.0 / 3.0) * ((end - start) / 4.0).tan();
        let p0 = polar_point(center_mm, radius_mm, start);
        let p3 = polar_point(center_mm, radius_mm, end);
        let p1 = Point2::new(
            p0.x_mm - alpha * radius_mm * start.sin(),
            p0.y_mm + alpha * radius_mm * start.cos(),
        );
        // The ending control point is one tangent step back from the endpoint.
        let p2 = Point2::new(
            p3.x_mm + alpha * radius_mm * end.sin(),
            p3.y_mm - alpha * radius_mm * end.cos(),
        );
        segments.push((p0, p1, p2, p3));
    }
    segments
}

fn page_to_pdf_space(page: &PrintRenderPage, point_mm: Point2) -> Point2 {
    Point2::new(
        mm_to_pt(page.width_mm / 2.0 + point_mm.x_mm),
        mm_to_pt(page.height_mm / 2.0 + point_mm.y_mm),
    )
}

fn mm_to_pt(value_mm: f64) -> f64 {
    value_mm * MM_TO_PT
}

fn polar_point(center_mm: Point2, radius_mm: f64, angle_rad: f64) -> Point2 {
    Point2::new(
        center_mm.x_mm + radius_mm * angle_rad.cos(),
        center_mm.y_mm + radius_mm * angle_rad.sin(),
    )
}

fn escape_pdf_text(text: &str) -> String {
    text.replace('\\', "\\\\")
        .replace('(', "\\(")
        .replace(')', "\\)")
}

#[cfg(test)]
mod tests {
    use super::*;
    use kawacad_core::geometry::CubicBezier;

    #[test]
    fn circular_bezier_segments_approach_the_endpoint_in_the_sweep_direction() {
        let center = Point2::new(3.0, -7.0);
        let radius = 35.0;
        let start_angle = 0.37;
        for sweep_degrees in [45.0_f64, 90.0, 270.0, 360.0, -45.0, -90.0, -270.0] {
            let segments = arc_segments(center, radius, start_angle, sweep_degrees.to_radians());
            for (start, start_handle, end_handle, end) in segments {
                let curve = CubicBezier {
                    start,
                    start_handle,
                    end_handle,
                    end,
                };
                let radial_x = end.x_mm - center.x_mm;
                let radial_y = end.y_mm - center.y_mm;
                let tangent_x = end.x_mm - end_handle.x_mm;
                let tangent_y = end.y_mm - end_handle.y_mm;
                let cross = radial_x * tangent_y - radial_y * tangent_x;
                assert_eq!(cross.signum(), sweep_degrees.signum());
                for sample in 0..=20 {
                    let point = curve.point(f64::from(sample) / 20.0);
                    let radial_distance =
                        (point.x_mm - center.x_mm).hypot(point.y_mm - center.y_mm);
                    // A cubic approximation over at most 90° stays within 0.03% of the radius.
                    assert!((radial_distance - radius).abs() < radius * 0.0003);
                }
            }
        }
    }
}

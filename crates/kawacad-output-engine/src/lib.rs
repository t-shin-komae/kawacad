//! OS 非依存の Output Engine。

use kawacad_core::geometry::{Ellipse, Point2};
use kawacad_core::layers::{LayerStyle, LinePattern, Rgba};
use kawacad_core::output::{
    OutputDocumentModel, OutputGraphicGeometry, OutputTextKind, PrintableAreaMm,
};
use kawacad_core::print::PrintOrientation;

mod pdf;

const GUIDE_STYLE: LayerStyle = LayerStyle {
    stroke: Rgba::BLACK,
    stroke_width_mm: 0.2,
    pattern: LinePattern::Solid,
};
const PASTE_UP_GUIDE_STYLE: LayerStyle = LayerStyle {
    stroke: Rgba::BLACK,
    stroke_width_mm: 0.15,
    pattern: LinePattern::Construction,
};

/// PDF 出力結果。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct PdfData {
    /// PDF バイト列。
    pub bytes: Vec<u8>,
}

/// 印刷用描画データ。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PrintRenderData {
    /// 用紙向き。
    pub orientation: PrintOrientation,
    /// ページ一覧。
    pub pages: Vec<PrintRenderPage>,
}

/// 印刷用の1ページ分データ。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PrintRenderPage {
    /// ページ幅。
    pub width_mm: f64,
    /// ページ高さ。
    pub height_mm: f64,
    /// ページ内回転。
    pub rotation_deg: u16,
    /// 印刷可能領域。
    pub printable_area_mm: PrintableAreaMm,
    /// 描画クリップ領域。
    pub clip_area_mm: PrintableAreaMm,
    /// 描画コマンド。
    pub commands: Vec<PrintRenderCommand>,
}

/// 印刷用描画コマンド。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase", tag = "kind", content = "payload")]
pub enum PrintRenderCommand {
    StrokeLine {
        start_mm: Point2,
        end_mm: Point2,
        style: LayerStyle,
        kind: StrokeKind,
    },
    StrokeCircle {
        center_mm: Point2,
        radius_mm: f64,
        style: LayerStyle,
    },
    StrokeArc {
        center_mm: Point2,
        radius_mm: f64,
        start_angle_rad: f64,
        sweep_angle_rad: f64,
        style: LayerStyle,
    },
    /// 楕円を描画する。
    StrokeEllipse {
        /// ページ座標上の楕円。
        ellipse: Ellipse,
        /// 輪郭のスタイル。
        style: LayerStyle,
    },
    StrokeCubicBezier {
        start_mm: Point2,
        start_handle_mm: Point2,
        end_handle_mm: Point2,
        end_mm: Point2,
        style: LayerStyle,
    },
    DrawPoint {
        center_mm: Point2,
        style: LayerStyle,
    },
    DrawText {
        position_mm: Point2,
        content: String,
        kind: OutputTextKind,
        font_size_mm: f64,
    },
}

/// 線分描画の意味種別。
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum StrokeKind {
    Graphic,
    Guide,
}

/// Output Engine の失敗。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RenderError {
    EmptyPages,
    PageCountMismatch { declared: usize, actual: usize },
    InvalidPageSize,
    UnsupportedRotation(u16),
}

/// 中間表現から PDF data を組み立てる。
pub fn render_pdf(model: &OutputDocumentModel) -> Result<PdfData, RenderError> {
    let print_data = render_print(model)?;
    let bytes = pdf::build_pdf(&print_data);
    Ok(PdfData { bytes })
}

/// 中間表現から印刷用描画データを組み立てる。
pub fn render_print(model: &OutputDocumentModel) -> Result<PrintRenderData, RenderError> {
    validate_model(model)?;

    let pages = model
        .pages
        .iter()
        .enumerate()
        .map(|(page_index, page)| {
            let mut commands = Vec::new();
            for graphic in &page.graphics {
                match &graphic.geometry {
                    OutputGraphicGeometry::Point { position_mm } => {
                        commands.push(PrintRenderCommand::DrawPoint {
                            center_mm: rotate_point(*position_mm, page.rotation_deg),
                            style: graphic.style,
                        })
                    }
                    OutputGraphicGeometry::LineSegment { start_mm, end_mm }
                    | OutputGraphicGeometry::CenterLine { start_mm, end_mm } => {
                        commands.push(PrintRenderCommand::StrokeLine {
                            start_mm: rotate_point(*start_mm, page.rotation_deg),
                            end_mm: rotate_point(*end_mm, page.rotation_deg),
                            style: graphic.style,
                            kind: StrokeKind::Graphic,
                        });
                    }
                    OutputGraphicGeometry::Circle {
                        center_mm,
                        radius_mm,
                    } => {
                        commands.push(PrintRenderCommand::StrokeCircle {
                            center_mm: rotate_point(*center_mm, page.rotation_deg),
                            radius_mm: *radius_mm,
                            style: graphic.style,
                        });
                    }
                    OutputGraphicGeometry::Ellipse(ellipse) => {
                        commands.push(PrintRenderCommand::StrokeEllipse {
                            ellipse: *ellipse,
                            style: graphic.style,
                        });
                    }
                    OutputGraphicGeometry::CubicBezier {
                        start_mm,
                        start_handle_mm,
                        end_handle_mm,
                        end_mm,
                    } => {
                        commands.push(PrintRenderCommand::StrokeCubicBezier {
                            start_mm: rotate_point(*start_mm, page.rotation_deg),
                            start_handle_mm: rotate_point(*start_handle_mm, page.rotation_deg),
                            end_handle_mm: rotate_point(*end_handle_mm, page.rotation_deg),
                            end_mm: rotate_point(*end_mm, page.rotation_deg),
                            style: graphic.style,
                        });
                    }
                    OutputGraphicGeometry::Arc {
                        center_mm,
                        radius_mm,
                        start_angle_rad,
                        sweep_angle_rad,
                    } => {
                        let angle_offset = if page.rotation_deg == 90 {
                            std::f64::consts::FRAC_PI_2
                        } else {
                            0.0
                        };
                        commands.push(PrintRenderCommand::StrokeArc {
                            center_mm: rotate_point(*center_mm, page.rotation_deg),
                            radius_mm: *radius_mm,
                            start_angle_rad: *start_angle_rad + angle_offset,
                            sweep_angle_rad: *sweep_angle_rad,
                            style: graphic.style,
                        });
                    }
                }
            }

            for text in &page.texts {
                commands.push(PrintRenderCommand::DrawText {
                    position_mm: rotate_point(text.position_mm, page.rotation_deg),
                    content: text.content.clone(),
                    kind: text.kind,
                    font_size_mm: text.font_size_mm,
                });
            }

            if let Some(guide) = &page.guide {
                commands.push(PrintRenderCommand::StrokeLine {
                    start_mm: rotate_point(guide.start_mm, page.rotation_deg),
                    end_mm: rotate_point(guide.end_mm, page.rotation_deg),
                    style: GUIDE_STYLE,
                    kind: StrokeKind::Guide,
                });
            }

            if model.pages.len() > 1 {
                append_paste_up_guides(
                    &mut commands,
                    page.width_mm,
                    page.height_mm,
                    page_index,
                    model.pages.len(),
                );
            }

            Ok(PrintRenderPage {
                width_mm: page.width_mm,
                height_mm: page.height_mm,
                rotation_deg: page.rotation_deg,
                printable_area_mm: page.printable_area_mm,
                clip_area_mm: page_clip_area(page.width_mm, page.height_mm),
                commands,
            })
        })
        .collect::<Result<Vec<_>, RenderError>>()?;

    Ok(PrintRenderData {
        orientation: model.orientation,
        pages,
    })
}

fn validate_model(model: &OutputDocumentModel) -> Result<(), RenderError> {
    if model.pages.is_empty() {
        return Err(RenderError::EmptyPages);
    }
    if model.page_count != model.pages.len() {
        return Err(RenderError::PageCountMismatch {
            declared: model.page_count,
            actual: model.pages.len(),
        });
    }
    for page in &model.pages {
        if page.width_mm <= 0.0 || page.height_mm <= 0.0 {
            return Err(RenderError::InvalidPageSize);
        }
        if !matches!(page.rotation_deg, 0 | 90) {
            return Err(RenderError::UnsupportedRotation(page.rotation_deg));
        }
    }
    Ok(())
}

fn page_clip_area(width_mm: f64, height_mm: f64) -> PrintableAreaMm {
    PrintableAreaMm {
        left_mm: -width_mm / 2.0,
        right_mm: width_mm / 2.0,
        top_mm: height_mm / 2.0,
        bottom_mm: -height_mm / 2.0,
    }
}

fn append_paste_up_guides(
    commands: &mut Vec<PrintRenderCommand>,
    width_mm: f64,
    height_mm: f64,
    page_index: usize,
    page_count: usize,
) {
    let half_width = width_mm / 2.0;
    let half_height = height_mm / 2.0;
    let line_inset = 5.0;
    let line_margin = 14.0;

    commands.extend([
        PrintRenderCommand::StrokeLine {
            start_mm: Point2::new(-half_width + line_inset, -half_height + line_margin),
            end_mm: Point2::new(-half_width + line_inset, half_height - line_margin),
            style: PASTE_UP_GUIDE_STYLE,
            kind: StrokeKind::Guide,
        },
        PrintRenderCommand::StrokeLine {
            start_mm: Point2::new(half_width - line_inset, -half_height + line_margin),
            end_mm: Point2::new(half_width - line_inset, half_height - line_margin),
            style: PASTE_UP_GUIDE_STYLE,
            kind: StrokeKind::Guide,
        },
        PrintRenderCommand::StrokeLine {
            start_mm: Point2::new(-half_width + line_margin, half_height - line_inset),
            end_mm: Point2::new(half_width - line_margin, half_height - line_inset),
            style: PASTE_UP_GUIDE_STYLE,
            kind: StrokeKind::Guide,
        },
        PrintRenderCommand::StrokeLine {
            start_mm: Point2::new(-half_width + line_margin, -half_height + line_inset),
            end_mm: Point2::new(half_width - line_margin, -half_height + line_inset),
            style: PASTE_UP_GUIDE_STYLE,
            kind: StrokeKind::Guide,
        },
    ]);

    commands.extend([
        PrintRenderCommand::DrawText {
            position_mm: Point2::new(-half_width + 10.0, half_height - 10.0),
            content: format!("PAGE {}/{}", page_index + 1, page_count),
            kind: OutputTextKind::GuideLabel,
            font_size_mm: 3.5,
        },
        PrintRenderCommand::DrawText {
            position_mm: Point2::new(-18.0, half_height - 10.0),
            content: "JOIN TOP".to_string(),
            kind: OutputTextKind::GuideLabel,
            font_size_mm: 3.5,
        },
        PrintRenderCommand::DrawText {
            position_mm: Point2::new(half_width - 34.0, -2.0),
            content: "JOIN RIGHT".to_string(),
            kind: OutputTextKind::GuideLabel,
            font_size_mm: 3.5,
        },
        PrintRenderCommand::DrawText {
            position_mm: Point2::new(-24.0, -half_height + 10.0),
            content: "JOIN BOTTOM".to_string(),
            kind: OutputTextKind::GuideLabel,
            font_size_mm: 3.5,
        },
        PrintRenderCommand::DrawText {
            position_mm: Point2::new(-half_width + 10.0, -2.0),
            content: "JOIN LEFT".to_string(),
            kind: OutputTextKind::GuideLabel,
            font_size_mm: 3.5,
        },
    ]);
}

fn rotate_point(point: Point2, rotation_deg: u16) -> Point2 {
    if rotation_deg == 90 {
        Point2::new(-point.y_mm, point.x_mm)
    } else {
        point
    }
}

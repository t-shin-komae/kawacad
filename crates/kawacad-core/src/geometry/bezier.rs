use super::*;

/// 2つの端点と2つのハンドルで表す3次ベジェ曲線。
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CubicBezier {
    /// 始点。
    pub start: Point2,
    /// 始点の接線ハンドル。
    pub start_handle: Point2,
    /// 終点の接線ハンドル。
    pub end_handle: Point2,
    /// 終点。
    pub end: Point2,
}

impl CubicBezier {
    /// 曲線上の位置を返す。
    pub fn point(self, t: f64) -> Point2 {
        let a = lerp(self.start, self.start_handle, t);
        let b = lerp(self.start_handle, self.end_handle, t);
        let c = lerp(self.end_handle, self.end, t);
        lerp(lerp(a, b, t), lerp(b, c, t), t)
    }

    /// 曲線の一次微分を返す。
    pub fn derivative(self, t: f64) -> Point2 {
        let difference =
            |a: Point2, b: Point2| Point2::new(3.0 * (a.x_mm - b.x_mm), 3.0 * (a.y_mm - b.y_mm));
        let a = difference(self.start_handle, self.start);
        let b = difference(self.end_handle, self.start_handle);
        let c = difference(self.end, self.end_handle);
        lerp(lerp(a, b, t), lerp(b, c, t), t)
    }

    /// 端点とハンドルを反転する。
    pub fn reversed(self) -> Self {
        Self {
            start: self.end,
            start_handle: self.end_handle,
            end_handle: self.start_handle,
            end: self.start,
        }
    }

    /// 端点に付随するハンドルも同じ距離だけ動かす。
    pub fn set_endpoint(&mut self, is_start: bool, position: Point2) {
        let (end, handle) = if is_start {
            (&mut self.start, &mut self.start_handle)
        } else {
            (&mut self.end, &mut self.end_handle)
        };
        handle.x_mm += position.x_mm - end.x_mm;
        handle.y_mm += position.y_mm - end.y_mm;
        *end = position;
    }

    /// 指定した誤差で曲線を折れ線化する。
    pub fn flatten(self, tolerance_mm: f64) -> Vec<Point2> {
        fn append(curve: CubicBezier, tolerance: f64, depth: usize, points: &mut Vec<Point2>) {
            let chord = LineSegment::new(curve.start, curve.end).length_mm();
            let hull = LineSegment::new(curve.start, curve.start_handle).length_mm()
                + LineSegment::new(curve.start_handle, curve.end_handle).length_mm()
                + LineSegment::new(curve.end_handle, curve.end).length_mm();
            let error = deviation(curve.start_handle, curve.start, curve.end).max(deviation(
                curve.end_handle,
                curve.start,
                curve.end,
            ));
            if depth >= 15 || (error <= tolerance && hull - chord <= tolerance) {
                points.push(curve.end);
            } else {
                let a = lerp(curve.start, curve.start_handle, 0.5);
                let b = lerp(curve.start_handle, curve.end_handle, 0.5);
                let c = lerp(curve.end_handle, curve.end, 0.5);
                let d = lerp(a, b, 0.5);
                let e = lerp(b, c, 0.5);
                let mid = lerp(d, e, 0.5);
                append(
                    CubicBezier {
                        start: curve.start,
                        start_handle: a,
                        end_handle: d,
                        end: mid,
                    },
                    tolerance,
                    depth + 1,
                    points,
                );
                append(
                    CubicBezier {
                        start: mid,
                        start_handle: e,
                        end_handle: c,
                        end: curve.end,
                    },
                    tolerance,
                    depth + 1,
                    points,
                );
            }
        }
        let mut points = vec![self.start];
        append(self, tolerance_mm, 0, &mut points);
        points
    }

    pub(super) fn validate(self) -> Result<(), GeometryValidationError> {
        for point in [self.start, self.start_handle, self.end_handle, self.end] {
            validate_point(point)?;
        }
        if LineSegment::new(self.start, self.start_handle).length_mm() <= GEOMETRY_EPSILON_MM
            || LineSegment::new(self.end, self.end_handle).length_mm() <= GEOMETRY_EPSILON_MM
        {
            return Err(GeometryValidationError::DegenerateBezier);
        }
        Ok(())
    }
}

fn lerp(a: Point2, b: Point2, t: f64) -> Point2 {
    Point2::new(
        a.x_mm + (b.x_mm - a.x_mm) * t,
        a.y_mm + (b.y_mm - a.y_mm) * t,
    )
}

fn deviation(point: Point2, start: Point2, end: Point2) -> f64 {
    let x = end.x_mm - start.x_mm;
    let y = end.y_mm - start.y_mm;
    let length_squared = x * x + y * y;
    if length_squared <= GEOMETRY_EPSILON_MM.powi(2) {
        return LineSegment::new(start, point).length_mm();
    }
    let t = ((point.x_mm - start.x_mm) * x + (point.y_mm - start.y_mm) * y) / length_squared;
    LineSegment::new(lerp(start, end, t.clamp(0.0, 1.0)), point).length_mm()
}

//! 화면 좌표와 가림 계산. 운영체제를 모르는 순수 함수라 리눅스에서 시험한다.
//!
//! 좌표는 모두 물리 픽셀, 가상 화면 기준이다(왼쪽·위 모니터는 음수가 될 수 있다).

/// 화면 위의 한 점.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

/// 사각형. `right`·`bottom` 은 포함하지 않는다.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl Rect {
    pub const fn new(left: i32, top: i32, right: i32, bottom: i32) -> Rect {
        Rect { left, top, right, bottom }
    }

    pub fn width(&self) -> i32 {
        self.right.saturating_sub(self.left).max(0)
    }

    pub fn height(&self) -> i32 {
        self.bottom.saturating_sub(self.top).max(0)
    }

    pub fn is_empty(&self) -> bool {
        self.width() == 0 || self.height() == 0
    }

    pub fn contains(&self, p: Point) -> bool {
        p.x >= self.left && p.x < self.right && p.y >= self.top && p.y < self.bottom
    }

    pub fn center(&self) -> Point {
        Point { x: self.left + self.width() / 2, y: self.top + self.height() / 2 }
    }

    pub fn intersect(&self, other: &Rect) -> Option<Rect> {
        let hit = Rect::new(
            self.left.max(other.left),
            self.top.max(other.top),
            self.right.min(other.right),
            self.bottom.min(other.bottom),
        );
        if hit.is_empty() { None } else { Some(hit) }
    }

    /// 네 변을 `by` 만큼 안으로 줄인 사각형.
    pub fn inset(&self, by: i32) -> Rect {
        Rect::new(self.left + by, self.top + by, self.right - by, self.bottom - by)
    }

    /// `self` 에서 `other` 를 뺀 나머지. 서로 겹치지 않는 조각 최대 4개.
    pub fn subtract(&self, other: &Rect) -> Vec<Rect> {
        let Some(hit) = self.intersect(other) else {
            return if self.is_empty() { Vec::new() } else { vec![*self] };
        };
        [
            Rect::new(self.left, self.top, self.right, hit.top),
            Rect::new(self.left, hit.bottom, self.right, self.bottom),
            Rect::new(self.left, hit.top, hit.left, hit.bottom),
            Rect::new(hit.right, hit.top, self.right, hit.bottom),
        ]
        .into_iter()
        .filter(|r| !r.is_empty())
        .collect()
    }
}

/// 창 맨 가장자리는 반투명이라 뒤에 있는 창의 색이 비친다 — 이만큼은 보내지 않는다.
const SEE_THROUGH_EDGE: i32 = 2;

/// 보내도 되는 화면 조각. `windows` 는 위에서 아래 순서의 `(자리, 허용했는가)` 다.
///
/// 허용한 창이라도 **실제로 보이는 부분만** 돌려준다. 다른 창에 덮인 자리, 바탕화면, 작업 표시줄은 들어가지 않는다 —
/// 부르는 쪽은 돌려받은 조각만 남기고 모두 칠한다([`Pixels::keep_only`]).
pub fn visible_regions(screen: Rect, windows: &[(Rect, bool)]) -> Vec<Rect> {
    let mut uncovered = vec![screen];
    let mut shown = Vec::new();
    for (rect, allowed) in windows {
        let mut rest = Vec::with_capacity(uncovered.len());
        for piece in &uncovered {
            if *allowed {
                shown.extend(piece.intersect(&rect.inset(SEE_THROUGH_EDGE)));
            }
            rest.extend(piece.subtract(rect));
        }
        uncovered = rest;
        if uncovered.is_empty() {
            break;
        }
    }
    shown
}

/// 위에서 아래로 한 줄씩, 픽셀 하나가 B·G·R·(안 씀) 4바이트인 화면.
#[derive(Clone, PartialEq, Eq)]
pub struct Pixels {
    pub width: u32,
    pub height: u32,
    pub data: Vec<u8>,
}

impl std::fmt::Debug for Pixels {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Pixels({}x{})", self.width, self.height)
    }
}

/// 가린 자리의 색(회색). 화면에 흔한 흰색·검은색과 구별된다.
pub const MASK: [u8; 4] = [0x80, 0x80, 0x80, 0xff];

impl Pixels {
    pub fn new(width: u32, height: u32, fill: [u8; 4]) -> Pixels {
        Pixels { width, height, data: fill.repeat(width as usize * height as usize) }
    }

    pub fn pixel(&self, x: u32, y: u32) -> Option<[u8; 4]> {
        if x >= self.width || y >= self.height {
            return None;
        }
        let at = (y as usize * self.width as usize + x as usize) * 4;
        self.data.get(at..at + 4).and_then(|p| p.try_into().ok())
    }

    /// 막 찍은 화면에 진짜로 있던 회색을, 안 쓰는 바이트로 가린 자리와 구별해 둔다. 가리기 전에 한 번 부른다.
    pub fn nothing_hidden(mut self) -> Pixels {
        self.data.chunks_exact_mut(4).filter(|p| p[..] == MASK).for_each(|p| p[3] = 0);
        self
    }

    /// `regions`(화면 좌표)만 남기고 전부 [`MASK`] 로 칠한 새 화면. `area` 는 이 픽셀들이 놓인 화면 자리다.
    /// 칠한 바탕에 허용한 조각을 옮겨 담으므로, 계산에서 빠진 곳은 보이지 않는 쪽으로 틀린다.
    pub fn keep_only(&self, area: Rect, regions: &[Rect]) -> Pixels {
        let mut out = Pixels::new(self.width, self.height, MASK);
        let bounds = Rect::new(area.left, area.top, area.left + self.width as i32, area.top + self.height as i32);
        for region in regions {
            let Some(hit) = region.intersect(&bounds) else { continue };
            let bytes = hit.width() as usize * 4;
            let x = (hit.left - area.left) as usize;
            for row in (hit.top - area.top)..(hit.bottom - area.top) {
                let at = (row as usize * self.width as usize + x) * 4;
                out.data[at..at + bytes].copy_from_slice(&self.data[at..at + bytes]);
            }
        }
        out
    }
}

/// 그림을 가로세로 이만큼으로 나눈 칸마다의 평균 색. 두 때의 화면이 얼마나 다른지 어림한다.
const GIST: usize = 16;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Gist(Vec<[u8; 3]>);

impl Gist {
    /// 보이는 칸 가운데 색이 눈에 띄게 달라진 것이 셋에 하나를 넘는가. 깜박이는 광고나 커서로는 넘지 않는다.
    pub fn differs(&self, other: &Gist) -> bool {
        let far = |a: &[u8; 3], b: &[u8; 3]| a.iter().zip(b).any(|(a, b)| a.abs_diff(*b) > 24);
        let seen = || self.0.iter().zip(&other.0).filter(|(a, b)| a[..] != MASK[..3] || b[..] != MASK[..3]);
        seen().filter(|(a, b)| far(a, b)).count() * 3 > seen().count()
    }
}

impl Pixels {
    pub fn gist(&self) -> Gist {
        let (width, height) = (self.width as usize, self.height as usize);
        let mut sums = vec![[0u64; 4]; GIST * GIST];
        for (i, pixel) in self.data.chunks_exact(4).enumerate() {
            let cell = &mut sums[i / width * GIST / height * GIST + i % width * GIST / width];
            (0..3).for_each(|c| cell[c] += u64::from(pixel[c]));
            cell[3] += 1;
        }
        Gist(sums.iter().map(|s| [0, 1, 2].map(|c| (s[c] / s[3].max(1)) as u8)).collect())
    }
}

/// 숫자 하나만 바뀌어도 알아보려고 간직하는 모습. 물어볼 때 이미 스스로 바뀌고 있던 자리(남은 시간, 움직이는 광고)와, 물어볼 때든 지금이든 가린 자리는
/// 견주지 않는다. 넓게 가려졌으면 [`Gist`] 가 알아본다.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Still {
    pixels: Pixels,
    moving: Vec<bool>,
}

/// 모습을 견주는 칸의 크기와, 칸 하나에서 눈에 띄게 달라져야 하는 점의 수. 작은 글자의 획 하나쯤이다.
const BLOCK: usize = 8;
const BLOCK_CHANGED: usize = 4;
/// 스스로 바뀌는 칸의 양옆도 그렇게 친다: 초가 바뀌는 시계는 곧 분도 바뀐다.
const MOVING_AROUND: usize = 4;

impl Still {
    /// 잠깐 사이를 두고 본 두 모습으로 만든다.
    pub fn new(first: Pixels, second: &Pixels) -> Still {
        let across = (first.width as usize).div_ceil(BLOCK).max(1);
        let changed = first.blocks_changed(second);
        let near = |i: usize| (i.saturating_sub(MOVING_AROUND)..=i + MOVING_AROUND).any(|j| j / across == i / across && changed.get(j) == Some(&true));
        Still { moving: (0..changed.len()).map(near).collect(), pixels: first }
    }

    pub fn differs(&self, now: &Pixels) -> bool {
        let same_size = (self.pixels.width, self.pixels.height) == (now.width, now.height);
        !same_size || self.pixels.blocks_changed(now).iter().zip(&self.moving).any(|(changed, moving)| *changed && !moving)
    }
}

impl Pixels {
    fn blocks_changed(&self, other: &Pixels) -> Vec<bool> {
        let width = self.width as usize;
        let across = width.div_ceil(BLOCK);
        let mut far = vec![0; across * (self.height as usize).div_ceil(BLOCK)];
        for (i, (a, b)) in self.data.chunks_exact(4).zip(other.data.chunks_exact(4)).enumerate() {
            if *a != MASK && *b != MASK && a[..3].iter().zip(&b[..3]).any(|(a, b)| a.abs_diff(*b) > 48) {
                far[i / width / BLOCK * across + i % width / BLOCK] += 1;
            }
        }
        far.into_iter().map(|n| n >= BLOCK_CHANGED).collect()
    }
}

/// 누를 자리를 두르는 표시의 색(빨강).
pub const MARK: [u8; 4] = [0x20, 0x20, 0xf0, 0xff];

impl Pixels {
    /// `part`(화면 좌표)만 오려 낸다. `area` 는 이 픽셀들이 놓인 화면 자리, `part` 는 그 안이어야 한다.
    pub fn crop(&self, area: Rect, part: Rect) -> Pixels {
        let mut out = Pixels::new(part.width() as u32, part.height() as u32, MASK);
        let bytes = part.width() as usize * 4;
        let x = (part.left - area.left) as usize;
        for row in 0..part.height() as usize {
            let from = (((part.top - area.top) as usize + row) * self.width as usize + x) * 4;
            out.data[row * bytes..(row + 1) * bytes].copy_from_slice(&self.data[from..from + bytes]);
        }
        out
    }

    /// (x, y) 둘레에 고리를 그린다. 가운데는 비워 두어 무엇을 누르는지 보이게 한다.
    pub fn ring(&mut self, x: i32, y: i32) {
        const OUTER: i32 = 26;
        const INNER: i32 = 21;
        for dy in -OUTER..=OUTER {
            for dx in -OUTER..=OUTER {
                let (px, py) = (x + dx, y + dy);
                let far = dx * dx + dy * dy;
                if far <= OUTER * OUTER && far >= INNER * INNER && px >= 0 && py >= 0 && px < self.width as i32 && py < self.height as i32 {
                    let at = (py as usize * self.width as usize + px as usize) * 4;
                    self.data[at..at + 4].copy_from_slice(&MARK);
                }
            }
        }
    }
}

/// `area` 안에서 `at` 을 되도록 가운데에 둔 `width`×`height` 조각. 가장자리에 닿으면 안으로 민다.
pub fn around(at: Point, area: Rect, width: i32, height: i32) -> Rect {
    let (width, height) = (width.min(area.width()), height.min(area.height()));
    let left = (at.x - width / 2).clamp(area.left, area.right - width);
    let top = (at.y - height / 2).clamp(area.top, area.bottom - height);
    Rect::new(left, top, left + width, top + height)
}

/// 보낼 그림의 크기: 비율을 지키면서 긴 변을 `max_edge` 아래로 줄인다. 키우지는 않는다.
pub fn fit(width: u32, height: u32, max_edge: u32) -> (u32, u32) {
    let long = width.max(height);
    if long <= max_edge || long == 0 {
        return (width, height);
    }
    let scale = |v: u32| ((v as u64 * max_edge as u64 + long as u64 / 2) / long as u64).max(1) as u32;
    (scale(width), scale(height))
}

/// 보낸 그림 한 장이 화면의 어디를 얼마로 줄인 것인지. 그림 위의 좌표를 화면 좌표로 되돌린다.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct View {
    pub area: Rect,
    pub width: u32,
    pub height: u32,
}

impl View {
    /// 그림 위의 (x, y) → 화면의 점(그 픽셀이 덮는 자리의 가운데). 그림 밖이면 `None`.
    pub fn to_screen(&self, x: i32, y: i32) -> Option<Point> {
        if x < 0 || y < 0 || x as u32 >= self.width || y as u32 >= self.height {
            return None;
        }
        let map = |v: i32, from: u32, to: i32| ((2 * v as i64 + 1) * to as i64 / (2 * from as i64)) as i32;
        Some(Point {
            x: self.area.left + map(x, self.width, self.area.width()),
            y: self.area.top + map(y, self.height, self.area.height()),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_third_of_what_shows_must_change_to_be_another_screen() {
        let screen = |painted: usize, color: [u8; 4]| {
            let mut p = Pixels::new(160, 90, MASK);
            // 왼쪽 절반만 보이는 창이고, 그 위쪽 `painted` 줄이 다른 색이다.
            for (i, pixel) in p.data.chunks_exact_mut(4).enumerate().filter(|(i, _)| i % 160 < 80) {
                pixel.copy_from_slice(if i / 160 < painted { &color } else { &[250, 250, 250, 255] });
            }
            p.gist()
        };
        let before = screen(0, MARK);
        assert!(!before.differs(&before) && !before.differs(&screen(25, MARK)) && before.differs(&screen(45, MARK)));
        assert!(!before.differs(&screen(90, [240, 245, 250, 255])), "a slight change of shade");
    }

    #[test]
    fn one_digit_is_enough_to_be_another_price() {
        // (100, 40) 에 숫자 하나 크기의 획, (300, 40) 에 1초마다 바뀌는 시계.
        let screen = |digit: usize, seconds: usize| {
            let mut p = Pixels::new(400, 100, [250, 250, 250, 255]);
            for (left, stroke) in [(100, digit), (300, seconds)] {
                for y in 40..52 {
                    let at = (y * 400 + left + stroke) * 4;
                    p.data[at..at + 8].fill(20);
                }
            }
            p
        };
        let asked = Still::new(screen(0, 0), &screen(0, 3));
        assert!(!asked.differs(&screen(0, 0)) && !asked.differs(&screen(0, 5)), "only the clock moved on");
        assert!(asked.differs(&screen(4, 0)), "the price is another");
        assert!(asked.differs(&Pixels::new(399, 100, MASK)));
        let all = Rect::new(0, 0, 400, 100);
        let half_hidden = screen(0, 0).keep_only(all, &[Rect::new(0, 0, 200, 100)]);
        assert!(!asked.differs(&half_hidden), "another window covers a part of it");
        let grey = Pixels::new(400, 100, MASK).nothing_hidden();
        assert!(asked.differs(&grey), "a grey page is not a hidden one");
        assert!(!screen(0, 0).gist().differs(&screen(4, 0).gist()), "too small for the rough look");
    }

    fn covered(regions: &[Rect]) -> i64 {
        regions.iter().map(|r| r.width() as i64 * r.height() as i64).sum()
    }

    #[test]
    fn subtract_leaves_disjoint_pieces_that_add_up() {
        let base = Rect::new(0, 0, 100, 80);
        for hole in [Rect::new(20, 10, 60, 50), Rect::new(-5, -5, 30, 30), Rect::new(90, 70, 200, 200), Rect::new(0, 0, 100, 80)] {
            let rest = base.subtract(&hole);
            let hit = base.intersect(&hole).map_or(0, |r| covered(&[r]));
            assert_eq!(covered(&rest) + hit, covered(&[base]), "{hole:?}");
            for (i, a) in rest.iter().enumerate() {
                assert!(a.intersect(&hole).is_none(), "{a:?} still overlaps {hole:?}");
                assert!(rest[i + 1..].iter().all(|b| a.intersect(b).is_none()), "pieces overlap");
            }
        }
        assert_eq!(base.subtract(&Rect::new(200, 200, 300, 300)), vec![base], "no overlap keeps the whole");
    }

    #[test]
    fn a_private_window_on_top_hides_the_allowed_one_beneath() {
        let screen = Rect::new(0, 0, 100, 100);
        let allowed = Rect::new(10, 10, 90, 90);
        let private = Rect::new(40, 40, 100, 100);
        let shown = visible_regions(screen, &[(private, false), (allowed, true), (screen, false)]);
        assert_eq!(covered(&shown), 76 * 76 - 48 * 48);
        assert!(shown.iter().all(|r| r.intersect(&private).is_none()), "{shown:?}");
    }

    #[test]
    fn a_window_hidden_behind_an_allowed_one_never_shows() {
        let screen = Rect::new(0, 0, 100, 100);
        let front = Rect::new(0, 0, 100, 60);
        let private = Rect::new(0, 30, 100, 100);
        let shown = visible_regions(screen, &[(front, true), (private, false), (screen, false)]);
        assert_eq!(shown, vec![front.inset(2)], "and the outermost pixels, where it would shine through, are left out");
    }

    #[test]
    fn nothing_is_shown_without_an_allowed_window() {
        let screen = Rect::new(0, 0, 100, 100);
        assert!(visible_regions(screen, &[]).is_empty(), "an unlisted screen stays hidden");
        assert!(visible_regions(screen, &[(screen, false)]).is_empty());
    }

    #[test]
    fn keep_only_paints_everything_else() {
        let area = Rect::new(-10, 5, 10, 25);
        let full = Pixels::new(20, 20, [1, 2, 3, 0xff]);
        let kept = full.keep_only(area, &[Rect::new(-10, 5, -5, 10), Rect::new(8, 20, 500, 500)]);
        assert_eq!(kept.pixel(0, 0), Some([1, 2, 3, 0xff]));
        assert_eq!(kept.pixel(4, 4), Some([1, 2, 3, 0xff]));
        assert_eq!(kept.pixel(5, 0), Some(MASK));
        assert_eq!(kept.pixel(0, 5), Some(MASK));
        assert_eq!(kept.pixel(19, 19), Some([1, 2, 3, 0xff]), "a region past the edge is clipped, not a panic");
        assert_eq!(kept.pixel(17, 14), Some(MASK));
        assert_eq!(kept.pixel(20, 0), None);
    }

    #[test]
    fn a_spot_is_cut_out_and_ringed_without_covering_it() {
        let area = Rect::new(-100, 50, 300, 350);
        let mut full = Pixels::new(400, 300, [9, 9, 9, 0xff]);
        full.data[(10 * 400 + 20) * 4] = 77; // 화면의 (-80, 60)
        let at = Point { x: -80, y: 60 };
        let part = around(at, area, 200, 100);
        assert_eq!(part, Rect::new(-100, 50, 100, 150), "pushed inside, not cut short");
        let mut spot = full.crop(area, part);
        assert_eq!((spot.width, spot.height), (200, 100));
        spot.ring(at.x - part.left, at.y - part.top);
        assert_eq!(spot.pixel(20, 10), Some([77, 9, 9, 0xff]), "what would be pressed still shows");
        assert_eq!(spot.pixel(20 + 23, 10), Some(MARK));
        assert_eq!(spot.pixel(20, 10 + 23), Some(MARK), "and the part of the ring past the edge is left out");
        assert_eq!(around(Point { x: 290, y: 340 }, area, 200, 100), Rect::new(100, 250, 300, 350));
        assert_eq!(around(at, area, 9000, 9000), area);
    }

    #[test]
    fn fit_shrinks_and_never_enlarges() {
        assert_eq!(fit(1920, 1080, 1568), (1568, 882));
        assert_eq!(fit(1080, 1920, 1568), (882, 1568));
        assert_eq!(fit(1024, 768, 1568), (1024, 768));
        assert_eq!(fit(4000, 1, 1000), (1000, 1), "a thin strip keeps one row");
        assert_eq!(fit(0, 0, 1000), (0, 0));
    }

    #[test]
    fn image_points_map_back_into_the_screen_area() {
        let view = View { area: Rect::new(-1920, 100, 0, 1180), width: 1568, height: 882 };
        let first = view.to_screen(0, 0).unwrap();
        let last = view.to_screen(1567, 881).unwrap();
        assert!(view.area.contains(first) && view.area.contains(last), "{first:?} {last:?}");
        assert_eq!(view.to_screen(784, 441).unwrap(), Point { x: -1920 + 960, y: 100 + 540 });
        assert_eq!(view.to_screen(1568, 0), None);
        assert_eq!(view.to_screen(-1, 0), None);
        let same = View { area: Rect::new(0, 0, 640, 480), width: 640, height: 480 };
        assert_eq!(same.to_screen(123, 45), Some(Point { x: 123, y: 45 }), "an unscaled image maps one to one");
    }
}

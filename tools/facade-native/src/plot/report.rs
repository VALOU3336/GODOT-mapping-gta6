//! What a run found and changed, as the JSON the Mapper reads.
use std::collections::BTreeSet;
use std::fmt::Write;

use super::Point;

#[derive(Debug, Clone)]
pub(super) struct Object {
    pub model: u32,
    pub name: String,
    pub position: Point,
    /// The id of the plan's row for a lowered object. For a kept one, the reason: `asked` by the plan;
    /// `edge` or `shared`, it crosses the edge and its model is a fragment or serves elsewhere;
    /// `far`, a far version whose other children stay; `alone`, a far version of nothing in any map;
    /// `interior`; `depth`, too high to go under the ground within the streaming box of its map;
    /// `unreadable`.
    pub note: String,
}

#[derive(Debug, Default)]
pub(super) struct Report {
    pub lowered: Vec<Object>,
    pub far: usize,
    /// The file, the model and how many of its faces were cut.
    pub cut: Vec<(String, String, usize)>,
    pub kept: Vec<Object>,
    pub primitives: usize,
    pub occluding_triangles: usize,
    pub occluding_boxes: usize,
    pub files: Vec<(String, usize)>,
    pub warnings: BTreeSet<(&'static str, String)>,
}

fn text(value: &str) -> String {
    let mut out = String::from("\"");
    for c in value.chars() {
        match c {
            '"' | '\\' => out.extend(['\\', c]),
            c if u32::from(c) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", u32::from(c));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn list<T>(rows: impl IntoIterator<Item = T>, write: impl FnMut(T) -> String) -> String {
    let rows: Vec<String> = rows.into_iter().map(write).collect();
    match rows.is_empty() {
        true => "[]".to_owned(),
        false => format!("[\n  {}\n ]", rows.join(",\n  ")),
    }
}

fn object(o: &Object, note: &str) -> String {
    let [x, y, z] = o.position;
    format!(
        "{{\"model\":\"{:08x}\",\"name\":{},\"x\":{x},\"y\":{y},\"z\":{z},\"{note}\":{}}}",
        o.model,
        text(&o.name),
        text(&o.note)
    )
}

impl Report {
    pub fn warn(&mut self, code: &'static str, detail: impl Into<String>) {
        self.warnings.insert((code, detail.into()));
    }

    pub fn json(&self) -> String {
        format!(
            "{{\"version\":1,\n \"lowered\":{},\n \"far\":{},\n \"cut\":{},\n \"kept\":{},\n \
             \"collisions\":{{\"primitives\":{}}},\n \
             \"occlusion\":{{\"triangles\":{},\"boxes\":{}}},\n \"files\":{},\n \"warnings\":{}}}\n",
            list(&self.lowered, |o| object(o, "plot")),
            self.far,
            list(&self.cut, |(file, name, faces)| {
                format!("{{\"file\":{},\"name\":{},\"faces\":{faces}}}", text(file), text(name))
            }),
            list(&self.kept, |o| object(o, "reason")),
            self.primitives,
            self.occluding_triangles,
            self.occluding_boxes,
            list(&self.files, |(name, size)| {
                format!("{{\"name\":{},\"size\":{size}}}", text(name))
            }),
            list(&self.warnings, |(code, detail)| {
                format!("{{\"code\":{},\"detail\":{}}}", text(code), text(detail))
            }),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_report_is_the_json_the_mapper_reads() {
        let mut report = Report {
            lowered: vec![Object {
                model: 0x07c1_ee2b,
                name: "a\"b\\".to_owned(),
                position: [-1.5, 2.0, 3.25],
                note: "lot".to_owned(),
            }],
            far: 2,
            files: vec![("x.zmap".to_owned(), 16)],
            ..Report::default()
        };
        report.warn("not_found", "K 00000001");
        report.warn("not_found", "K 00000001");
        let flat: String = report.json().split(['\n', ' ']).collect();
        assert_eq!(
            flat,
            "{\"version\":1,\"lowered\":[{\"model\":\"07c1ee2b\",\"name\":\"a\\\"b\\\\\",\"x\":-1.5,\
             \"y\":2,\"z\":3.25,\"plot\":\"lot\"}],\"far\":2,\"cut\":[],\"kept\":[],\
             \"collisions\":{\"primitives\":0},\"occlusion\":{\"triangles\":0,\"boxes\":0},\
             \"files\":[{\"name\":\"x.zmap\",\"size\":16}],\
             \"warnings\":[{\"code\":\"not_found\",\"detail\":\"K00000001\"}]}"
        );
    }
}

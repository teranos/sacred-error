//! 「[Opus 5.5] An Error in the shape of proto/sacred/error/v1/error.proto, read beside the one」
//! 「[Opus 5.5] before it. It leaves in the shape it arrived in, whole: a member this crate does」
//! 「[Opus 5.5] not read yet is still there.」

use std::fmt;
use std::panic::Location;

use serde::de::{self, DeserializeSeed, MapAccess, SeqAccess, Visitor};
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::{Map, Value};

use crate::end::End;
use crate::{Anchor, Code, Context, Error, Severity, Wire};

/// 「[Opus 5.5] One thing said, by whom, and from which line of code. Empty is not said.」
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
pub struct Link {
    #[serde(skip_serializing_if = "String::is_empty")]
    pub source: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub location: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub message: String,
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Given {
    members: Map<String, Value>,
    chain: Vec<Link>,
    before: Vec<Link>,
    passed: Vec<Link>,
}

/// 「[Opus 5.5] The members read in each shape: one that is there twice is refused.」
const READ_BEFORE: &[&str] = &[
    "id", "severity", "context", "title", "why", "code", "path", "trace", "raw", "at", "source",
    "ffi_call", "location", "js_stack", "raw_stderr", "requires_reload", "context.surface",
    "context.region", "context.anchor", "context.anchor.x", "context.anchor.y", "code.domain",
    "code.reason",
];
const READ: &[&str] = &[
    "id", "severity", "at", "code", "title", "surface", "chain", "before", "passed", "region",
    "anchor", "path", "raw", "call", "chain.source", "chain.location", "chain.message",
    "before.source", "before.location", "before.message", "passed.source", "passed.location",
    "passed.message", "code.domain", "code.reason", "anchor.x", "anchor.y",
];

impl<'de> Deserialize<'de> for Error {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let mut twice = Vec::new();
        let value = Tree { at: "", twice: &mut twice }.deserialize(d)?;
        let Value::Object(members) = value else {
            return Err(de::Error::custom("not a JSON object"));
        };
        let defined = !members.contains_key("context") && members.contains_key("surface");
        let read = if defined { READ } else { READ_BEFORE };
        if let Some(member) = twice.iter().find(|m| read.contains(&m.as_str())) {
            return Err(de::Error::custom(format!("{member} is there twice")));
        }
        if defined {
            return Error::of(members).map_err(de::Error::custom);
        }
        let w: Wire = serde_json::from_value(Value::Object(members)).map_err(de::Error::custom)?;
        match w.unmade() {
            Some(why) => Err(de::Error::custom(why)),
            None => Ok(Self { w: Box::new(w), given: None, end: End::new() }),
        }
    }
}

impl Serialize for Error {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        match &self.given {
            Some(given) => given.members.serialize(s),
            None => self.w.serialize(s),
        }
    }
}

impl Error {
    /// 「[Opus 5.5] Why: outermost first, root cause last. In the shape before, the why is one link.」
    #[must_use]
    pub fn chain(&self) -> Vec<Link> {
        if let Some(given) = &self.given {
            return given.chain.clone();
        }
        let link = Link {
            source: self.w.source.clone().unwrap_or_default(),
            location: self.w.location.clone().unwrap_or_default(),
            message: self.w.why.clone(),
        };
        if link == Link::default() {
            return Vec::new();
        }
        vec![link]
    }

    /// 「[Opus 5.5] What led up to it. The shape before does not say which of its trace came」
    /// 「[Opus 5.5] afterwards, so all of it is here.」
    #[must_use]
    pub fn before(&self) -> Vec<Link> {
        if let Some(given) = &self.given {
            return given.before.clone();
        }
        let line = |message: &String| Link { message: message.clone(), ..Link::default() };
        let mut lines: Vec<Link> = self.w.trace.iter().map(line).collect();
        if let Some(stderr) = self.w.raw_stderr.as_ref().filter(|s| !s.is_empty()) {
            lines.push(Link { source: "stderr".into(), ..line(stderr) });
        }
        if let Some(stack) = self.w.js_stack.as_ref().filter(|s| !s.is_empty()) {
            lines.push(Link { source: "js_stack".into(), ..line(stack) });
        }
        if !self.w.at.is_empty() && !a_time(&self.w.at) {
            lines.push(Link { source: "at".into(), ..line(&self.w.at) });
        }
        if self.w.requires_reload && self.w.code.is_some() {
            lines.push(Link { source: "requires_reload".into(), ..line(&"true".to_string()) });
        }
        lines
    }

    /// 「[Opus 5.5] Whether an Error of error.proto needs the reload: its code says so, or the link」
    /// 「[Opus 5.5] that stands in before of one with a code of its own.」
    pub(crate) fn reloads(&self) -> bool {
        self.given.as_ref().is_some_and(|given| {
            self.w.code == Some(Code::reload())
                || given.before.iter().any(|l| {
                    l.source == "requires_reload" && l.message == "true" && l.location.is_empty()
                })
        })
    }

    /// 「[Opus 5.5] Each layer it crossed afterwards.」
    #[must_use]
    pub fn passed(&self) -> Vec<Link> {
        self.given.as_ref().map(|g| g.passed.clone()).unwrap_or_default()
    }

    /// 「[Opus 5.5] The Error in the shape of error.proto, and itself when it is in it. What」
    /// 「[Opus 5.5] the shape has no field for stands in before.」
    pub fn defined(mut self) -> Self {
        if self.given.is_some() {
            return self;
        }
        let mut said = Map::new();
        said.insert("id".into(), self.w.id.clone().into());
        let severity = match self.w.severity {
            Severity::Info => "SEVERITY_INFO",
            Severity::Warn => "SEVERITY_WARN",
            Severity::Error => "SEVERITY_ERROR",
            Severity::Panic => "SEVERITY_PANIC",
        };
        said.insert("severity".into(), severity.into());
        if a_time(&self.w.at) {
            said.insert("at".into(), self.w.at.clone().into());
        }
        said.insert("title".into(), self.w.title.clone().into());
        said.insert("surface".into(), self.w.context.surface.clone().into());
        let code = self.w.code.clone().or_else(|| self.w.requires_reload.then(Code::reload));
        if let Some(code) = code {
            said.insert("code".into(), serde_json::json!({ "domain": code.domain, "reason": code.reason }));
        }
        for (name, list) in [("chain", self.chain()), ("before", self.before())] {
            if !list.is_empty() {
                said.insert(name.into(), serde_json::json!(list));
            }
        }
        for (name, word) in [
            ("region", &self.w.context.region),
            ("path", &self.w.path),
            ("raw", &self.w.raw),
            ("call", &self.w.ffi_call),
        ] {
            if let Some(word) = word.as_ref().filter(|w| name == "path" || name == "raw" || !w.is_empty()) {
                said.insert(name.into(), word.clone().into());
            }
        }
        let finite = |at: &Anchor| at.x.is_finite() && at.y.is_finite();
        if let Some(at) = self.w.context.anchor.filter(finite) {
            said.insert("anchor".into(), serde_json::json!({ "x": at.x, "y": at.y }));
        }
        // 「[Opus 5.6] The same Error in another shape: it ends once, as the one it was.」
        match Error::of(said) {
            Ok(mut same) => {
                std::mem::swap(&mut same.end, &mut self.end);
                self.end.leaves();
                same
            }
            Err(why) => {
                self.w.trace.push(format!("it was not put in the shape of error.proto: {why}"));
                self
            }
        }
    }

    pub(crate) fn hopped(mut self, caller: &Location<'_>, hop: String) -> Self {
        let link = Link { source: String::new(), location: caller.to_string(), message: hop };
        if let Some(given) = &mut self.given {
            let mut said = Map::new();
            said.insert("location".into(), link.location.clone().into());
            said.insert("message".into(), link.message.clone().into());
            match given.members.get_mut("passed") {
                Some(Value::Array(passed)) => passed.push(said.into()),
                _ => {
                    given.members.insert("passed".into(), vec![Value::Object(said)].into());
                }
            }
            self.w.trace.push(link.message.clone());
            given.passed.push(link);
        }
        self
    }

    pub(crate) fn place(&mut self, at: Anchor) {
        if let Some(given) = &mut self.given {
            given.members.insert("anchor".into(), serde_json::json!({ "x": at.x, "y": at.y }));
        }
    }

    fn of(members: Map<String, Value>) -> Result<Self, String> {
        let chain = links(&members, "chain")?;
        let before = links(&members, "before")?;
        let passed = links(&members, "passed")?;
        let severity = match text(&members, "severity")?.as_str() {
            "SEVERITY_INFO" => Severity::Info,
            "SEVERITY_WARN" => Severity::Warn,
            "SEVERITY_ERROR" => Severity::Error,
            "SEVERITY_PANIC" => Severity::Panic,
            _ => return Err("it has no severity".into()),
        };
        let at = optional(&members, "at")?;
        if at.as_ref().is_some_and(|at| !a_time(at)) {
            return Err("at is not a time".into());
        }
        let code = match inside(&members, "code")? {
            None => None,
            Some(code) => Some(Code { domain: text(code, "domain")?, reason: text(code, "reason")? }),
        };
        let anchor = match inside(&members, "anchor")? {
            None => None,
            Some(at) => Some(Anchor { x: number(at, "x")?, y: number(at, "y")? }),
        };
        let some = |name| text(&members, name).map(|s| Some(s).filter(|s| !s.is_empty()));
        let of_first = |said: fn(&Link) -> &String| chain.first().map(said).filter(|s| !s.is_empty()).cloned();
        let w = Wire {
            id: text(&members, "id")?,
            severity,
            context: Context { surface: text(&members, "surface")?, region: some("region")?, anchor },
            title: text(&members, "title")?,
            why: chain.iter().map(|l| l.message.as_str()).collect::<Vec<_>>().join(": "),
            code,
            path: optional(&members, "path")?,
            trace: before.iter().chain(&passed).map(|l| l.message.clone()).collect(),
            raw: optional(&members, "raw")?,
            at: at.unwrap_or_default(),
            source: of_first(|l| &l.source),
            ffi_call: some("call")?,
            location: of_first(|l| &l.location),
            js_stack: None,
            raw_stderr: None,
            requires_reload: false,
        };
        match w.unmade() {
            Some(why) => Err(why.into()),
            None => Ok(Self {
                w: Box::new(w),
                given: Some(Box::new(Given { members, chain, before, passed })),
                end: End::new(),
            }),
        }
    }
}

fn optional(from: &Map<String, Value>, name: &str) -> Result<Option<String>, String> {
    match from.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s.clone())),
        Some(_) => Err(format!("{name} is not a string")),
    }
}

fn text(from: &Map<String, Value>, name: &str) -> Result<String, String> {
    Ok(optional(from, name)?.unwrap_or_default())
}

fn number(from: &Map<String, Value>, name: &str) -> Result<f64, String> {
    match from.get(name) {
        None | Some(Value::Null) => Ok(0.0),
        Some(v) => v.as_f64().ok_or_else(|| "anchor needs numeric x and y".into()),
    }
}

fn inside<'a>(from: &'a Map<String, Value>, name: &str) -> Result<Option<&'a Map<String, Value>>, String> {
    match from.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::Object(members)) => Ok(Some(members)),
        Some(_) => Err(format!("{name} is not an object")),
    }
}

fn links(from: &Map<String, Value>, name: &str) -> Result<Vec<Link>, String> {
    let list = match from.get(name) {
        None | Some(Value::Null) => return Ok(Vec::new()),
        Some(Value::Array(list)) => list,
        Some(_) => return Err(format!("{name} is no list of links")),
    };
    list.iter()
        .map(|one| {
            let Value::Object(link) = one else {
                return Err(format!("{name} holds what is no link"));
            };
            Ok(Link {
                source: text(link, "source")?,
                location: text(link, "location")?,
                message: text(link, "message")?,
            })
        })
        .collect()
}

/// 「[Opus 5.5] A time as RFC 3339 writes one.」
fn a_time(s: &str) -> bool {
    let b = s.as_bytes();
    let shape = b"0000-00-00T00:00:00";
    let digit = |k: usize| b.get(k).is_some_and(u8::is_ascii_digit);
    if b.len() <= shape.len()
        || !shape.iter().enumerate().all(|(k, c)| if *c == b'0' { digit(k) } else { b[k] == *c })
    {
        return false;
    }
    let two = |k: usize| u32::from(b[k] - b'0') * 10 + u32::from(b[k + 1] - b'0');
    let year = two(0) * 100 + two(2);
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    let most = match two(5) {
        2 if leap => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        1..=12 => 31,
        _ => return false,
    };
    if two(8) < 1 || two(8) > most || two(11) > 23 || two(14) > 59 || two(17) > 59 {
        return false;
    }
    let mut k = shape.len();
    if b[k] == b'.' {
        k += 1;
        let from = k;
        while digit(k) {
            k += 1;
        }
        if k == from {
            return false;
        }
    }
    match b.get(k) {
        Some(b'Z') => k + 1 == b.len(),
        Some(b'+' | b'-') => {
            b.len() == k + 6
                && b[k + 3] == b':'
                && [1, 2, 4, 5].iter().all(|d| digit(k + d))
                && two(k + 1) <= 23
                && two(k + 4) <= 59
        }
        _ => false,
    }
}

/// 「[Opus 5.5] A value, with every member that is in its object twice. A map keeps the last of the」
/// 「[Opus 5.5] two, and a reader that took it would say what one of them did not.」
struct Tree<'a> {
    at: &'a str,
    twice: &'a mut Vec<String>,
}

impl<'de> DeserializeSeed<'de> for Tree<'_> {
    type Value = Value;
    fn deserialize<D: Deserializer<'de>>(self, d: D) -> Result<Value, D::Error> {
        d.deserialize_any(self)
    }
}

impl<'de> Visitor<'de> for Tree<'_> {
    type Value = Value;

    fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("a JSON value")
    }
    fn visit_bool<E>(self, v: bool) -> Result<Value, E> {
        Ok(v.into())
    }
    fn visit_i64<E>(self, v: i64) -> Result<Value, E> {
        Ok(v.into())
    }
    fn visit_u64<E>(self, v: u64) -> Result<Value, E> {
        Ok(v.into())
    }
    fn visit_f64<E>(self, v: f64) -> Result<Value, E> {
        Ok(v.into())
    }
    fn visit_str<E>(self, v: &str) -> Result<Value, E> {
        Ok(v.into())
    }
    fn visit_unit<E>(self) -> Result<Value, E> {
        Ok(Value::Null)
    }
    fn visit_none<E>(self) -> Result<Value, E> {
        Ok(Value::Null)
    }
    fn visit_some<D: Deserializer<'de>>(self, d: D) -> Result<Value, D::Error> {
        self.deserialize(d)
    }
    fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Value, A::Error> {
        let mut list = Vec::new();
        while let Some(v) = seq.next_element_seed(Tree { at: self.at, twice: self.twice })? {
            list.push(v);
        }
        Ok(list.into())
    }
    fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<Value, A::Error> {
        let mut members = Map::new();
        while let Some(name) = map.next_key::<String>()? {
            let at = if self.at.is_empty() { name.clone() } else { format!("{}.{name}", self.at) };
            let value = map.next_value_seed(Tree { at: &at, twice: self.twice })?;
            if members.insert(name, value).is_some() {
                self.twice.push(at);
            }
        }
        Ok(members.into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Origin;
    use std::fs;
    use std::path::Path;

    static HERE: Origin = Origin::new("here", String::new);

    fn held(kind: &str) -> Vec<(String, String)> {
        let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join("examples").join(kind);
        let files: Vec<_> = fs::read_dir(folder)
            .unwrap()
            .map(|f| f.unwrap().path())
            .map(|p| {
                let text = fs::read_to_string(&p).unwrap();
                let text = text.strip_suffix('\n').unwrap_or(&text).to_string();
                (p.file_name().unwrap().to_str().unwrap().to_string(), text)
            })
            .collect();
        assert!(!files.is_empty(), "no example was read");
        files
    }

    /// 「[Opus 5.5] An Error as error.proto has it, whichever shape it arrived in.」
    fn view(e: &Error) -> Value {
        let mut v = serde_json::json!({
            "id": e.id(), "title": e.title(), "surface": e.context().surface,
            "severity": format!("SEVERITY_{}", format!("{:?}", e.severity()).to_uppercase()),
        });
        if a_time(e.at()) {
            v["at"] = e.at().into();
        }
        if let Some(code) = e.code() {
            v["code"] = serde_json::to_value(code).unwrap();
        }
        for (name, list) in [("chain", e.chain()), ("before", e.before()), ("passed", e.passed())] {
            if !list.is_empty() {
                v[name] = serde_json::to_value(list).unwrap();
            }
        }
        if let Some(at) = e.context().anchor {
            v["anchor"] = Value::Object(Map::new());
            for (axis, n) in [("x", at.x), ("y", at.y)] {
                if n != 0.0 {
                    v["anchor"][axis] = n.into();
                }
            }
        }
        let region = e.context().region.as_deref();
        for (name, said) in [("region", region), ("path", e.path()), ("raw", e.raw()), ("call", e.ffi_call())] {
            if let Some(said) = said {
                v[name] = said.into();
            }
        }
        v
    }

    /// 「[Opus 5.5] With every number a float: 1 and 1.0 are one number in JSON.」
    fn floats(v: Value) -> Value {
        match v {
            Value::Number(n) => n.as_f64().unwrap().into(),
            Value::Array(list) => list.into_iter().map(floats).collect(),
            Value::Object(m) => m.into_iter().map(|(k, v)| (k, floats(v))).collect(),
            other => other,
        }
    }

    fn json(text: &str) -> Value {
        floats(serde_json::from_str(text).unwrap())
    }

    #[test]
    fn every_example_is_read_and_passed_on_whole() {
        let all = held("read");
        for (name, given) in &all {
            if name.ends_with(".reads.json") {
                continue;
            }
            let e: Error = serde_json::from_str(given).unwrap_or_else(|why| panic!("{name}: {why}"));
            let reads = name.replace(".json", ".reads.json");
            let reads = &all.iter().find(|(n, _)| *n == reads).unwrap().1;
            assert_eq!(floats(view(&e.clone().defined())), json(reads), "{name}");
            let crossed = serde_json::to_string(&e).unwrap();
            assert_eq!(json(&crossed), json(given), "{name}");

            let mut after = json(&serde_json::to_string(&e.clone().pass("one more hop")).unwrap());
            let mut was = json(given);
            let list = if name.starts_with("new-") { "passed" } else { "trace" };
            let Some(Value::Array(mut lines)) = after.as_object_mut().unwrap().remove(list) else {
                panic!("{name} took no hop")
            };
            let last = lines.pop().unwrap();
            assert_eq!(last.get("message").unwrap_or(&last), "one more hop");
            assert!(list == "trace" || last["location"].as_str().unwrap().contains("given.rs"));
            let before = was.as_object_mut().unwrap().remove(list).unwrap_or(Value::Array(Vec::new()));
            assert_eq!(Value::Array(lines), before, "{name}");
            assert_eq!(after, was, "{name}: a hop changed more than its line");

            let placed = e.clone().anchored(Anchor { x: 7.0, y: 8.0 });
            assert_eq!(placed.context().anchor, e.context().anchor.or(Some(Anchor { x: 7.0, y: 8.0 })));
            let again: Error = serde_json::from_str(&serde_json::to_string(&placed).unwrap()).unwrap();
            assert_eq!(again.context().anchor, placed.context().anchor, "{name}: its place did not cross");
        }
    }

    #[test]
    fn every_refused_example_is_kept_whole() {
        for (name, given) in held("refused").into_iter().chain(held("twice")) {
            let e = HERE.receive("peer", &given);
            assert_eq!(e.title(), "peer did not answer with an Error", "{name}");
            assert_eq!(e.raw(), Some(given.as_str()), "{name}");
        }
    }

    #[test]
    fn an_error_of_the_proto_crosses_a2a_whole() {
        let given = held("read").into_iter().find(|(n, _)| n == "new-full.json").unwrap().1;
        let e: Error = serde_json::from_str(&given).unwrap();
        let said = serde_json::to_string(&e.as_a2a().unwrap()).unwrap();
        let back = HERE.receive_a2a("peer", &said);
        assert_eq!(json(&serde_json::to_string(&back).unwrap()), json(&given));
    }

    #[test]
    // "The Error has one definition for every language"
    fn an_origin_makes_the_defined_shape() {
        static ON: Origin = Origin::new("on", || "2026-12-03T10:00:00Z".to_string());
        let what = || crate::What::new(Severity::Warn, "s", "t", "w");
        let made = ON.make(what());
        let on = serde_json::to_value(&made).unwrap();
        assert!(on.get("context").is_none());
        assert_eq!(on["severity"], "SEVERITY_WARN");
        assert_eq!(on["at"], "2026-12-03T10:00:00Z");
        assert_eq!((made.source(), made.why()), (Some("on"), "w"));
        assert!(made.location().unwrap().contains("given.rs"));
        let mut led = what();
        led.trace = vec!["asked S3".into()];
        assert_eq!(ON.make(led.clone()).before()[0].message, "asked S3");
        assert_eq!(HERE.make(led).trace(), ["asked S3"]);
        let mut dead = what();
        dead.requires_reload = true;
        assert!(ON.make(dead.clone()).requires_reload());
        dead.code = Some(Code::new("d", "R"));
        let coded = ON.make(dead);
        assert_eq!(coded.code(), Some(&Code::new("d", "R")));
        assert!(coded.requires_reload(), "a code of its own lost the reload");
        assert!(!made.requires_reload());
        let mut nowhere = what();
        nowhere.context.anchor = Some(Anchor { x: f64::INFINITY, y: 1.0 });
        assert_eq!(ON.make(nowhere).context().anchor, None);
    }

    #[test]
    fn a_time_is_a_time() {
        for yes in ["2026-12-03T10:00:00Z", "2024-02-29T23:59:59.123+01:00"] {
            assert!(a_time(yes), "{yes}");
        }
        for no in ["", "1", "2026-02-29T10:00:00Z", "2026-13-01T10:00:00Z", "2026-12-03T10:00:00", "2026-12-03T10:00:00.Z", "2026-12-03 10:00:00Z"] {
            assert!(!a_time(no), "{no}");
        }
    }
}

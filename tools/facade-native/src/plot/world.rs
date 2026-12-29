//! Every map of the archive: what stands in the plots, and which far version stands in for what.
//!
//! A far version is an entity or one instance of a prop list. Its children lie in other maps and
//! name it by the name of its map, its index there and, for a list, the instance.
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::sync::Mutex;

use or_io::gta6::map::{
    self, links, occluders,
    stream::{self, StreamLink, StreamMap},
    ArchetypeClass, MapBody,
};
use or_io::meta::binary::rbm::gta6::read_model;

use super::archive::{Store, MAP_DATA, MAP_TYPES};
use super::plan::{Original, Plan};
use super::shape::{self, object_stance, turned, Bounds, Pose, Stance, Volume};
use super::{Point, Result};

/// The instance of an element that is an entity.
pub(super) const ENTITY: usize = usize::MAX;
/// How far a named original may stand from the place the plan gives.
const SAME_PLACE: f32 = 0.02;
/// How far the far version of what an interior holds may stand from it, and beside the interior.
const SAME_CONTENT: f64 = 0.05;
const BESIDE_INTERIOR: f64 = 0.5;

/// One placed object: a map, an index over its entities then its prop lists, and an instance.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub(super) struct Element {
    /// The archive row of its map.
    pub map: usize,
    pub item: usize,
    pub one: usize,
}

/// What the plot reads of an archetype.
#[derive(Debug, Clone, Copy)]
pub(super) struct Archetype {
    pub lo: Point,
    pub hi: Point,
    /// 1 a fragment, 2 a drawable, 3 a drawable of a dictionary.
    pub asset: u32,
    /// The word of the file that holds the model.
    pub model: u64,
    pub interior: bool,
}

/// An element as it is placed.
#[derive(Debug, Clone, Copy)]
pub(super) struct Placed {
    pub word: u64,
    pub name: u32,
    pub position: Point,
    pub pose: Pose,
    pub interior: bool,
    /// Whether it stands in for other elements.
    pub far: bool,
}

struct Facts {
    name: u32,
    parents: Vec<u32>,
    /// The lowest point its streaming box reaches.
    floor: f32,
    occluders: Option<[Point; 2]>,
    near: Option<StreamMap>,
}

pub(super) struct World<'a> {
    pub store: &'a Store,
    archetypes: HashMap<u64, Archetype>,
    /// Where each interior holds something, in its own space.
    contents: HashMap<u64, Vec<Point>>,
    /// How many times each archetype is placed in the whole archive.
    placed: HashMap<u64, u32>,
    names: BTreeMap<usize, (u32, f32)>,
    by_name: HashMap<u32, Vec<usize>>,
    by_parent: HashMap<u32, Vec<usize>>,
    /// The maps that hide something, each with the box of its occluders.
    pub occluding: Vec<(usize, [Point; 2])>,
    maps: BTreeMap<usize, StreamMap>,
    children: BTreeMap<usize, Children>,
}

type Children = HashMap<(usize, usize), Vec<Element>>;

fn radius(a: &Archetype) -> f32 {
    let far = |i: usize| a.lo[i].abs().max(a.hi[i].abs());
    (0..3).map(|i| far(i).powi(2)).sum::<f32>().sqrt()
}

/// Whether a circle of the plan touches one of the plots' boxes.
fn reaches(boxes: &[[[f64; 2]; 2]], lo: [f32; 2], hi: [f32; 2], grown: f32) -> bool {
    boxes.iter().any(|[from, to]| {
        (0..2).all(|i| f64::from(lo[i] - grown) <= to[i] && f64::from(hi[i] + grown) >= from[i])
    })
}

fn origin(t: &[[f32; 4]; 3]) -> Point {
    [t[0][3], t[1][3], t[2][3]]
}

fn same_place(a: Point, b: Point) -> bool {
    a.iter().zip(b).all(|(a, b)| (a - b).abs() <= SAME_PLACE)
}

impl<'a> World<'a> {
    pub fn read(store: &'a Store, plan: &Plan) -> Result<Self> {
        let mut placed = HashMap::<u64, u32>::new();
        let mut archetypes = HashMap::new();
        let mut contents = HashMap::<u64, Vec<Point>>::new();
        for (_, (types, inside)) in store.each(&store.of_kind(MAP_TYPES), |_, body| {
            let model = read_model(&body.virtual_section, &body.physical)?;
            let MapBody::Types(types) = map::read(&model)? else {
                return Ok((Vec::new(), Vec::new()));
            };
            let interiors = types
                .archetypes
                .iter()
                .any(|a| a.class == ArchetypeClass::Interior);
            let inside = match interiors.then(|| links::read(&model)).transpose()? {
                Some(links::Links::Types(interiors)) => (interiors.iter())
                    .flat_map(|i| {
                        let sets = i.entity_sets.iter().flat_map(|set| &set.entities);
                        (i.entities.iter().chain(sets.map(|(_, entity)| entity)))
                            .map(|entity| (i.name_word, entity.archetype_word, entity.position))
                    })
                    .collect(),
                _ => Vec::new(),
            };
            let read = (types.archetypes.iter())
                .map(|a| {
                    let kept = Archetype {
                        lo: a.bb_min,
                        hi: a.bb_max,
                        asset: a.asset_type,
                        model: a.model_word(),
                        interior: a.class == ArchetypeClass::Interior,
                    };
                    (a.name_word, kept)
                })
                .collect::<Vec<_>>();
            Ok((read, inside))
        })? {
            archetypes.extend(types);
            for (interior, word, at) in inside {
                *placed.entry(word).or_default() += 1;
                contents.entry(interior).or_default().push(at);
            }
        }
        let boxes: Vec<_> = plan.plots.iter().map(Volume::reach).collect();
        let mut named = HashMap::<u32, Vec<Point>>::new();
        for original in plan.kept.iter().chain(&plan.deleted) {
            named
                .entry(original.model)
                .or_default()
                .push(original.position);
        }
        let placed = Mutex::new(placed);
        let read = store.each(&store.of_kind(MAP_DATA), |_, body| {
            let model = read_model(&body.virtual_section, &body.physical)?;
            let map = stream::read(&model)?;
            if let Ok(mut placed) = placed.lock() {
                let entities = map.entities.iter().map(|e| (e.archetype_word, 1));
                let lists =
                    (map.prop_lists.iter()).map(|l| (l.archetype_word, l.instances.len() as u32));
                for (word, times) in entities.chain(lists) {
                    *placed.entry(word).or_default() += times;
                }
            }
            let near = near(&map, &archetypes, &boxes, &named);
            Ok(Facts {
                name: map.name,
                parents: map.lod_parents.clone(),
                floor: map.streaming_extents.min[2],
                occluders: hiding_box(&occluders::read(&model)?),
                near: near.then_some(map),
            })
        })?;
        let mut world = Self {
            store,
            archetypes,
            contents,
            placed: placed.into_inner().map_err(|_| "Lecture interrompue")?,
            names: BTreeMap::new(),
            by_name: HashMap::new(),
            by_parent: HashMap::new(),
            occluding: Vec::new(),
            maps: BTreeMap::new(),
            children: BTreeMap::new(),
        };
        for (row, facts) in read {
            world.names.insert(row, (facts.name, facts.floor));
            world.by_name.entry(facts.name).or_default().push(row);
            for parent in facts.parents.iter().collect::<BTreeSet<_>>() {
                world.by_parent.entry(*parent).or_default().push(row);
            }
            world
                .occluding
                .extend(facts.occluders.map(|span| (row, span)));
            world.maps.extend(facts.near.map(|map| (row, map)));
        }
        Ok(world)
    }

    /// The lowest point the streaming box of `map` reaches.
    pub fn floor(&self, map: usize) -> f32 {
        self.names.get(&map).map_or(0.0, |(_, floor)| *floor)
    }

    pub fn times_placed(&self, word: u64) -> u32 {
        self.placed.get(&word).copied().unwrap_or(0)
    }

    pub fn archetype(&self, word: u64) -> Option<&Archetype> {
        self.archetypes.get(&word)
    }

    /// The elements of every map read so far that `keep` accepts, in order.
    pub fn elements(&self, mut keep: impl FnMut(&Placed) -> bool) -> Vec<Element> {
        (self.maps.keys())
            .flat_map(|&map| self.elements_of(map, &mut keep))
            .collect()
    }

    /// The elements of one map read so far that `keep` accepts, in order.
    fn elements_of(&self, map: usize, mut keep: impl FnMut(&Placed) -> bool) -> Vec<Element> {
        let mut found = Vec::new();
        let Some(body) = self.maps.get(&map) else {
            return found;
        };
        for item in 0..body.entities.len() + body.prop_lists.len() {
            let ones = match item.checked_sub(body.entities.len()) {
                None => ENTITY..=ENTITY,
                Some(list) => match body.prop_lists[list].instances.len() {
                    0 => continue,
                    count => 0..=count - 1,
                },
            };
            for one in ones {
                let element = Element { map, item, one };
                if self.placed(element).is_some_and(|p| keep(&p)) {
                    found.push(element);
                }
            }
        }
        found
    }

    pub fn placed(&self, element: Element) -> Option<Placed> {
        let map = self.maps.get(&element.map)?;
        let Some(list) = element.item.checked_sub(map.entities.len()) else {
            let e = map.entities.get(element.item)?;
            return Some(Placed {
                word: e.archetype_word,
                name: e.archetype_name,
                position: e.position,
                pose: turned(e.rotation, [e.scale_xy, e.scale_xy, e.scale_z], e.position),
                interior: e.interior,
                far: !matches!(e.lod_level, 0 | 5),
            });
        };
        let l = map.prop_lists.get(list)?;
        let t = l.instances.get(element.one)?;
        Some(Placed {
            word: l.archetype_word,
            name: l.archetype_name,
            position: origin(t),
            pose: std::array::from_fn(|row| match row {
                3 => origin(t).map(f64::from),
                _ => std::array::from_fn(|i| f64::from(t[row][i])),
            }),
            interior: false,
            far: !matches!(l.lod_level, 0 | 5),
        })
    }

    /// The oriented bounds of an element; `None` where its archetype is not known.
    pub fn bounds(&self, placed: &Placed) -> Option<Bounds> {
        let a = self.archetypes.get(&placed.word)?;
        Some(Bounds::new(&placed.pose, a.lo, a.hi))
    }

    /// How an element stands towards the plots, and the share of it inside; an unknown archetype is
    /// taken as a small thing standing at its origin.
    pub fn stance(&self, placed: &Placed, plots: &[Volume]) -> (Stance, f64) {
        let [x, y, z] = placed.position.map(f64::from);
        let small = Bounds {
            centre: [x, y, z + 0.3],
            half: [[0.05, 0.0, 0.0], [0.0, 0.05, 0.0], [0.0, 0.0, 0.3]],
        };
        object_stance(&self.bounds(placed).unwrap_or(small), plots)
    }

    /// Whether an element is a square of the game's land, which is ground wherever it lies.
    pub fn land(&self, placed: &Placed) -> bool {
        self.store
            .name(placed.word)
            .is_some_and(super::ground::land)
    }

    /// Whether an element stands in one of the plots by its foot.
    pub fn stands(&self, placed: &Placed, plots: &[Volume]) -> bool {
        (self.bounds(placed))
            .is_some_and(|b| shape::stands(&b, placed.position.map(f64::from), plots))
    }

    /// The far elements of the map of `interior` that nothing in any map stands for near by, and
    /// that show from afar what the interior holds.
    pub fn shown_from_afar(&mut self, interior: Element) -> Result<Vec<Element>> {
        let Some(room) = self.placed(interior) else {
            return Ok(Vec::new());
        };
        let bounds = self.bounds(&room);
        let held: Vec<_> = (self.contents.get(&room.word).into_iter().flatten())
            .map(|p| shape::placed(&room.pose, *p))
            .collect();
        let candidates = self.elements_of(interior.map, |p| {
            let at = p.position.map(f64::from);
            let same = |q: &[f64; 3]| (0..3).all(|i| (q[i] - at[i]).abs() <= SAME_CONTENT);
            p.far && (bounds.is_some_and(|b| b.holds(at, BESIDE_INTERIOR)) || held.iter().any(same))
        });
        let mut found = Vec::new();
        for element in candidates {
            if element != interior && self.alone(element)? {
                found.push(element);
            }
        }
        Ok(found)
    }

    /// Whether no element of any map has this far one as its far version.
    pub fn alone(&mut self, element: Element) -> Result<bool> {
        // Children may name the whole list without saying which instance.
        let list = Element {
            one: ENTITY,
            ..element
        };
        Ok(self.children(element)?.0.is_empty() && self.children(list)?.0.is_empty())
    }

    /// The elements each of `originals` names, in the same order.
    pub fn named(&self, originals: &[Original]) -> Vec<Vec<Element>> {
        let mut places = HashMap::<u32, Vec<(Point, Element)>>::new();
        for original in originals {
            places.entry(original.model).or_default();
        }
        for element in self.elements(|p| places.contains_key(&p.name)) {
            if let Some(p) = self.placed(element) {
                places
                    .entry(p.name)
                    .or_default()
                    .push((p.position, element));
            }
        }
        (originals.iter())
            .map(|o| {
                (places[&o.model].iter())
                    .filter(|(at, _)| same_place(*at, o.position))
                    .map(|(_, element)| *element)
                    .collect()
            })
            .collect()
    }

    /// The far version that stands in for `element`, its map read where it was not.
    pub fn parent(&mut self, element: Element) -> Result<Option<Element>> {
        let Some(map) = self.maps.get(&element.map) else {
            return Ok(None);
        };
        let Some((name, item, one)) = link(map, element) else {
            return Ok(None);
        };
        let row = match name {
            None => element.map,
            Some(name) => match self.by_name.get(&name).map(Vec::as_slice) {
                Some([row]) => *row,
                // No map, or several, has the name: nothing tells which one is meant.
                _ => return Ok(None),
            },
        };
        self.load(&[row])?;
        Ok(Some(self.settled(row, item, one)))
    }

    /// The only instance of a list may go unnamed.
    fn settled(&self, map: usize, item: usize, one: usize) -> Element {
        let list = (self.maps.get(&map))
            .and_then(|m| m.prop_lists.get(item.checked_sub(m.entities.len())?));
        let one = match list {
            None => ENTITY,
            Some(l) if one == ENTITY && l.instances.len() == 1 => 0,
            Some(_) => one,
        };
        Element { map, item, one }
    }

    fn load(&mut self, rows: &[usize]) -> Result<()> {
        let missing: Vec<usize> = (rows.iter().copied())
            .filter(|row| !self.maps.contains_key(row))
            .collect();
        let read = self.store.each(&missing, |_, body| {
            Ok(stream::from_sections(
                &body.virtual_section,
                &body.physical,
            )?)
        })?;
        self.maps.extend(read);
        Ok(())
    }

    /// Every element `parent` stands in for, and whether the archive holds as many as it states.
    pub fn children(&mut self, parent: Element) -> Result<(Vec<Element>, bool)> {
        if !self.children.contains_key(&parent.map) {
            let read = self.read_children(parent.map)?;
            self.children.insert(parent.map, read);
        }
        let found = (self.children[&parent.map].get(&(parent.item, parent.one)))
            .cloned()
            .unwrap_or_default();
        let stated = (self.maps.get(&parent.map))
            .and_then(|m| m.entities.get(parent.item))
            .map_or(0, |e| e.num_children as usize);
        let whole = !found.is_empty() && found.len() >= stated;
        Ok((found, whole))
    }

    fn read_children(&self, parent: usize) -> Result<Children> {
        let name = self.names.get(&parent).map(|(name, _)| *name);
        let mut rows = (name.and_then(|n| self.by_parent.get(&n)).cloned()).unwrap_or_default();
        rows.push(parent);
        rows.sort_unstable();
        rows.dedup();
        let mut children = Children::new();
        for (_, found) in self.store.each(&rows, |row, body| {
            let map = stream::from_sections(&body.virtual_section, &body.physical)?;
            Ok(links_to(&map, row, name, row == parent))
        })? {
            for (item, one, child) in found {
                let to = self.settled(parent, item, one);
                children.entry((to.item, to.one)).or_default().push(child);
            }
        }
        Ok(children)
    }
}

/// What a map that holds the parent named `name` is for `map`: each child with its parent's place.
fn links_to(
    map: &StreamMap,
    row: usize,
    name: Option<u32>,
    own: bool,
) -> Vec<(usize, usize, Element)> {
    let mut found = Vec::new();
    let mut follow = |child: Element| {
        if let Some((to, item, one)) = link(map, child) {
            if (to.is_none() && own) || (to.is_some() && to == name) {
                found.push((item, one, child));
            }
        }
    };
    for item in 0..map.entities.len() {
        follow(Element {
            map: row,
            item,
            one: ENTITY,
        });
    }
    for (list, l) in map.prop_lists.iter().enumerate() {
        for one in 0..l.instances.len() {
            follow(Element {
                map: row,
                item: map.entities.len() + list,
                one,
            });
        }
    }
    found
}

/// The link of an element: the name of the parent's map (`None` for its own), the index there and
/// the instance.
fn link(map: &StreamMap, element: Element) -> Option<(Option<u32>, usize, usize)> {
    let instance = |l: &StreamLink| l.instance.map_or(ENTITY, usize::from);
    let (link, one) = match element.item.checked_sub(map.entities.len()) {
        None => {
            let link = map.entities.get(element.item)?.parent.as_ref()?;
            (link, instance(link))
        }
        Some(list) => {
            let l = map.prop_lists.get(list)?;
            let link = l.parent.as_ref()?;
            let own = l.parent_instances.get(element.one);
            (link, own.map_or(instance(link), |one| usize::from(*one)))
        }
    };
    let name = match link.map {
        Some(selector) => Some(*map.lod_parents.get(usize::from(selector))?),
        None => None,
    };
    Some((name, usize::from(link.index), one))
}

fn near(
    map: &StreamMap,
    archetypes: &HashMap<u64, Archetype>,
    boxes: &[[[f64; 2]; 2]],
    named: &HashMap<u32, Vec<Point>>,
) -> bool {
    let asked = |name: u32, p: Point| {
        named
            .get(&name)
            .is_some_and(|places| places.iter().any(|q| same_place(p, *q)))
    };
    let reach = |word: u64| archetypes.get(&word).map_or(1.0, radius);
    let flat = |p: Point| [p[0], p[1]];
    map.entities.iter().any(|e| {
        let grown = reach(e.archetype_word) * e.scale_xy.abs().max(e.scale_z.abs());
        reaches(boxes, flat(e.position), flat(e.position), grown)
            || asked(e.archetype_name, e.position)
    }) || map.prop_lists.iter().any(|l| {
        let radius = reach(l.archetype_word);
        let named = named.contains_key(&l.archetype_name);
        l.instances.iter().any(|t| {
            let p = origin(t);
            // An instance may enlarge its model: its axes carry the scale.
            let scale = t.iter().map(|r| r[..3].iter().map(|v| v * v).sum::<f32>());
            let grown = radius * scale.fold(0.0, f32::max).sqrt();
            reaches(boxes, flat(p), flat(p), grown) || (named && asked(l.archetype_name, p))
        })
    })
}

fn hiding_box(found: &occluders::MapOccluders) -> Option<[Point; 2]> {
    let boxes = found.boxes.iter().flat_map(|b| &b.corners);
    let models = found.models.iter().flat_map(|m| &m.vertices);
    boxes.chain(models).fold(None, |span, p| {
        let [lo, hi] = span.unwrap_or([*p, *p]);
        Some([
            std::array::from_fn(|i| lo[i].min(p[i])),
            std::array::from_fn(|i| hi[i].max(p[i])),
        ])
    })
}

/// Which elements go: `asked` and every far version all of whose children go, level after level.
/// The parents seen on the way that keep a child are returned second.
pub(super) fn climb<E>(
    asked: impl IntoIterator<Item = Element>,
    mut parent: impl FnMut(Element) -> std::result::Result<Option<Element>, E>,
    mut children: impl FnMut(Element) -> std::result::Result<(Vec<Element>, bool), E>,
) -> std::result::Result<(BTreeSet<Element>, BTreeSet<Element>), E> {
    let mut gone: BTreeSet<Element> = asked.into_iter().collect();
    let mut waiting = BTreeSet::new();
    let mut fresh: Vec<Element> = gone.iter().copied().collect();
    while !fresh.is_empty() {
        for element in std::mem::take(&mut fresh) {
            waiting.extend(parent(element)?.filter(|p| !gone.contains(p)));
        }
        for &candidate in &waiting {
            let (held, whole) = children(candidate)?;
            if whole && held.iter().all(|child| gone.contains(child)) {
                fresh.push(candidate);
            }
        }
        for element in &fresh {
            waiting.remove(element);
            gone.insert(*element);
        }
    }
    Ok((gone, waiting))
}

#[cfg(test)]
mod tests {
    use super::*;
    use or_io::gta6::map::{stream::StreamEntity, Aabb};
    use std::convert::Infallible;

    fn element(map: usize, item: usize) -> Element {
        Element {
            map,
            item,
            one: ENTITY,
        }
    }

    /// Follows `climb` over a tree given as (child, parent) pairs; `short` names parents that state
    /// more children than were found.
    fn removed(
        pairs: &[(Element, Element)],
        short: &[Element],
        asked: &[Element],
    ) -> (Vec<Element>, Vec<Element>) {
        let up: HashMap<_, _> = pairs.iter().copied().collect();
        let (gone, kept) = climb::<Infallible>(
            asked.iter().copied(),
            |e| Ok(up.get(&e).copied()),
            |p| {
                let held: Vec<_> = pairs
                    .iter()
                    .filter(|(_, to)| *to == p)
                    .map(|(c, _)| *c)
                    .collect();
                Ok((held, !short.contains(&p)))
            },
        )
        .unwrap();
        (gone.into_iter().collect(), kept.into_iter().collect())
    }

    #[test]
    fn a_parent_goes_only_once_all_its_children_do_at_every_level() {
        let (a, b, c) = (element(0, 0), element(0, 1), element(0, 2));
        let (low, other, far) = (element(1, 0), element(1, 1), element(2, 0));
        let pairs = [(a, low), (b, low), (c, other), (low, far), (other, far)];
        assert_eq!(removed(&pairs, &[], &[a]), (vec![a], vec![low]));
        assert_eq!(removed(&pairs, &[], &[a, b]), (vec![a, b, low], vec![far]));
        assert_eq!(
            removed(&pairs, &[], &[a, b, c]).0,
            vec![a, b, c, low, other, far]
        );
        assert_eq!(removed(&pairs, &[], &[a, b, c]).1, vec![]);
    }

    #[test]
    fn a_parent_that_states_a_child_nobody_found_stays() {
        let (a, low) = (element(0, 0), element(1, 0));
        assert_eq!(removed(&[(a, low)], &[low], &[a]), (vec![a], vec![low]));
    }

    fn map(parents: &[u32], entities: Vec<StreamEntity>) -> StreamMap {
        let none = Aabb {
            min: [0.0; 3],
            max: [0.0; 3],
        };
        StreamMap {
            name: 1,
            block: 0,
            parent: 0,
            flags: 0,
            content_flags: 0,
            streaming_extents: none,
            entities_extents: none,
            lod_parents: parents.to_vec(),
            entities,
            prop_lists: Vec::new(),
            grass_lists: 0,
            grass: Vec::new(),
        }
    }

    fn entity(parent: Option<StreamLink>) -> StreamEntity {
        StreamEntity {
            archetype_word: 7,
            archetype_name: 7,
            position: [0.0; 3],
            rotation: [0.0, 0.0, 0.0, 1.0],
            scale_xy: 1.0,
            scale_z: 1.0,
            lod_dist: -1.0,
            child_lod_dist: 0.0,
            num_children: 0,
            lod_level: 0,
            flags: 0,
            interior: false,
            parent,
        }
    }

    #[test]
    fn a_link_names_its_map_its_index_and_its_instance() {
        let to = |map, instance| {
            Some(StreamLink {
                map,
                index: 4,
                instance,
            })
        };
        let body = map(
            &[50, 60],
            vec![
                entity(None),
                entity(to(Some(1), Some(3))),
                entity(to(None, None)),
            ],
        );
        assert_eq!(link(&body, element(0, 0)), None);
        assert_eq!(link(&body, element(0, 1)), Some((Some(60), 4, 3)));
        assert_eq!(link(&body, element(0, 2)), Some((None, 4, ENTITY)));
        assert_eq!(links_to(&body, 9, Some(60), false), [(4, 3, element(9, 1))]);
        assert_eq!(
            links_to(&body, 9, Some(1), true),
            [(4, ENTITY, element(9, 2))]
        );
    }
}

//! The plan the Mapper writes: plots to clear, originals to keep, originals it removes and volumes
//! its own props fill.
use super::shape::Volume;
use super::{Point, Result};

const HEADER: &str = "MAPPER_PLOT\t1";
const MAX_PLOTS: usize = 64;
const MAX_KEPT: usize = 4096;
const MAX_DELETED: usize = 8192;
const MAX_FILLED: usize = 8192;
const MAX_BYTES: usize = 8 << 20;
/// Past this a coordinate is no place of the map.
const FAR: f64 = 100_000.0;

/// An original named by its archetype's 32-bit name and its place.
#[derive(Debug, Clone, PartialEq)]
pub(super) struct Original {
    /// The row's id; empty for a kept original, which has none.
    pub id: String,
    pub model: u32,
    pub position: Point,
}

#[derive(Debug, Default, PartialEq)]
pub(super) struct Plan {
    pub plots: Vec<Volume>,
    pub kept: Vec<Original>,
    pub deleted: Vec<Original>,
    pub filled: Vec<Volume>,
}

impl Plan {
    pub fn parse(text: &str) -> Result<Self> {
        if text.len() > MAX_BYTES {
            return Err("Plan de parcelle trop long".into());
        }
        let mut lines = text.split('\n');
        if lines.next() != Some(HEADER) {
            return Err(
                "Plan de parcelle inconnu : la première ligne doit être MAPPER_PLOT 1".into(),
            );
        }
        let mut plan = Self::default();
        let mut rest = lines.enumerate().peekable();
        while let Some((index, line)) = rest.next() {
            if line.is_empty() && rest.peek().is_none() {
                break;
            }
            plan.row(line)
                .map_err(|why| format!("Plan de parcelle, ligne {} : {why}", index + 2))?;
        }
        Ok(plan)
    }

    fn row(&mut self, line: &str) -> Result<()> {
        let fields: Vec<&str> = line.split('\t').collect();
        match fields.as_slice() {
            ["Z", id, values @ ..] => push(&mut self.plots, volume(id, values)?, MAX_PLOTS),
            ["V", id, values @ ..] => {
                push(&mut self.filled, volume(id, values)?.filled(), MAX_FILLED)
            }
            ["K", model, x, y, z] => {
                push(&mut self.kept, original("", model, [x, y, z])?, MAX_KEPT)
            }
            ["D", id, model, x, y, z] => {
                name(id)?;
                push(
                    &mut self.deleted,
                    original(id, model, [x, y, z])?,
                    MAX_DELETED,
                )
            }
            _ => Err("rangée inconnue ou incomplète".into()),
        }
    }
}

fn push<T>(rows: &mut Vec<T>, row: T, most: usize) -> Result<()> {
    if rows.len() == most {
        return Err(format!("plus de {most} rangées de ce type").into());
    }
    rows.push(row);
    Ok(())
}

fn name(id: &str) -> Result<()> {
    let plain = |c: u8| c.is_ascii_alphanumeric() || c == b'_' || c == b'-';
    if id.is_empty() || id.len() > 64 || !id.bytes().all(plain) {
        return Err("identifiant invalide".into());
    }
    Ok(())
}

fn number(text: &str) -> Result<f64> {
    let value: f64 = text.parse().map_err(|_| "nombre illisible")?;
    if !value.is_finite() || value.abs() > FAR {
        return Err("nombre hors limites".into());
    }
    Ok(value)
}

fn volume(id: &str, values: &[&str]) -> Result<Volume> {
    name(id)?;
    let values: [&str; 7] = values
        .try_into()
        .map_err(|_| "un volume demande sept nombres")?;
    let mut read = [0.0; 7];
    for (slot, text) in read.iter_mut().zip(values) {
        *slot = number(text)?;
    }
    if read[3] <= read[2] {
        return Err("le haut du volume est sous son bas".into());
    }
    if read[5..].iter().any(|half| !(0.05..=250.0).contains(half)) {
        return Err("les demi-côtés vont de 0,05 à 250 m".into());
    }
    Ok(Volume::new(id, read))
}

fn original(id: &str, model: &str, position: [&str; 3]) -> Result<Original> {
    if model.len() != 8 || !model.bytes().all(|c| c.is_ascii_hexdigit()) {
        return Err("un modèle s’écrit sur huit chiffres hexadécimaux".into());
    }
    let mut place = [0.0; 3];
    for (slot, text) in place.iter_mut().zip(position) {
        *slot = number(text)? as f32;
    }
    Ok(Original {
        id: id.to_owned(),
        model: u32::from_str_radix(model, 16)?,
        position: place,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn refused(rows: &str) -> String {
        Plan::parse(&format!("{HEADER}\n{rows}"))
            .unwrap_err()
            .to_string()
    }

    #[test]
    fn a_plan_reads_each_kind_of_row() {
        let plan = Plan::parse(
            "MAPPER_PLOT\t1\nZ\tlot-1\t-576.44\t1179.57\t1.99\t12\t-48.6\t8.3\t10\n\
             K\t07c1ee2b\t1\t2\t3\nD\tprop_2\tC1540BA1\t-1.5\t2\t3\nV\tv\t0\t0\t0\t1\t0\t0.05\t250\n",
        )
        .unwrap();
        assert_eq!((plan.plots.len(), plan.filled.len()), (1, 1));
        assert_eq!(plan.plots[0].id, "lot-1");
        assert_eq!(plan.kept[0].model, 0x07c1_ee2b);
        assert_eq!(plan.deleted[0].id, "prop_2");
        assert_eq!(plan.deleted[0].position, [-1.5, 2.0, 3.0]);
        assert_eq!(Plan::parse(HEADER).unwrap(), Plan::default());
    }

    #[test]
    fn anything_else_is_refused_with_its_line() {
        assert!(Plan::parse("MAPPER_PLOT\t2\n").is_err());
        assert!(Plan::parse("MAPPER_PLOT\t1\r\n").is_err());
        assert!(refused("Z\ta\t0\t0\t0\t1\t0\t1\t1\nX\n").contains("ligne 3"));
        for row in [
            "Z\ta b\t0\t0\t0\t1\t0\t1\t1",
            "Z\t../a\t0\t0\t0\t1\t0\t1\t1",
            "Z\ta\t0\t0\t0\t1\t0\t1",
            "Z\ta\t0\t0\t0\t1\t0\t1\t1\t1",
            "Z\ta\tnan\t0\t0\t1\t0\t1\t1",
            "Z\ta\tinf\t0\t0\t1\t0\t1\t1",
            "Z\ta\t0\t0\t1\t1\t0\t1\t1",
            "Z\ta\t0\t0\t0\t1\t0\t0.01\t1",
            "V\ta\t0\t0\t0\t1\t0\t1\t251",
            "K\t7c1ee2b\t0\t0\t0",
            "K\t+7c1ee2b\t0\t0\t0",
            "D\ta\t07c1ee2b\t0\t0",
            "",
            "\n",
        ] {
            assert!(
                Plan::parse(&format!("{HEADER}\n{row}\nK\t07c1ee2b\t1\t2\t3")).is_err(),
                "{row:?}"
            );
        }
        assert!(
            refused(&format!("Z\t{}\t0\t0\t0\t1\t0\t1\t1", "a".repeat(65))).contains("identifiant")
        );
    }

    #[test]
    fn the_number_of_rows_is_bounded() {
        let rows = |n: usize| "Z\ta\t0\t0\t0\t1\t0\t1\t1\n".repeat(n);
        assert_eq!(
            Plan::parse(&format!("{HEADER}\n{}", rows(64)))
                .unwrap()
                .plots
                .len(),
            64
        );
        assert!(refused(&rows(65)).contains("ligne 66"));
        assert!(refused(&"K\t07c1ee2b\t1\t2\t3\n".repeat(4097)).contains("4096"));
    }
}

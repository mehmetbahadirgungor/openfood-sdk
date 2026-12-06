use std::{borrow::Cow, fmt, str::FromStr};

use serde::{Deserialize, Deserializer, Serialize, de};
use thiserror::Error;

/// An immutable measurement unit. Unfamiliar and provider-specific codes are
/// retained as supplied.
#[derive(Clone, Debug, Eq, Hash, Ord, PartialEq, PartialOrd, Serialize)]
#[serde(transparent)]
pub struct Unit(Cow<'static, str>);

/// Invalid unit codes and unsupported or unrepresentable conversions.
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum UnitError {
    #[error("a unit code must be nonempty, unpadded, and free of control characters")]
    InvalidCode,
    #[error("a measurement must be finite")]
    NonFiniteValue,
    #[error("no conversion rule from {from} to {to}")]
    IncompatibleUnits { from: Unit, to: Unit },
    #[error("the converted measurement is outside the representable range")]
    UnrepresentableValue,
}

impl Unit {
    pub const KILOGRAM: Self = Self(Cow::Borrowed("kg"));
    pub const GRAM: Self = Self(Cow::Borrowed("g"));
    pub const MILLIGRAM: Self = Self(Cow::Borrowed("mg"));
    pub const MICROGRAM: Self = Self(Cow::Borrowed("µg"));
    pub const LITER: Self = Self(Cow::Borrowed("L"));
    pub const MILLILITER: Self = Self(Cow::Borrowed("mL"));
    pub const KILOCALORIE: Self = Self(Cow::Borrowed("kcal"));
    pub const KILOJOULE: Self = Self(Cow::Borrowed("kJ"));
    pub const INTERNATIONAL_UNIT: Self = Self(Cow::Borrowed("IU"));

    pub fn new(code: impl Into<String>) -> Result<Self, UnitError> {
        let code = code.into();
        if code.is_empty() || code.trim() != code || code.chars().any(char::is_control) {
            return Err(UnitError::InvalidCode);
        }
        Ok(Self(Cow::Owned(code)))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// Whether this quantity can be expressed in the target unit without
    /// additional context such as density or nutrient form.
    pub fn can_convert_to(&self, to: &Self) -> bool {
        self.conversion_scales(to).is_some()
    }

    pub fn convert(&self, value: f64, to: &Self) -> Result<f64, UnitError> {
        if !value.is_finite() {
            return Err(UnitError::NonFiniteValue);
        }
        let (from_factor, to_factor) =
            self.conversion_scales(to)
                .ok_or_else(|| UnitError::IncompatibleUnits {
                    from: self.clone(),
                    to: to.clone(),
                })?;
        if from_factor == to_factor {
            return Ok(if value == 0.0 { 0.0 } else { value });
        }
        if from_factor > to_factor {
            scale(value, from_factor / to_factor)
        } else {
            divide(value, to_factor / from_factor)
        }
    }

    fn conversion_scales(&self, to: &Self) -> Option<(f64, f64)> {
        if self == to {
            return Some((1.0, 1.0));
        }
        let (from_dimension, from_factor) = self.conversion_scale()?;
        let (to_dimension, to_factor) = to.conversion_scale()?;
        (from_dimension == to_dimension).then_some((from_factor, to_factor))
    }

    fn conversion_scale(&self) -> Option<(Dimension, f64)> {
        Some(match self.as_str() {
            "kg" => (Dimension::Mass, 1_000_000_000.0),
            "g" => (Dimension::Mass, 1_000_000.0),
            "mg" => (Dimension::Mass, 1_000.0),
            "µg" | "\u{03bc}g" => (Dimension::Mass, 1.0),
            "L" => (Dimension::Volume, 1_000.0),
            "mL" => (Dimension::Volume, 1.0),
            "kcal" => (Dimension::Energy, 4.184),
            "kJ" => (Dimension::Energy, 1.0),
            _ => return None,
        })
    }
}

#[derive(PartialEq, Eq)]
enum Dimension {
    Mass,
    Volume,
    Energy,
}

pub(crate) fn scale(value: f64, factor: f64) -> Result<f64, UnitError> {
    let result = value * factor;
    if !result.is_finite() || (result == 0.0 && value != 0.0 && factor != 0.0) {
        return Err(UnitError::UnrepresentableValue);
    }
    Ok(if result == 0.0 { 0.0 } else { result })
}

fn divide(value: f64, divisor: f64) -> Result<f64, UnitError> {
    let result = value / divisor;
    if !result.is_finite() || (result == 0.0 && value != 0.0) {
        return Err(UnitError::UnrepresentableValue);
    }
    Ok(if result == 0.0 { 0.0 } else { result })
}

impl AsRef<str> for Unit {
    fn as_ref(&self) -> &str {
        self.as_str()
    }
}

impl fmt::Display for Unit {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

impl FromStr for Unit {
    type Err = UnitError;

    fn from_str(code: &str) -> Result<Self, Self::Err> {
        Self::new(code)
    }
}

impl<'de> Deserialize<'de> for Unit {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        Self::new(String::deserialize(deserializer)?).map_err(de::Error::custom)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_open_codes_and_equal_values() {
        let gram: Unit = "g".parse().unwrap();
        assert_eq!(gram, Unit::GRAM);
        assert_eq!(gram.as_ref(), "g");
        assert_eq!(gram.to_string(), "g");

        let custom = Unit::new("provider:fl oz").unwrap();
        assert_eq!(custom.as_str(), "provider:fl oz");
        assert_eq!(
            serde_json::to_string(&custom).unwrap(),
            "\"provider:fl oz\""
        );
        assert_eq!(
            serde_json::from_str::<Unit>("\"provider:fl oz\"").unwrap(),
            custom
        );
        assert_eq!(
            serde_json::from_str::<Unit>("\"µg\"").unwrap(),
            Unit::MICROGRAM
        );
    }

    #[test]
    fn rejects_malformed_codes_from_constructors_and_json() {
        for invalid in ["", " ", " g", "g\n", "x\0z", "x\u{007f}z"] {
            assert_eq!(Unit::new(invalid), Err(UnitError::InvalidCode));
            let json = serde_json::to_string(invalid).unwrap();
            assert!(serde_json::from_str::<Unit>(&json).is_err());
        }
        assert!(serde_json::from_str::<Unit>("12").is_err());
    }

    #[test]
    fn converts_known_dimensions_and_identical_codes() {
        for (from, value, to, expected) in [
            (Unit::GRAM, 0.03, Unit::MILLIGRAM, 30.0),
            (Unit::KILOGRAM, 2.0, Unit::GRAM, 2_000.0),
            (Unit::MICROGRAM, 2_000.0, Unit::MILLIGRAM, 2.0),
            (Unit::LITER, 0.5, Unit::MILLILITER, 500.0),
            (Unit::KILOCALORIE, 1.0, Unit::KILOJOULE, 4.184),
            (Unit::INTERNATIONAL_UNIT, 1.0, Unit::INTERNATIONAL_UNIT, 1.0),
            (Unit::MICROGRAM, 1_900_000_000.0, Unit::KILOGRAM, 1.9),
            (
                Unit::new("\u{03bc}g").unwrap(),
                2_000.0,
                Unit::MILLIGRAM,
                2.0,
            ),
            (
                Unit::new("slice").unwrap(),
                3.0,
                Unit::new("slice").unwrap(),
                3.0,
            ),
        ] {
            assert!(from.can_convert_to(&to));
            assert_eq!(from.convert(value, &to), Ok(expected));
        }
        assert!(
            Unit::new("\u{03bc}g")
                .unwrap()
                .can_convert_to(&Unit::MICROGRAM)
        );
        assert_eq!(
            Unit::GRAM
                .convert(-0.0, &Unit::MILLIGRAM)
                .map(f64::is_sign_positive),
            Ok(true)
        );
    }

    #[test]
    fn rejects_unknown_rules_and_nonrepresentable_measurements() {
        for (from, to) in [
            (Unit::GRAM, Unit::MILLILITER),
            (Unit::GRAM, Unit::KILOJOULE),
            (Unit::INTERNATIONAL_UNIT, Unit::MICROGRAM),
            (Unit::new("slice").unwrap(), Unit::new("scoop").unwrap()),
            (Unit::GRAM, Unit::new("slice").unwrap()),
        ] {
            assert!(!from.can_convert_to(&to));
            assert_eq!(
                from.convert(0.0, &to),
                Err(UnitError::IncompatibleUnits { from, to })
            );
        }
        assert_eq!(
            Unit::GRAM.convert(f64::NAN, &Unit::GRAM),
            Err(UnitError::NonFiniteValue)
        );
        assert_eq!(
            Unit::GRAM.convert(f64::MAX, &Unit::MILLIGRAM),
            Err(UnitError::UnrepresentableValue)
        );
        assert_eq!(
            Unit::MICROGRAM.convert(f64::from_bits(1), &Unit::GRAM),
            Err(UnitError::UnrepresentableValue)
        );
    }
}

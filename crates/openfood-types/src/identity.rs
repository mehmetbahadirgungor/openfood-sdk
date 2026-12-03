use std::{fmt, str::FromStr};

use serde::{Deserialize, Serialize};

/// A GS1 Global Trade Item Number, stored in its 14-digit representation.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(try_from = "String")]
pub struct Gtin(Box<str>);

impl Gtin {
    /// Accept a full GTIN-8, GTIN-12, GTIN-13 or GTIN-14 including its check digit.
    pub fn parse(value: &str) -> Result<Self, ModelError> {
        if !matches!(value.len(), 8 | 12 | 13 | 14)
            || !value.bytes().all(|digit| digit.is_ascii_digit())
            || value.bytes().all(|digit| digit == b'0')
        {
            return Err(ModelError::InvalidGtin);
        }

        let checksum: u32 = value
            .bytes()
            .rev()
            .enumerate()
            .map(|(index, digit)| u32::from(digit - b'0') * if index % 2 == 0 { 1 } else { 3 })
            .sum();
        if !checksum.is_multiple_of(10) {
            return Err(ModelError::InvalidGtin);
        }

        Ok(Self(format!("{value:0>14}").into_boxed_str()))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Display for Gtin {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

impl FromStr for Gtin {
    type Err = ModelError;

    fn from_str(value: &str) -> Result<Self, ModelError> {
        Self::parse(value)
    }
}

impl TryFrom<String> for Gtin {
    type Error = ModelError;

    fn try_from(value: String) -> Result<Self, ModelError> {
        Self::parse(&value)
    }
}

/// Identifies a source record by the pair `(provider_id, external_id)`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "IdentityInput")]
pub struct FoodIdentity {
    provider_id: String,
    external_id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    gtin: Option<Gtin>,
}

impl FoodIdentity {
    pub fn new(
        provider_id: impl Into<String>,
        external_id: impl Into<String>,
        gtin: Option<Gtin>,
    ) -> Result<Self, ModelError> {
        let provider_id = provider_id.into();
        Self::validate_provider_id(&provider_id)?;
        Ok(Self {
            provider_id,
            external_id: required_text(external_id.into(), "external_id")?,
            gtin,
        })
    }

    pub fn provider_id(&self) -> &str {
        &self.provider_id
    }

    pub fn validate_provider_id(id: &str) -> Result<(), ModelError> {
        if !is_valid_text(id) {
            return Err(ModelError::InvalidText("provider_id"));
        }
        Ok(())
    }

    pub fn external_id(&self) -> &str {
        &self.external_id
    }

    pub fn gtin(&self) -> Option<&Gtin> {
        self.gtin.as_ref()
    }
}

#[derive(Deserialize)]
struct IdentityInput {
    provider_id: String,
    external_id: String,
    gtin: Option<Gtin>,
}

impl TryFrom<IdentityInput> for FoodIdentity {
    type Error = ModelError;

    fn try_from(input: IdentityInput) -> Result<Self, ModelError> {
        Self::new(input.provider_id, input.external_id, input.gtin)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum ModelError {
    #[error("GTIN must be a nonzero 8-, 12-, 13-, or 14-digit number with a valid check digit")]
    InvalidGtin,
    #[error("{0} must contain text and cannot contain control characters")]
    InvalidText(&'static str),
    #[error("{0} must be a positive finite quantity")]
    InvalidQuantity(&'static str),
    #[error("serving IDs must be unique within a food record")]
    DuplicateServingId,
}

pub(crate) fn required_text(value: String, field: &'static str) -> Result<String, ModelError> {
    if !is_valid_text(&value) {
        return Err(ModelError::InvalidText(field));
    }
    Ok(value)
}

pub(crate) fn is_valid_text(value: &str) -> bool {
    !value.trim().is_empty() && !value.chars().any(char::is_control)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_only_full_standardized_codes() {
        for (input, output) in [
            ("96385074", "00000096385074"),
            ("036000291452", "00036000291452"),
            ("0036000291452", "00036000291452"),
            ("00036000291452", "00036000291452"),
        ] {
            let parsed: Gtin = input.parse().unwrap();
            assert_eq!(parsed.to_string(), output);
            assert_eq!(
                serde_json::to_string(&parsed).unwrap(),
                format!("\"{output}\"")
            );
            assert_eq!(
                serde_json::from_str::<Gtin>(&format!("\"{input}\"")).unwrap(),
                parsed
            );
        }

        for invalid in [
            "00000000",
            "036000291453",
            "9638507",
            "9638507a",
            " 036000291452",
            "９６３８５０７４",
        ] {
            assert_eq!(Gtin::parse(invalid), Err(ModelError::InvalidGtin));
        }
        assert!(serde_json::from_str::<Gtin>("96385074").is_err());
    }

    #[test]
    fn preserves_provider_identifiers_independently_of_optional_gtin() {
        let input = r#"{"provider_id":"source","external_id":"00000001","future_field":42}"#;
        let identity: FoodIdentity = serde_json::from_str(input).unwrap();
        assert_eq!(identity.provider_id(), "source");
        assert_eq!(identity.external_id(), "00000001");
        assert_eq!(identity.gtin(), None);
        assert!(FoodIdentity::new(" ", "ABC-1", None).is_err());
        assert!(FoodIdentity::new("source", "\0AB", None).is_err());
        assert!(serde_json::from_str::<FoodIdentity>(r#"{"provider_id":"source"}"#).is_err());
    }
}

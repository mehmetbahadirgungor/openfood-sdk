//! Model JSON across bindings whose host represents JSON numbers as doubles.

use serde::{Serialize, de::DeserializeOwned};
use serde_json::Value;

pub fn decode<T: DeserializeOwned>(json: &str) -> serde_json::Result<T> {
    let mut value = serde_json::from_str(json)?;
    visit_unsigned_fields(&mut value, |field| {
        if let Some(number) = field.as_str().and_then(|value| value.parse::<u64>().ok()) {
            *field = Value::from(number);
        }
    });
    serde_json::from_value(value)
}

pub fn encode(value: &impl Serialize) -> serde_json::Result<String> {
    let mut value = serde_json::to_value(value)?;
    visit_unsigned_fields(&mut value, |field| {
        if let Some(number) = field.as_u64().filter(|&number| number > (1 << 53) - 1) {
            *field = Value::String(number.to_string());
        }
    });
    serde_json::to_string(&value)
}

// Carry large SDK counters as decimal strings without rewriting source data.
fn visit_unsigned_fields(value: &mut Value, visit: impl Fn(&mut Value) + Copy) {
    match value {
        Value::Object(fields) => {
            for (name, value) in fields {
                match name.as_str() {
                    "index" | "retry_after_millis" | "total_count" => visit(value),
                    "extensions" | "raw_data" => {}
                    "nutrients" => {
                        // Keys at this level are provider-defined nutrient identifiers.
                        if let Value::Object(amounts) = value {
                            amounts
                                .values_mut()
                                .for_each(|amount| visit_unsigned_fields(amount, visit));
                        }
                    }
                    _ => visit_unsigned_fields(value, visit),
                }
            }
        }
        Value::Array(items) => items
            .iter_mut()
            .for_each(|item| visit_unsigned_fields(item, visit)),
        _ => {}
    }
}

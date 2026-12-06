#![no_main]

use libfuzzer_sys::fuzz_target;
use openfood_types::{Food, Gtin, Nutrition, QueryOptions, Unit};

fuzz_target!(|input: &[u8]| {
    if let Ok(text) = std::str::from_utf8(input) {
        if let Ok(gtin) = Gtin::parse(text) {
            assert_eq!(Gtin::parse(gtin.as_str()).unwrap(), gtin);
        }
        let _ = Unit::new(text);
    }
    if let Ok(food) = serde_json::from_slice::<Food>(input) {
        let encoded = serde_json::to_vec(&food).unwrap();
        let decoded: Food = serde_json::from_slice(&encoded).unwrap();
        assert_eq!(decoded.identity(), food.identity());
        assert_eq!(decoded.provenance(), food.provenance());
    }
    let _ = serde_json::from_slice::<Nutrition>(input);
    if let Ok(options) = serde_json::from_slice::<QueryOptions>(input) {
        let _ = options.validate();
    }
});

use std::collections::BTreeMap;

use openfood_provider::ProviderOptions;
use openfood_types::{
    Allergens, Extensions, Food, FoodDetails, FoodField, FoodIdentity, FoodProjection, Image,
    Ingredients, Localization, LocalizedFood, Packaging, Provenance, RawData, SdkError, Timestamp,
};
use serde_json::Value;
use url::Url;

use crate::{ID, PRODUCT_ORIGIN, append_path, locale_code, nutrition, parse, valid_code};

const DATA_LICENSE: &str = "ODbL-1.0";
const IMAGE_LICENSE: &str = "CC-BY-SA";

#[derive(Clone, Copy)]
pub(crate) enum Source {
    Search,
    Detail,
}

pub(crate) fn search_fields(options: &ProviderOptions) -> Vec<&'static str> {
    let mut fields = vec!["code", "product_name", "lc", "lang", "last_modified_t"];
    select(
        &mut fields,
        &options.projection,
        &[
            (FoodField::Brands, &["brands"]),
            (FoodField::Description, &["generic_name"]),
            (FoodField::Categories, &["categories"]),
            (FoodField::Tags, &["labels"]),
            (FoodField::Ingredients, &["ingredients", "ingredients_text"]),
            (FoodField::Allergens, &["allergens", "traces"]),
            (FoodField::Additives, &["additives"]),
            (
                FoodField::Media,
                &[
                    "image_url",
                    "image_front_url",
                    "image_ingredients_url",
                    "image_nutrition_url",
                    "image_packaging_url",
                    "selected_images",
                ],
            ),
            (
                FoodField::Servings,
                &["serving_size", "serving_quantity", "serving_quantity_unit"],
            ),
        ],
    );
    fields
}

pub(crate) fn detail_fields(options: &ProviderOptions) -> String {
    let mut fields = vec!["code", "product_name", "lc", "lang", "last_modified_t"];
    select(
        &mut fields,
        &options.projection,
        &[
            (FoodField::Brands, &["brands", "brands_tags"]),
            (FoodField::Description, &["generic_name"]),
            (FoodField::Categories, &["categories_tags"]),
            (FoodField::Tags, &["labels_tags"]),
            (
                FoodField::Nutrition,
                &[
                    "nutrition",
                    "nutriments",
                    "nutrition_data_per",
                    "nutrition_data_prepared_per",
                    "product_quantity_unit",
                ],
            ),
            (FoodField::Servings, &["nutrition"]),
            (FoodField::Ingredients, &["ingredients", "ingredients_text"]),
            (FoodField::Allergens, &["allergens_tags", "traces_tags"]),
            (FoodField::Additives, &["additives_tags"]),
            (
                FoodField::Media,
                &[
                    "image_url",
                    "image_front_url",
                    "image_ingredients_url",
                    "image_nutrition_url",
                    "image_packaging_url",
                    "selected_images",
                ],
            ),
            (FoodField::Packaging, &["packagings"]),
        ],
    );
    if options.projection.includes(FoodField::Nutrition)
        || options.projection.includes(FoodField::Servings)
    {
        fields.extend(["serving_size", "serving_quantity", "serving_quantity_unit"]);
    }
    let mut fields: Vec<_> = fields.into_iter().map(str::to_owned).collect();
    for language in options
        .language
        .iter()
        .chain(&options.fallback_languages)
        .filter_map(|language| locale_code(language))
    {
        fields.push(format!("product_name_{language}"));
        if options.projection.includes(FoodField::Description) {
            fields.push(format!("generic_name_{language}"));
        }
        if options.projection.includes(FoodField::Ingredients) {
            fields.push(format!("ingredients_text_{language}"));
        }
    }
    fields.sort_unstable();
    fields.dedup();
    fields.join(",")
}

fn select(
    fields: &mut Vec<&'static str>,
    projection: &FoodProjection,
    mapping: &[(FoodField, &[&'static str])],
) {
    for (field, upstream) in mapping {
        if projection.includes(*field) {
            fields.extend_from_slice(upstream);
        }
    }
}

pub(crate) fn needs_detail(options: &ProviderOptions) -> bool {
    let projection = &options.projection;
    projection.includes_extensions()
        || [
            FoodField::Nutrition,
            FoodField::Servings,
            FoodField::Packaging,
        ]
        .iter()
        .any(|field| projection.includes(*field))
        || (projection.includes(FoodField::Localization) && options.language.is_none())
}

pub(crate) fn normalize(
    value: &Value,
    source: Source,
    options: &ProviderOptions,
    raw_data: Option<RawData>,
    retrieved_at: Timestamp,
) -> Result<Food, SdkError> {
    let code = text(&value["code"])
        .filter(|code| valid_code(code))
        .ok_or_else(parse)?;
    // OFF uses its reserved 200 prefix for products without a barcode.
    let is_internal_200 = (code.len() == 13 && code.starts_with("200"))
        || (code.len() == 14 && code.starts_with("0200"));
    let gtin = if is_internal_200 {
        None
    } else {
        code.parse().ok()
    };
    let identity = FoodIdentity::new(ID, code, gtin).map_err(|_| parse())?;
    let mut localization = localizations(value);
    let original_language = localization.language.clone();
    let (name, used_fallback) = if let Some(name) =
        localized_text(&value["product_name"], original_language.as_deref())
    {
        (name.to_owned(), false)
    } else if let Some(name) = original_language.as_deref().and_then(|language| {
        localization
            .variants
            .iter()
            .find(|(key, _)| key.eq_ignore_ascii_case(language))
            .and_then(|(_, variant)| variant.name.as_deref())
    }) {
        (name.to_owned(), false)
    } else if let Some((fallback_lang, fallback_name)) =
        localization
            .variants
            .iter()
            .find_map(|(language, variant)| {
                variant
                    .name
                    .as_deref()
                    .map(|name| (language.clone(), name.to_owned()))
            })
    {
        if let Some(original) = original_language
            .as_deref()
            .filter(|orig| !orig.eq_ignore_ascii_case(&fallback_lang))
        {
            let original_entry = localization
                .variants
                .entry(original.to_ascii_lowercase())
                .or_default();
            if original_entry.description.is_none() {
                original_entry.description =
                    localized_text(&value["generic_name"], Some(original)).map(str::to_owned);
            }
            if original_entry.ingredients_text.is_none() {
                original_entry.ingredients_text =
                    localized_text(&value["ingredients_text"], Some(original)).map(str::to_owned);
            }
        }
        localization.language = Some(fallback_lang);
        (fallback_name, true)
    } else {
        return Err(parse());
    };
    let projection = &options.projection;
    let (nutrition, servings) =
        if projection.includes(FoodField::Nutrition) || projection.includes(FoodField::Servings) {
            nutrition::normalize(value)?
        } else {
            (None, None)
        };
    let (category, labels, allergens, traces, additives) = match source {
        Source::Search => ("categories", "labels", "allergens", "traces", "additives"),
        Source::Detail => (
            "categories_tags",
            "labels_tags",
            "allergens_tags",
            "traces_tags",
            "additives_tags",
        ),
    };
    let brands = match source {
        Source::Detail => text(&value["brands"])
            .map(|brands| {
                brands
                    .split(',')
                    .map(str::trim)
                    .filter(|brand| !brand.is_empty())
                    .map(str::to_owned)
                    .collect()
            })
            .or_else(|| strings(&value["brands"]))
            .or_else(|| strings(&value["brands_tags"])),
        Source::Search => strings(&value["brands"]).or_else(|| strings(&value["brands_tags"])),
    };
    let contains = strings(&value[allergens]);
    let traces = strings(&value[traces]);
    let (description_text, ingredients_text, ingredients) = if used_fallback {
        let lang = localization.language.as_deref();
        let variant = lang.and_then(|lang| localization.variants.get(lang));
        let desc = variant
            .and_then(|v| v.description.clone())
            .or_else(|| strict_localized_text(&value["generic_name"], lang).map(str::to_owned));
        let ing_text = variant
            .and_then(|v| v.ingredients_text.clone())
            .or_else(|| strict_localized_text(&value["ingredients_text"], lang).map(str::to_owned));
        (desc, ing_text, None)
    } else {
        let desc = localized_text(&value["generic_name"], localization.language.as_deref())
            .map(str::to_owned);
        let ing_text = localized_text(&value["ingredients_text"], localization.language.as_deref())
            .map(str::to_owned);
        let ing_items = value["ingredients"].as_array().map(|values| {
            values
                .iter()
                .filter_map(|item| {
                    text(&item["text"])
                        .or_else(|| text(&item["id"]))
                        .map(str::to_owned)
                })
                .collect()
        });
        (desc, ing_text, ing_items)
    };
    let details = FoodDetails {
        brands,
        description: description_text,
        categories: strings(&value[category]).or_else(|| strings(&value["categories_tags"])),
        tags: strings(&value[labels]).or_else(|| strings(&value["labels_tags"])),
        nutrition,
        servings,
        ingredients: (ingredients_text.is_some() || ingredients.is_some()).then_some(Ingredients {
            text: ingredients_text,
            items: ingredients,
        }),
        allergens: (contains.is_some() || traces.is_some())
            .then_some(Allergens { contains, traces }),
        additives: strings(&value[additives]).or_else(|| strings(&value["additives_tags"])),
        media: projection
            .includes(FoodField::Media)
            .then(|| media(value))
            .flatten(),
        packaging: projection
            .includes(FoodField::Packaging)
            .then(|| packaging(value))
            .flatten(),
        localization: (localization.language.is_some() || !localization.variants.is_empty())
            .then_some(localization.clone()),
        extensions: projection
            .includes_extensions()
            .then(|| extensions(value))
            .flatten(),
        raw_data,
        ..FoodDetails::default()
    };
    let canonical = Url::parse(PRODUCT_ORIGIN).expect("valid OFF origin");
    let mut provenance = Provenance::new(retrieved_at);
    provenance.source_url = Some(append_path(&canonical, &["product", code]).into());
    provenance.license = Some(DATA_LICENSE.to_owned());
    provenance.updated_at = timestamp(&value["last_modified_t"]);
    let mut food = Food::new(identity, name, provenance, details).map_err(|_| parse())?;
    projection.apply(&mut food);
    Ok(food)
}

fn localizations(value: &Value) -> Localization {
    let language = text(&value["lc"])
        .or_else(|| text(&value["lang"]))
        .map(str::to_owned);
    let mut variants: BTreeMap<String, LocalizedFood> = BTreeMap::new();
    if let Some(entries) = value.as_object() {
        for (field, entry) in entries {
            for prefix in ["product_name_", "generic_name_", "ingredients_text_"] {
                if let Some(language) = field
                    .strip_prefix(prefix)
                    .filter(|language| locale(language))
                    && let Some(entry) = text(entry)
                {
                    set_localized(
                        variants.entry(language.to_ascii_lowercase()).or_default(),
                        prefix,
                        entry,
                    );
                }
            }
        }
    }
    for field in ["product_name", "generic_name", "ingredients_text"] {
        for name in [field.to_owned(), format!("{field}_languages")] {
            if let Some(localized) = value[&name].as_object() {
                for (language, entry) in localized {
                    if locale(language)
                        && let Some(entry) = text(entry)
                    {
                        set_localized(
                            variants.entry(language.to_ascii_lowercase()).or_default(),
                            field,
                            entry,
                        );
                    }
                }
            }
        }
    }
    Localization { language, variants }
}

fn locale(language: &str) -> bool {
    language.len() == 2 && language.bytes().all(|byte| byte.is_ascii_alphabetic())
}

fn set_localized(variant: &mut LocalizedFood, field: &str, value: &str) {
    match field.trim_end_matches('_') {
        "product_name" => variant.name = Some(value.to_owned()),
        "generic_name" => variant.description = Some(value.to_owned()),
        "ingredients_text" => variant.ingredients_text = Some(value.to_owned()),
        _ => {}
    }
}

fn localized_text<'a>(value: &'a Value, language: Option<&str>) -> Option<&'a str> {
    text(value).or_else(|| {
        let values = value.as_object()?;
        language
            .and_then(|language| values.get(language))
            .and_then(text)
            .or_else(|| values.get("main").and_then(text))
    })
}

fn strict_localized_text<'a>(value: &'a Value, language: Option<&str>) -> Option<&'a str> {
    let language = language?;
    let values = value.as_object()?;
    values
        .get(language)
        .or_else(|| {
            values
                .iter()
                .find(|(key, _)| key.eq_ignore_ascii_case(language))
                .map(|(_, entry)| entry)
        })
        .and_then(text)
}

fn media(value: &Value) -> Option<Vec<Image>> {
    let mut images = BTreeMap::new();
    for (role, field) in [
        ("front", "image_front_url"),
        ("front", "image_url"),
        ("ingredients", "image_ingredients_url"),
        ("nutrition", "image_nutrition_url"),
        ("packaging", "image_packaging_url"),
    ] {
        if let Some(url) = image_url(&value[field]) {
            images
                .entry(url.clone())
                .or_insert_with(|| image(url, role, None));
        }
        if let Some(localized) = value["selected_images"][role]["display"].as_object() {
            for (language, entry) in localized {
                if let Some(url) = image_url(entry) {
                    let tag = (language != "best").then(|| language.to_owned());
                    images.insert(url.clone(), image(url, role, tag));
                }
            }
        }
        if let Some(localized) = value["selected_images"][role].as_object() {
            for (language, entry) in localized {
                if let Some(url) = ["400", "200", "100"]
                    .into_iter()
                    .find_map(|size| image_url(&entry[size]))
                {
                    let tag = (language != "best").then(|| language.to_owned());
                    let selected = image(url.clone(), role, tag);
                    images
                        .entry(url)
                        .and_modify(|existing| {
                            if existing.language.is_none() {
                                existing.language.clone_from(&selected.language);
                            }
                        })
                        .or_insert(selected);
                }
            }
        }
    }
    (!images.is_empty()).then(|| images.into_values().collect())
}

fn image_url(value: &Value) -> Option<String> {
    let url = Url::parse(text(value)?).ok()?;
    (url.scheme() == "https"
        && url.host().is_some()
        && url.username().is_empty()
        && url.password().is_none())
    .then(|| url.into())
}

fn image(url: String, role: &str, language: Option<String>) -> Image {
    let license = Url::parse(&url).ok().and_then(|url| {
        let host = url.host_str()?;
        (host == "openfoodfacts.org" || host.ends_with(".openfoodfacts.org"))
            .then(|| IMAGE_LICENSE.to_owned())
    });
    Image {
        url,
        role: Some(role.to_owned()),
        language,
        license,
    }
}

fn packaging(value: &Value) -> Option<Vec<Packaging>> {
    let packaging = value["packagings"].as_array()?;
    Some(
        packaging
            .iter()
            .filter(|item| item.is_object())
            .map(|item| Packaging {
                shape: tag(&item["shape"]),
                material: tag(&item["material"]),
                quantity: text(&item["quantity_per_unit"]).map(str::to_owned),
            })
            .collect(),
    )
}

fn tag(value: &Value) -> Option<String> {
    text(value)
        .or_else(|| text(&value["id"]))
        .map(str::to_owned)
}

fn extensions(value: &Value) -> Option<Extensions> {
    let fields: BTreeMap<_, _> = [
        "tags_sources",
        "nutriscore_grade",
        "nova_group",
        "environmental_score_grade",
    ]
    .iter()
    .filter_map(|field| {
        value
            .get(field)
            .filter(|entry| !entry.is_null())
            .map(|entry| ((*field).to_owned(), entry.clone()))
    })
    .collect();
    (!fields.is_empty()).then(|| Extensions(BTreeMap::from([(ID.to_owned(), fields)])))
}

pub(crate) fn text(value: &Value) -> Option<&str> {
    value
        .as_str()
        .filter(|value| !value.trim().is_empty() && !value.chars().any(char::is_control))
}

fn strings(value: &Value) -> Option<Vec<String>> {
    value.as_array().map(|values| {
        values
            .iter()
            .filter_map(|value| {
                text(value)
                    .or_else(|| text(&value["id"]))
                    .map(str::to_owned)
            })
            .collect()
    })
}

fn timestamp(value: &Value) -> Option<Timestamp> {
    value
        .as_i64()
        .or_else(|| value.as_str()?.parse().ok())
        .and_then(|seconds| Timestamp::from_second(seconds).ok())
        .or_else(|| value.as_str()?.parse().ok())
}

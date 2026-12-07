use std::{
    cmp::Reverse,
    collections::{BTreeMap, HashMap, HashSet},
};

use openfood_provider::{CancellationToken, ProviderPlatform, async_trait};
use openfood_types::{
    Food, FoodField, FoodGroup, FoodProjection, FoodType, Gtin, RankingStrategy, SdkError,
};

/// Scores a source record using the search query and the provider's priority.
/// Higher scores appear first.
#[cfg(not(target_arch = "wasm32"))]
pub type RankerRef = std::sync::Arc<dyn Fn(&Food, &str, i32) -> i64 + Send + Sync>;

/// Scores a source record on the browser's local execution context.
/// Higher scores appear first.
#[cfg(target_arch = "wasm32")]
pub type RankerRef = std::rc::Rc<dyn Fn(&Food, &str, i32) -> i64>;

/// A candidate record with its resolved data projection and provider priority.
#[derive(Clone, Debug)]
pub struct RankingCandidate {
    pub food: Food,
    pub priority: i32,
}

/// Scores a batch of records before grouping. Return one score per candidate in input order.
/// Higher scores appear first, and ties preserve input order.
/// Implement with `#[async_trait]` on native targets or `#[async_trait(?Send)]` on WebAssembly.
#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
pub trait AsyncRanker: ProviderPlatform {
    async fn score(
        &self,
        candidates: &[RankingCandidate],
        query: &str,
        cancellation: &CancellationToken,
    ) -> Result<Vec<i64>, SdkError>;
}

/// A shared async ranker on native targets.
#[cfg(not(target_arch = "wasm32"))]
pub type AsyncRankerRef = std::sync::Arc<dyn AsyncRanker>;

/// A local async ranker on browser WebAssembly.
#[cfg(target_arch = "wasm32")]
pub type AsyncRankerRef = std::rc::Rc<dyn AsyncRanker>;

pub(crate) struct Aggregation {
    pub ranking: RankingStrategy,
    pub deduplicate: bool,
    pub custom_ranker: Option<RankerRef>,
}

pub(crate) fn aggregate(
    mut foods: Vec<RankingCandidate>,
    query: &str,
    settings: &Aggregation,
    projections: &BTreeMap<String, FoodProjection>,
) -> Vec<FoodGroup> {
    rank(&mut foods, query, settings, projections);
    if !settings.deduplicate {
        return foods
            .into_iter()
            .map(|record| FoodGroup::new(record.food, Vec::new()))
            .collect();
    }

    let assignments = group_assignments(&foods);
    let mut groups: Vec<(Food, Vec<Food>)> = Vec::new();
    for (record, group) in foods.into_iter().zip(assignments) {
        if let Some(group) = group {
            if let Some((_, alternatives)) = groups.get_mut(group) {
                alternatives.push(record.food);
            } else {
                groups.push((record.food, Vec::new()));
            }
        }
    }
    groups
        .into_iter()
        .map(|(primary, alternatives)| FoodGroup::new(primary, alternatives))
        .collect()
}

fn source_key(food: &Food) -> (&str, &str) {
    let identity = food.identity();
    (identity.provider_id(), identity.external_id())
}

fn group_assignments(foods: &[RankingCandidate]) -> Vec<Option<usize>> {
    let conflicts = conflicting_gtins(foods);
    let mut seen_sources = HashSet::new();
    let mut gtin_groups = HashMap::new();
    let mut next_group = 0;

    foods
        .iter()
        .map(|record| {
            if !seen_sources.insert(source_key(&record.food)) {
                return None;
            }

            // Each group takes the position of its first ranked record.
            let mut allocate_group = || {
                let group = next_group;
                next_group += 1;
                group
            };
            Some(match record.food.gtin() {
                Some(gtin) if !conflicts.contains(gtin) => {
                    *gtin_groups.entry(gtin).or_insert_with(allocate_group)
                }
                _ => allocate_group(),
            })
        })
        .collect()
}

#[derive(Default)]
struct GtinEvidence<'a> {
    provider_records: HashMap<&'a str, &'a str>,
    common_brands: Option<HashSet<String>>,
    manufacturer: Option<String>,
    food_type: Option<FoodType>,
}

impl<'a> GtinEvidence<'a> {
    fn conflicts(&mut self, food: &'a Food) -> bool {
        let (provider, external_id) = source_key(food);
        if self
            .provider_records
            .insert(provider, external_id)
            .is_some_and(|previous| previous != external_id)
        {
            return true;
        }

        if let Some(kind) = food
            .details()
            .food_type
            .filter(|kind| *kind != FoodType::Unknown)
        {
            match self.food_type {
                Some(previous) if previous != kind => return true,
                None => self.food_type = Some(kind),
                _ => {}
            }
        }

        if let Some(manufacturer) = food
            .details()
            .manufacturer
            .as_deref()
            .and_then(normalize_label)
        {
            match &self.manufacturer {
                Some(previous) if previous != &manufacturer => return true,
                None => self.manufacturer = Some(manufacturer),
                _ => {}
            }
        }

        let brands: HashSet<_> = food
            .brands()
            .unwrap_or_default()
            .iter()
            .filter_map(|brand| normalize_label(brand))
            .collect();
        if brands.is_empty() {
            return false;
        }
        if let Some(common) = &mut self.common_brands {
            common.retain(|brand| brands.contains(brand));
            return common.is_empty();
        }
        self.common_brands = Some(brands);
        false
    }
}

fn normalize_label(value: &str) -> Option<String> {
    let value = value.trim();
    (!value.is_empty()).then(|| value.to_lowercase())
}

fn conflicting_gtins(foods: &[RankingCandidate]) -> HashSet<&Gtin> {
    let mut evidence = HashMap::<&Gtin, GtinEvidence<'_>>::new();
    let mut by_source = HashMap::<(&str, &str), Option<&Gtin>>::new();
    let mut conflicts = HashSet::new();

    // Examine every observation, including source repeats that will be dropped later.
    for record in foods {
        let gtin = record.food.gtin();
        let source = source_key(&record.food);
        let first = *by_source.entry(source).or_insert(gtin);
        if first != gtin {
            conflicts.extend(first);
            conflicts.extend(gtin);
        }
        if let Some(gtin) = gtin
            && !conflicts.contains(gtin)
            && evidence.entry(gtin).or_default().conflicts(&record.food)
        {
            conflicts.insert(gtin);
        }
    }
    conflicts
}

fn rank(
    foods: &mut [RankingCandidate],
    query: &str,
    settings: &Aggregation,
    projections: &BTreeMap<String, FoodProjection>,
) {
    let projection =
        |record: &RankingCandidate| projections.get(record.food.identity().provider_id());
    // Stable sorts preserve provider order among tied records.
    match settings.ranking {
        RankingStrategy::Default => {
            let query = words(query);
            let unique = unique_words(&query);
            foods.sort_by_cached_key(|record| {
                Reverse((
                    relevance(&query, &unique, record.food.name()),
                    completeness(&record.food, projection(record)),
                    record.priority,
                ))
            });
        }
        RankingStrategy::Relevance => {
            let query = words(query);
            let unique = unique_words(&query);
            foods.sort_by_cached_key(|record| {
                Reverse(relevance(&query, &unique, record.food.name()))
            });
        }
        RankingStrategy::ProviderPriority => foods.sort_by_key(|record| Reverse(record.priority)),
        RankingStrategy::DataCompleteness => foods
            .sort_by_cached_key(|record| Reverse(completeness(&record.food, projection(record)))),
        RankingStrategy::Custom => {
            if let Some(ranker) = &settings.custom_ranker {
                foods.sort_by_cached_key(|record| {
                    Reverse(ranker(&record.food, query, record.priority))
                });
            }
        }
        _ => {}
    }
}

fn words(text: &str) -> Vec<String> {
    text.split(|character: char| !character.is_alphanumeric())
        .filter(|token| !token.is_empty())
        .map(str::to_lowercase)
        .collect()
}

fn unique_words(tokens: &[String]) -> Vec<&str> {
    let mut unique = Vec::with_capacity(tokens.len());
    for token in tokens {
        let token = token.as_str();
        if !unique.contains(&token) {
            unique.push(token);
        }
    }
    unique
}

fn relevance(query: &[String], unique_query: &[&str], name: &str) -> (u8, usize, usize) {
    if query.is_empty() {
        return (0, 0, 0);
    }
    let name = words(name);
    if name == query {
        return (4, unique_query.len(), 0);
    }
    if name.windows(query.len()).any(|phrase| phrase == query) {
        return (3, unique_query.len(), 0);
    }
    let mut exact = 0;
    let mut prefix = 0;
    for token in unique_query {
        if name.iter().any(|word| word == token) {
            exact += 1;
        } else if name.iter().any(|word| word.starts_with(token)) {
            prefix += 1;
        }
    }
    if exact == unique_query.len() {
        (2, exact, prefix)
    } else {
        (1, exact, prefix)
    }
}

fn completeness(food: &Food, projection: Option<&FoodProjection>) -> usize {
    let included = |field: FoodField| projection.is_none_or(|p| p.includes(field));
    let details = food.details();
    [
        food.gtin().is_some(),
        included(FoodField::Brands) && details.brands.as_ref().is_some_and(|list| !list.is_empty()),
        included(FoodField::Description)
            && details
                .description
                .as_deref()
                .is_some_and(|value| !value.trim().is_empty()),
        included(FoodField::Manufacturer)
            && details
                .manufacturer
                .as_deref()
                .is_some_and(|value| !value.trim().is_empty()),
        included(FoodField::FoodType)
            && details
                .food_type
                .is_some_and(|kind| kind != openfood_types::FoodType::Unknown),
        included(FoodField::Categories)
            && details
                .categories
                .as_ref()
                .is_some_and(|list| !list.is_empty()),
        included(FoodField::Tags) && details.tags.as_ref().is_some_and(|list| !list.is_empty()),
        included(FoodField::Nutrition)
            && details.nutrition.as_ref().is_some_and(|nutrition| {
                let selected_nutrients = projection.and_then(FoodProjection::nutrients);
                nutrition.sets().iter().any(|set| match selected_nutrients {
                    Some(ids) => ids.iter().any(|id| set.nutrients().contains_key(id)),
                    None => !set.nutrients().is_empty(),
                })
            }),
        included(FoodField::Servings)
            && details
                .servings
                .as_ref()
                .is_some_and(|list| !list.is_empty()),
        included(FoodField::Ingredients)
            && details
                .ingredients
                .as_ref()
                .is_some_and(|value| value.text.is_some() || value.items.is_some()),
        included(FoodField::Allergens)
            && details
                .allergens
                .as_ref()
                .is_some_and(|value| value.contains.is_some() || value.traces.is_some()),
        included(FoodField::Additives) && details.additives.is_some(),
        included(FoodField::Media) && details.media.as_ref().is_some_and(|list| !list.is_empty()),
        included(FoodField::Packaging)
            && details
                .packaging
                .as_ref()
                .is_some_and(|list| !list.is_empty()),
        included(FoodField::Localization)
            && details
                .localization
                .as_ref()
                .is_some_and(|value| value.language.is_some() || !value.variants.is_empty()),
    ]
    .into_iter()
    .filter(|available| *available)
    .count()
}

#[cfg(test)]
mod tests {
    #[cfg(target_arch = "wasm32")]
    use std::rc::Rc as RankerPointer;
    #[cfg(not(target_arch = "wasm32"))]
    use std::sync::Arc as RankerPointer;

    use openfood_types::{
        FoodDetails, FoodIdentity, NutrientAmount, Nutrition, NutritionBasis, NutritionSet,
        Provenance, StandardNutrient, Timestamp, Unit,
    };

    use super::*;

    const GTIN: &str = "036000291452";
    const OTHER_GTIN: &str = "3017620422003";

    fn record(
        provider: &str,
        id: &str,
        gtin: Option<&str>,
        name: &str,
        priority: i32,
        details: FoodDetails,
    ) -> RankingCandidate {
        let gtin = gtin.map(|code| code.parse().unwrap());
        let identity = FoodIdentity::new(provider, id, gtin).unwrap();
        RankingCandidate {
            food: Food::new(
                identity,
                name,
                Provenance::new(Timestamp::UNIX_EPOCH),
                details,
            )
            .unwrap(),
            priority,
        }
    }

    fn bare_record(provider: &str, id: &str, gtin: Option<&str>) -> RankingCandidate {
        record(provider, id, gtin, "Oats", 0, FoodDetails::default())
    }

    fn settings(ranking: RankingStrategy) -> Aggregation {
        Aggregation {
            ranking,
            deduplicate: true,
            custom_ranker: None,
        }
    }

    fn run_aggregate(
        foods: Vec<RankingCandidate>,
        query: &str,
        settings: &Aggregation,
    ) -> Vec<FoodGroup> {
        aggregate(foods, query, settings, &BTreeMap::new())
    }

    fn labels(groups: &[FoodGroup]) -> Vec<&str> {
        groups.iter().map(|group| group.primary().name()).collect()
    }

    #[test]
    fn groups_normalized_codes_without_merging_nutrition_or_repeating_sources() {
        let with_protein = |value| FoodDetails {
            nutrition: Some(Nutrition::new(vec![
                NutritionSet::new(
                    Some(100.0),
                    Some(Unit::GRAM),
                    NutritionBasis::StandardAmount,
                    [(
                        StandardNutrient::Protein.id(),
                        NutrientAmount::new(value, Unit::GRAM).unwrap(),
                    )],
                )
                .unwrap(),
            ])),
            ..FoodDetails::default()
        };
        let oats = || {
            vec![
                record("off", "one", Some(GTIN), "Oats", 1, with_protein(2.0)),
                bare_record("off", "one", Some(GTIN)),
                record(
                    "custom",
                    "two",
                    Some("00036000291452"),
                    "Whole oats",
                    2,
                    with_protein(5.0),
                ),
                bare_record("usda", "three", None),
                bare_record("another", "three", Some(OTHER_GTIN)),
            ]
        };

        let groups = run_aggregate(oats(), "oats", &settings(RankingStrategy::ProviderPriority));
        assert_eq!(labels(&groups), ["Whole oats", "Oats", "Oats"]);
        let (primary, alternate) = (groups[0].primary(), &groups[0].alternatives()[0]);
        assert_eq!(groups[0].alternatives().len(), 1);
        for (food, provider, protein) in [(primary, "custom", 5.0), (alternate, "off", 2.0)] {
            assert_eq!(food.identity().provider_id(), provider);
            assert_eq!(
                food.nutrition()
                    .unwrap()
                    .per_100g()
                    .unwrap()
                    .protein()
                    .unwrap()
                    .value(),
                protein
            );
        }

        let mut without_dedup = settings(RankingStrategy::None);
        without_dedup.deduplicate = false;
        let ungrouped = run_aggregate(oats(), "oats", &without_dedup);
        assert_eq!(
            labels(&ungrouped),
            ["Oats", "Oats", "Whole oats", "Oats", "Oats"]
        );
        assert!(
            ungrouped
                .iter()
                .all(|group| group.alternatives().is_empty())
        );
    }

    #[test]
    fn duplicate_source_disagreement_vetoes_grouping_for_both_codes() {
        let records = vec![
            bare_record("off", "one", Some(GTIN)),
            bare_record("custom", "two", Some(GTIN)),
            bare_record("off", "one", Some(OTHER_GTIN)),
            bare_record("custom", "three", Some(OTHER_GTIN)),
        ];
        let groups = run_aggregate(records, "oats", &settings(RankingStrategy::None));
        let providers: Vec<_> = groups
            .iter()
            .map(|group| group.primary().identity().provider_id())
            .collect();
        assert_eq!(providers, ["off", "custom", "custom"]);
        assert!(groups.iter().all(|group| group.alternatives().is_empty()));
    }

    #[test]
    fn differing_source_ids_for_one_provider_veto_grouping_for_a_code() {
        let records = vec![
            bare_record("off", "one", Some(GTIN)),
            bare_record("custom", "two", Some(GTIN)),
            bare_record("off", "three", Some(GTIN)),
        ];
        let groups = run_aggregate(records, "oats", &settings(RankingStrategy::None));
        assert_eq!(groups.len(), 3);
        assert!(groups.iter().all(|group| group.alternatives().is_empty()));
    }

    #[test]
    fn conflicting_known_brands_or_manufacturers_veto_grouping() {
        let branded = |provider, brands: &[&str], manufacturer: Option<&str>| {
            record(
                provider,
                "record",
                Some(GTIN),
                "Oats",
                0,
                FoodDetails {
                    brands: Some(brands.iter().map(|brand| (*brand).into()).collect()),
                    manufacturer: manufacturer.map(str::to_owned),
                    ..FoodDetails::default()
                },
            )
        };
        let with_overlap = || {
            vec![
                branded("unknown", &[" "], Some(" ")),
                branded("off", &[" Bright ", "Valley"], Some("Bright Foods")),
                branded("custom", &["bright"], Some("BRIGHT FOODS")),
            ]
        };
        let settings = settings(RankingStrategy::None);
        let compatible = run_aggregate(with_overlap(), "oats", &settings);
        assert_eq!(compatible.len(), 1);
        assert_eq!(compatible[0].alternatives().len(), 2);

        for contrary in [
            branded("contrary", &["Valley"], None),
            branded("contrary", &[], Some("Different Foods")),
        ] {
            let mut records = with_overlap();
            records.push(contrary);
            let conflicted = run_aggregate(records, "oats", &settings);
            assert_eq!(conflicted.len(), 4);
            assert!(
                conflicted
                    .iter()
                    .all(|group| group.alternatives().is_empty())
            );
        }
    }

    #[test]
    fn default_ranking_prioritizes_text_before_completeness_and_priority() {
        let fixture = || {
            [
                ("Fancy flakes", 100, true),
                ("Apple juice sparkling", 20, true),
                ("Apple fresh juice", 30, true),
                ("Apple flakes", 100, true),
                ("APPLE JUICE", 1, false),
                ("Apple-Juice", 2, false),
                ("Apple Juice", -10, true),
            ]
            .into_iter()
            .map(|(name, priority, enriched)| {
                let details = FoodDetails {
                    description: enriched.then(|| "Description".into()),
                    ..FoodDetails::default()
                };
                record("fixture", name, None, name, priority, details)
            })
            .collect()
        };

        let default = run_aggregate(
            fixture(),
            " apple juice ",
            &settings(RankingStrategy::Default),
        );
        assert_eq!(
            labels(&default),
            [
                "Apple Juice",
                "Apple-Juice",
                "APPLE JUICE",
                "Apple juice sparkling",
                "Apple fresh juice",
                "Apple flakes",
                "Fancy flakes"
            ]
        );

        let relevance = run_aggregate(
            fixture(),
            "apple juice",
            &settings(RankingStrategy::Relevance),
        );
        assert_eq!(
            labels(&relevance)[..3],
            ["APPLE JUICE", "Apple-Juice", "Apple Juice"]
        );

        let complete = run_aggregate(
            fixture(),
            "apple juice",
            &settings(RankingStrategy::DataCompleteness),
        );
        assert_eq!(
            labels(&complete)[..2],
            ["Fancy flakes", "Apple juice sparkling"]
        );

        let priority = run_aggregate(fixture(), "", &settings(RankingStrategy::ProviderPriority));
        assert_eq!(labels(&priority)[..2], ["Fancy flakes", "Apple flakes"]);
        let empty_query = run_aggregate(fixture(), " ", &settings(RankingStrategy::Default));
        assert_eq!(labels(&empty_query)[..2], ["Fancy flakes", "Apple flakes"]);
    }

    #[test]
    fn custom_ranking_uses_query_and_priority_and_leaves_ties_in_order() {
        let fixture = || {
            vec![
                record("custom", "one", None, "oats", 1, FoodDetails::default()),
                record("custom", "two", None, "oats", 2, FoodDetails::default()),
                record(
                    "custom",
                    "three",
                    None,
                    "grapes",
                    20,
                    FoodDetails::default(),
                ),
            ]
        };
        let mut settings = settings(RankingStrategy::Custom);
        let unchanged = run_aggregate(fixture(), "oats", &settings);
        assert_eq!(labels(&unchanged), ["oats", "oats", "grapes"]);

        settings.custom_ranker = Some(RankerPointer::new(|food, query, priority| {
            if food.name() == query {
                priority.into()
            } else {
                i64::MIN
            }
        }));
        let ranked = run_aggregate(fixture(), "oats", &settings);
        let ids: Vec<_> = ranked
            .iter()
            .map(|group| group.primary().identity().external_id())
            .collect();
        assert_eq!(ids, ["two", "one", "three"]);
        let tied = run_aggregate(fixture(), "chicken", &settings);
        assert_eq!(labels(&tied), ["oats", "oats", "grapes"]);
    }

    #[test]
    fn rejects_food_type_and_missing_gtin_conflicts_and_gates_completeness_on_projection() {
        let typed = |provider, kind| {
            record(
                provider,
                "1",
                Some(GTIN),
                "Oats",
                0,
                FoodDetails {
                    food_type: Some(kind),
                    ..FoodDetails::default()
                },
            )
        };
        let groups = run_aggregate(
            vec![
                typed("a", FoodType::Branded),
                typed("b", FoodType::Supplement),
            ],
            "oats",
            &settings(RankingStrategy::None),
        );
        assert_eq!(groups.len(), 2);

        let missing_gtin_conflict = run_aggregate(
            vec![
                bare_record("a", "1", Some(GTIN)),
                bare_record("b", "2", Some(GTIN)),
                bare_record("a", "1", None),
            ],
            "oats",
            &settings(RankingStrategy::None),
        );
        assert_eq!(missing_gtin_conflict.len(), 2);

        let mut projections = BTreeMap::new();
        projections.insert("basic".into(), FoodProjection::default());
        projections.insert(
            "full".into(),
            FoodProjection::new(openfood_types::DataProfile::Full, None, None, false, false),
        );
        let basic_extra = record(
            "basic",
            "1",
            None,
            "Oats",
            0,
            FoodDetails {
                brands: Some(vec!["Brand".into()]),
                description: Some("Extra hidden".into()),
                ..FoodDetails::default()
            },
        );
        let full_only_brand = record(
            "full",
            "2",
            None,
            "Oats",
            1,
            FoodDetails {
                brands: Some(vec!["Brand".into()]),
                ..FoodDetails::default()
            },
        );
        let ranked = aggregate(
            vec![basic_extra, full_only_brand],
            "oats",
            &settings(RankingStrategy::Default),
            &projections,
        );
        assert_eq!(ranked[0].primary().identity().provider_id(), "full");

        let prefix_ranked = run_aggregate(
            vec![
                record("p", "1", None, "Bread", 10, FoodDetails::default()),
                record("p", "2", None, "Oats", 0, FoodDetails::default()),
                record("p", "3", None, "Oat milk", -5, FoodDetails::default()),
            ],
            "oat",
            &settings(RankingStrategy::Relevance),
        );
        assert_eq!(labels(&prefix_ranked), ["Oat milk", "Oats", "Bread"]);

        // FR-015: A protein-only record receives no completeness advantage under a fat-only projection.
        let mut fat_projection = BTreeMap::new();
        fat_projection.insert(
            "p".into(),
            FoodProjection::new(
                openfood_types::DataProfile::Custom,
                Some(std::collections::BTreeSet::new()),
                Some(std::collections::BTreeSet::from([
                    StandardNutrient::Fat.into()
                ])),
                false,
                false,
            ),
        );
        let protein_only = record(
            "p",
            "protein-only",
            None,
            "Oats",
            1,
            FoodDetails {
                nutrition: Some(Nutrition::new(vec![
                    NutritionSet::new(
                        Some(100.0),
                        Some(Unit::GRAM),
                        NutritionBasis::StandardAmount,
                        [(
                            StandardNutrient::Protein.into(),
                            NutrientAmount::new(10.0, Unit::GRAM).unwrap(),
                        )],
                    )
                    .unwrap(),
                ])),
                ..FoodDetails::default()
            },
        );
        let no_nutrition = record("p", "no-nut", None, "Oats", 5, FoodDetails::default());
        let fat_only_ranked = aggregate(
            vec![protein_only.clone(), no_nutrition.clone()],
            "oats",
            &settings(RankingStrategy::Default),
            &fat_projection,
        );
        assert_eq!(
            fat_only_ranked[0].primary().identity().external_id(),
            "no-nut"
        );
        let fat_present = record(
            "p",
            "fat-present",
            None,
            "Oats",
            0,
            FoodDetails {
                nutrition: Some(Nutrition::new(vec![
                    NutritionSet::new(
                        Some(100.0),
                        Some(Unit::GRAM),
                        NutritionBasis::StandardAmount,
                        [(
                            StandardNutrient::Fat.into(),
                            NutrientAmount::new(2.0, Unit::GRAM).unwrap(),
                        )],
                    )
                    .unwrap(),
                ])),
                ..FoodDetails::default()
            },
        );
        let fat_beats_protein = aggregate(
            vec![protein_only, fat_present],
            "oats",
            &settings(RankingStrategy::DataCompleteness),
            &fat_projection,
        );
        assert_eq!(
            fat_beats_protein[0].primary().identity().external_id(),
            "fat-present"
        );
    }
}

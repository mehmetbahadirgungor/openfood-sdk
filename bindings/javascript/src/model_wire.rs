use openfood::{
    ClientLifecycle, ErrorCode, Food, FoodIdentity, InvalidRequestReason, Nutrition,
    NutritionError, OpenFoodClient, ProviderInfo, ProviderStatus, QueryOptions, SdkError, Unit,
    UnitError,
};
use openfood_provider_wire::javascript::{decode, encode};
use serde::Serialize;
use serde_json::{Value, json};

pub(crate) fn normalize(food: &str) -> Result<String, SdkError> {
    let food: Food = decode(food).map_err(invalid_input)?;
    output(&food)
}

pub(crate) fn convert(amount: f64, source: String, target: String) -> Result<f64, SdkError> {
    let source = Unit::new(source).map_err(invalid_input)?;
    let target = Unit::new(target).map_err(invalid_input)?;
    source
        .convert(amount, &target)
        .map_err(|failure| match failure {
            UnitError::IncompatibleUnits { .. } => SdkError::new(ErrorCode::UnsupportedOperation),
            _ => invalid_input(failure),
        })
}

pub(crate) fn calculate(nutrition: &str, amount: f64, unit: String) -> Result<String, SdkError> {
    let nutrition: Nutrition = decode(nutrition).map_err(invalid_input)?;
    let unit = Unit::new(unit).map_err(invalid_input)?;
    let result = nutrition
        .calculate(amount, unit)
        .map_err(|failure| match failure {
            NutritionError::NoCompatibleReference => SdkError::new(ErrorCode::UnsupportedOperation),
            _ => invalid_input(failure),
        })?;
    output(&result)
}

pub(crate) fn output(value: &impl Serialize) -> Result<String, SdkError> {
    encode(value).map_err(crate::bridge_callback::parse_error)
}

#[derive(Serialize)]
pub(crate) struct PartialResult<'a, T> {
    #[serde(flatten)]
    result: &'a T,
    is_partial: bool,
}

impl<'a, T> PartialResult<'a, T> {
    pub(crate) fn new(result: &'a T, is_partial: bool) -> Self {
        Self { result, is_partial }
    }
}

pub(crate) fn options(text: Option<&str>) -> Result<QueryOptions, SdkError> {
    text.map_or_else(
        || Ok(QueryOptions::default()),
        |text| decode(text).map_err(invalid_input),
    )
}

pub(crate) fn priority(value: f64) -> Result<i32, SdkError> {
    if value.fract() != 0.0 || !(f64::from(i32::MIN)..=f64::from(i32::MAX)).contains(&value) {
        return Err(invalid_input(()));
    }
    Ok(value as i32)
}

pub(crate) fn validate_registration(client: &OpenFoodClient, id: &str) -> Result<(), SdkError> {
    if matches!(
        client.lifecycle(),
        ClientLifecycle::Closing | ClientLifecycle::Closed
    ) {
        return Err(SdkError::new(ErrorCode::ClientClosed));
    }
    FoodIdentity::validate_provider_id(id)
        .map_err(|_| SdkError::invalid_request(InvalidRequestReason::InvalidProviderId))?;
    if client.get_provider(id).is_some() {
        return Err(SdkError::invalid_request(
            InvalidRequestReason::DuplicateProvider,
        ));
    }
    Ok(())
}

pub(crate) fn provider_info(info: ProviderInfo) -> Value {
    let status = match info.status {
        ProviderStatus::Unknown => "unknown",
        ProviderStatus::Available => "available",
        ProviderStatus::Unavailable => "unavailable",
        ProviderStatus::RateLimited => "rate_limited",
    };
    json!({"id": info.id, "enabled": info.enabled, "priority": info.priority,
        "capabilities": info.capabilities, "status": status})
}

pub(crate) fn invalid_input(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

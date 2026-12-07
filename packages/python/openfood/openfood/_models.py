"""Typed Python representations of the shared OpenFood data contract."""

from __future__ import annotations

from collections.abc import Awaitable, Callable, Iterable, Mapping, Sequence
from dataclasses import dataclass, field, fields
from datetime import datetime
from enum import Enum
import math
import re
from types import MappingProxyType
from typing import TYPE_CHECKING, Any, ClassVar, TypeVar

if TYPE_CHECKING:
    from ._client import CancellationToken


__all__ = [
    "Allergens",
    "BatchItem",
    "BatchItemOutcome",
    "BatchItemStatus",
    "BatchResult",
    "BatchSupport",
    "ClientLifecycle",
    "DataProfile",
    "ErrorCode",
    "ErrorDetails",
    "FallbackConfig",
    "FallbackTrigger",
    "FilterCapabilities",
    "Food",
    "FoodField",
    "FoodGroup",
    "FoodIdentity",
    "FoodImage",
    "FoodType",
    "Gtin",
    "Ingredients",
    "InvalidRequestReason",
    "LanguageFallback",
    "Localization",
    "LocalizationCapabilities",
    "LocalizedFood",
    "LookupResult",
    "Nutrient",
    "NutrientAmount",
    "NutrientQualifier",
    "NutrientQualifierKind",
    "NutrientValueKind",
    "Nutrition",
    "NutritionBasis",
    "NutritionSet",
    "NutritionSource",
    "Packaging",
    "PreparationKind",
    "PreparationState",
    "Provenance",
    "ProviderCapabilities",
    "ProviderInfo",
    "ProviderOutcome",
    "ProviderOutcomeStatus",
    "ProviderRestrictions",
    "ProviderResult",
    "ProviderStatus",
    "QueryOptions",
    "RankingStrategy",
    "SdkError",
    "SearchFilters",
    "SearchResult",
    "Serving",
    "Unit",
]

_T = TypeVar("_T")
_RecordT = TypeVar("_RecordT", bound="_Record")
# Rust's str::trim uses the Unicode White_Space property.
_WHITESPACE = (
    "\t\n\v\f\r \x85\u00a0\u1680\u2000\u2001\u2002\u2003"
    "\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000"
)
_STANDARD_ID = re.compile(r"[a-z][a-z0-9_]*")
_TIMESTAMP_RE = re.compile(
    r"^(?P<year>\d{4}|[+-]\d{6})"
    r"(?P<date_sep>-?)(?P<month>\d{2})(?P=date_sep)(?P<day>\d{2})"
    r"[Tt ]"
    r"(?P<hour>\d{2})"
    r"(?:(?P<time_colon>:)(?P<minute>\d{2})(?::(?P<second>\d{2})(?:[.,]\d{1,9})?)?|"
    r"(?P<minute_basic>\d{2})(?:(?P<second_basic>\d{2})(?:[.,]\d{1,9})?)?)?"
    r"(?:(?P<z>[Zz])|"
    r"(?P<offset_sign>[+-])(?P<offset_hour>\d{2})"
    r"(?:(?P<offset_colon>:)(?P<offset_minute>\d{2})(?::(?P<offset_second>\d{2})(?:[.,](?P<offset_frac>\d{1,9}))?)?|"
    r"(?P<offset_minute_basic>\d{2})(?:(?P<offset_second_basic>\d{2})(?:[.,](?P<offset_frac_basic>\d{1,9}))?)?)?)$"
)
_JIFF_MIN_SECOND = -377_705_023_201
_JIFF_MAX_SECOND = 253_402_207_200
_MAX_OFFSET_SECONDS = 25 * 3600 + 59 * 60 + 59


def _text(value: str) -> str:
    if not isinstance(value, str):
        raise TypeError("Expected text")
    return value


def _bool(value: Any) -> bool:
    if type(value) is not bool:
        raise TypeError("Expected a boolean")
    return value


def _contains_control(text: str) -> bool:
    return any(ord(char) < 32 or 127 <= ord(char) <= 159 for char in text)


def _required_text(value: str) -> str:
    value = _text(value)
    if not value.strip(_WHITESPACE) or _contains_control(value):
        raise ValueError("Expected nonblank text without control characters")
    return value


def _days_from_civil(year: int, month: int, day: int) -> int:
    y = year - (1 if month <= 2 else 0)
    era = y // 400
    yoe = y - era * 400
    doy = (153 * (month + (-3 if month > 2 else 9)) + 2) // 5 + day - 1
    doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468


def _timestamp(value: str) -> str:
    value = _text(value)
    match = _TIMESTAMP_RE.fullmatch(value)
    if match is None:
        raise ValueError("Expected an RFC 3339 timestamp with UTC or explicit offset")
    raw_year = match.group("year")
    if raw_year == "-000000":
        raise ValueError("Expected a valid year in timestamp")
    year = int(raw_year)
    if not -9999 <= year <= 9999:
        raise ValueError("Expected a timestamp year in -9999..=9999")
    month = int(match.group("month"))
    day = int(match.group("day"))
    hour = int(match.group("hour"))
    raw_min = match.group("minute") or match.group("minute_basic")
    minute = int(raw_min) if raw_min is not None else 0
    raw_sec = match.group("second") or match.group("second_basic")
    second = int(raw_sec) if raw_sec is not None else 0
    if second == 60:
        second = 59
    mapped_year = ((year % 400) + 400) % 400 or 400
    datetime(mapped_year, month, day, hour, minute, second)
    if match.group("z") is not None:
        offset_seconds = 0
    else:
        off_hour = int(match.group("offset_hour"))
        off_min = int(
            match.group("offset_minute") or match.group("offset_minute_basic") or "0"
        )
        off_sec = int(
            match.group("offset_second") or match.group("offset_second_basic") or "0"
        )
        off_frac = match.group("offset_frac") or match.group("offset_frac_basic")
        if off_hour > 25 or off_min > 59 or off_sec > 59:
            raise ValueError("Expected a valid UTC offset in timestamp")
        offset_seconds = off_hour * 3600 + off_min * 60 + off_sec
        if off_frac is not None and int(off_frac.ljust(9, "0")) >= 500_000_000:
            offset_seconds += 1
        if offset_seconds > _MAX_OFFSET_SECONDS:
            raise ValueError("Expected a valid UTC offset in timestamp")
        if match.group("offset_sign") == "-":
            offset_seconds = -offset_seconds
    epoch_seconds = (
        _days_from_civil(year, month, day) * 86400
        + hour * 3600
        + minute * 60
        + second
        - offset_seconds
    )
    if not _JIFF_MIN_SECOND <= epoch_seconds <= _JIFF_MAX_SECOND:
        raise ValueError("Timestamp is outside the supported range")
    return value


def _finite(value: float) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise TypeError("Expected a numeric measurement")
    try:
        result = float(value)
    except OverflowError:
        raise ValueError("Expected a finite measurement") from None
    if not math.isfinite(result):
        raise ValueError("Expected a finite measurement")
    return result


def _nonnegative_finite(value: float) -> float:
    result = _finite(value)
    if result < 0:
        raise ValueError("Expected a nonnegative measurement")
    return 0.0 if result == 0 else result


def _unsigned(value: int, bits: int) -> int:
    if type(value) is not int or not 0 <= value < 1 << bits:
        raise ValueError(f"Expected an unsigned {bits}-bit integer")
    return value


def _signed32(value: int) -> int:
    if type(value) is not int or not -(1 << 31) <= value < (1 << 31):
        raise ValueError("Expected a signed 32-bit integer")
    return value


def _positive_u32(value: int) -> int:
    if type(value) is not int or not 1 <= value < (1 << 32):
        raise ValueError("Expected a positive 32-bit integer")
    return value


def _optional(value: Any, convert: Callable[[Any], _T]) -> _T | None:
    return None if value is None else convert(value)


def _object(value: Any) -> Mapping[str, Any]:
    if not isinstance(value, Mapping) or any(not isinstance(key, str) for key in value):
        raise TypeError("Expected an object with string keys")
    return value


def _items(value: Sequence[Any], convert: Callable[[Any], _T]) -> tuple[_T, ...]:
    if isinstance(value, (str, bytes, bytearray)) or not isinstance(value, Sequence):
        raise TypeError("Expected a sequence")
    return tuple(convert(item) for item in value)


def _collection(value: Iterable[Any], convert: Callable[[Any], _T]) -> tuple[_T, ...]:
    if isinstance(value, (str, bytes, bytearray, Mapping)) or not isinstance(
        value, Iterable
    ):
        raise TypeError("Expected an iterable collection")
    return tuple(convert(item) for item in value)


def _strings(items: Sequence[str]) -> tuple[str, ...]:
    return _items(items, _text)


def _record(value: Any, model: type[_RecordT]) -> _RecordT:
    return value if isinstance(value, model) else model.from_dict(_object(value))


def _freeze_json(value: Any) -> Any:
    if isinstance(value, Mapping):
        return MappingProxyType(
            {key: _freeze_json(item) for key, item in _object(value).items()}
        )
    if isinstance(value, (list, tuple)):
        return tuple(_freeze_json(item) for item in value)
    if value is None or type(value) in (str, int, bool):
        return value
    if type(value) is float:
        return _finite(value)
    raise TypeError("Expected a JSON value")


def _wire(value: Any) -> Any:
    if isinstance(value, (_Record, SdkError)):
        return value.to_dict()
    if isinstance(value, (PreparationState, NutrientQualifier)):
        return value.to_wire()
    if isinstance(value, Enum):
        return value.value
    if isinstance(value, Mapping):
        return {key: _wire(item) for key, item in value.items()}
    if isinstance(value, tuple):
        return [_wire(item) for item in value]
    return value


class _Record:
    """Shared field mapping for the Rust snake-case JSON representation."""

    __slots__ = ()
    _include_null: ClassVar[frozenset[str]] = frozenset()

    @classmethod
    def from_dict(cls: type[_RecordT], data: Mapping[str, Any]) -> _RecordT:
        values = _object(data)
        return cls(
            **{
                item.name: values[item.name]
                for item in fields(cls)
                if item.init and item.name in values
            }
        )

    def to_dict(self) -> dict[str, Any]:
        result = {}
        for item in fields(self):
            if not item.init:
                continue
            value = getattr(self, item.name)
            if value is not None or item.name in self._include_null:
                result[item.name] = _wire(value)
        return result


class _StringEnum(str, Enum):
    def __str__(self) -> str:
        return self.value


class Gtin(str):
    """A checked GS1 identifier normalized to its 14-digit representation."""

    __slots__ = ()

    def __new__(cls, value: str) -> Gtin:
        value = _text(value)
        if (
            len(value) not in (8, 12, 13, 14)
            or not value.isascii()
            or not value.isdecimal()
            or not value.strip("0")
        ):
            raise ValueError("Invalid GTIN")
        checksum = sum(
            int(digit) * (3 if index % 2 else 1)
            for index, digit in enumerate(reversed(value))
        )
        if checksum % 10:
            raise ValueError("Invalid GTIN check digit")
        return str.__new__(cls, value.zfill(14))


class Unit(str):
    """An extensible measurement unit with an exact, immutable code."""

    __slots__ = ()

    KILOGRAM: ClassVar[Unit]
    GRAM: ClassVar[Unit]
    MILLIGRAM: ClassVar[Unit]
    MICROGRAM: ClassVar[Unit]
    LITER: ClassVar[Unit]
    MILLILITER: ClassVar[Unit]
    KILOCALORIE: ClassVar[Unit]
    KILOJOULE: ClassVar[Unit]
    INTERNATIONAL_UNIT: ClassVar[Unit]

    def __new__(cls, value: str) -> Unit:
        value = _text(value)
        if not value or value.strip(_WHITESPACE) != value or _contains_control(value):
            raise ValueError("Invalid unit code")
        return str.__new__(cls, value)

    @property
    def code(self) -> str:
        return str(self)


Unit.KILOGRAM = Unit("kg")
Unit.GRAM = Unit("g")
Unit.MILLIGRAM = Unit("mg")
Unit.MICROGRAM = Unit("µg")
Unit.LITER = Unit("L")
Unit.MILLILITER = Unit("mL")
Unit.KILOCALORIE = Unit("kcal")
Unit.KILOJOULE = Unit("kJ")
Unit.INTERNATIONAL_UNIT = Unit("IU")


class Nutrient(_StringEnum):
    """Standard nutrient identifiers from the shared registry."""

    ENERGY_KCAL = "energy_kcal"
    ENERGY_KJ = "energy_kj"
    ENERGY_ATWATER_GENERAL = "energy_atwater_general"
    ENERGY_ATWATER_SPECIFIC = "energy_atwater_specific"
    PROTEIN = "protein"
    FAT = "fat"
    SATURATED_FAT = "saturated_fat"
    CHOLESTEROL = "cholesterol"
    CARBOHYDRATES = "carbohydrates"
    CARBOHYDRATE_BY_DIFFERENCE = "carbohydrate_by_difference"
    SUGARS = "sugars"
    FIBER = "fiber"
    SALT = "salt"
    SODIUM = "sodium"
    ALCOHOL = "alcohol"
    CALCIUM = "calcium"
    IRON = "iron"
    MAGNESIUM = "magnesium"
    PHOSPHORUS = "phosphorus"
    POTASSIUM = "potassium"
    VITAMIN_B12 = "vitamin_b12"
    VITAMIN_C = "vitamin_c"


def _nutrient_id(value: str) -> str:
    value = _text(value)
    provider, separator, code = value.partition(":")
    if separator:
        _required_text(provider)
        _required_text(code)
    elif _STANDARD_ID.fullmatch(value) is None:
        raise ValueError("Invalid nutrient identifier")
    return str(value)


class NutritionBasis(_StringEnum):
    STANDARD_AMOUNT = "standard_amount"
    SERVING = "serving"
    CUSTOM = "custom"
    UNKNOWN = "unknown"

    @classmethod
    def _missing_(cls, value: object) -> NutritionBasis | None:
        return cls.UNKNOWN if isinstance(value, str) else None


class PreparationKind(_StringEnum):
    AS_SOLD = "as_sold"
    PREPARED = "prepared"
    OTHER = "other"
    UNKNOWN = "unknown"


class NutrientQualifierKind(_StringEnum):
    LESS_THAN = "less_than"
    LESS_THAN_OR_EQUAL = "less_than_or_equal"
    GREATER_THAN = "greater_than"
    GREATER_THAN_OR_EQUAL = "greater_than_or_equal"
    APPROXIMATE = "approximate"
    OTHER = "other"


class NutrientValueKind(_StringEnum):
    REPORTED = "reported"
    SOURCE_COMPUTED = "source_computed"
    ESTIMATED = "estimated"
    SDK_CALCULATED = "sdk_calculated"
    UNKNOWN = "unknown"

    @classmethod
    def _missing_(cls, value: object) -> NutrientValueKind | None:
        return cls.UNKNOWN if isinstance(value, str) else None


def _other(value: Mapping[str, Any]) -> str:
    if set(value) != {"other"}:
        raise ValueError("Expected a single other variant")
    return _text(value["other"])


@dataclass(frozen=True, slots=True)
class PreparationState:
    kind: PreparationKind = PreparationKind.UNKNOWN
    description: str | None = None

    def __post_init__(self) -> None:
        object.__setattr__(self, "kind", PreparationKind(self.kind))
        if (self.description is not None) != (self.kind is PreparationKind.OTHER):
            raise ValueError("Only the other preparation state carries a description")
        _optional(self.description, _text)

    @classmethod
    def from_wire(cls, value: str | Mapping[str, Any]) -> PreparationState:
        if isinstance(value, Mapping):
            return cls(PreparationKind.OTHER, _other(value))
        return cls(PreparationKind(value))

    def to_wire(self) -> str | dict[str, str]:
        return (
            self.kind.value if self.description is None else {"other": self.description}
        )


@dataclass(frozen=True, slots=True)
class NutrientQualifier:
    kind: NutrientQualifierKind
    description: str | None = None

    def __post_init__(self) -> None:
        object.__setattr__(self, "kind", NutrientQualifierKind(self.kind))
        if (self.description is not None) != (self.kind is NutrientQualifierKind.OTHER):
            raise ValueError("Only the other nutrient qualifier carries a description")
        _optional(self.description, _text)

    @classmethod
    def from_wire(cls, value: str | Mapping[str, Any]) -> NutrientQualifier:
        if isinstance(value, Mapping):
            return cls(NutrientQualifierKind.OTHER, _other(value))
        return cls(NutrientQualifierKind(value))

    def to_wire(self) -> str | dict[str, str]:
        return (
            self.kind.value if self.description is None else {"other": self.description}
        )


@dataclass(frozen=True, slots=True)
class NutritionSource(_Record):
    name: str | None = None
    index: int | None = None
    reference: str | None = None

    def __post_init__(self) -> None:
        _optional(self.name, _text)
        _optional(self.index, lambda index: _unsigned(index, 64))
        _optional(self.reference, _text)


@dataclass(frozen=True, slots=True)
class NutrientAmount(_Record):
    value: float
    unit: Unit
    kind: NutrientValueKind = NutrientValueKind.UNKNOWN
    original_kind: NutrientValueKind | None = None
    source: NutritionSource | None = None
    qualifier: NutrientQualifier | None = None

    def __post_init__(self) -> None:
        object.__setattr__(self, "value", _nonnegative_finite(self.value))
        object.__setattr__(self, "unit", Unit(self.unit))
        object.__setattr__(self, "kind", NutrientValueKind(self.kind))
        object.__setattr__(
            self, "original_kind", _optional(self.original_kind, NutrientValueKind)
        )
        if self.source is not None:
            object.__setattr__(self, "source", _record(self.source, NutritionSource))
        if self.qualifier is not None and not isinstance(
            self.qualifier, NutrientQualifier
        ):
            object.__setattr__(
                self, "qualifier", NutrientQualifier.from_wire(self.qualifier)
            )


@dataclass(frozen=True, slots=True)
class NutritionSet(_Record):
    """Nutrient measurements sharing one source and reference basis."""

    nutrients: Mapping[str, NutrientAmount]
    amount: float | None = None
    unit: Unit | None = None
    basis: NutritionBasis = NutritionBasis.UNKNOWN
    preparation: PreparationState = field(default_factory=PreparationState)
    source: NutritionSource | None = None
    serving_id: str | None = None
    provider_recommended: bool = False

    def __post_init__(self) -> None:
        amount = _optional(self.amount, _nonnegative_finite)
        object.__setattr__(self, "amount", amount)
        object.__setattr__(self, "unit", _optional(self.unit, Unit))
        object.__setattr__(self, "basis", NutritionBasis(self.basis))
        if not isinstance(self.preparation, PreparationState):
            object.__setattr__(
                self, "preparation", PreparationState.from_wire(self.preparation)
            )
        if self.source is not None:
            object.__setattr__(self, "source", _record(self.source, NutritionSource))
        _optional(self.serving_id, _required_text)
        if type(self.provider_recommended) is not bool:
            raise TypeError("Provider recommendation must be boolean")
        values = {}
        for identifier, value in _object(self.nutrients).items():
            identifier = _nutrient_id(identifier)
            if value is not None:
                values[identifier] = _record(value, NutrientAmount)
        object.__setattr__(self, "nutrients", MappingProxyType(values))

    def get(self, nutrient: str | Nutrient) -> NutrientAmount | None:
        """Return the reported value, if any, for a standard or provider-specific ID."""
        return self.nutrients.get(nutrient)

    @property
    def energy_kcal(self) -> NutrientAmount | None:
        return self.get(Nutrient.ENERGY_KCAL)

    @property
    def energy_kj(self) -> NutrientAmount | None:
        return self.get(Nutrient.ENERGY_KJ)

    @property
    def energy_atwater_general(self) -> NutrientAmount | None:
        return self.get(Nutrient.ENERGY_ATWATER_GENERAL)

    @property
    def energy_atwater_specific(self) -> NutrientAmount | None:
        return self.get(Nutrient.ENERGY_ATWATER_SPECIFIC)

    @property
    def protein(self) -> NutrientAmount | None:
        return self.get(Nutrient.PROTEIN)

    @property
    def fat(self) -> NutrientAmount | None:
        return self.get(Nutrient.FAT)

    @property
    def saturated_fat(self) -> NutrientAmount | None:
        return self.get(Nutrient.SATURATED_FAT)

    @property
    def cholesterol(self) -> NutrientAmount | None:
        return self.get(Nutrient.CHOLESTEROL)

    @property
    def carbohydrates(self) -> NutrientAmount | None:
        return self.get(Nutrient.CARBOHYDRATES)

    @property
    def carbohydrate_by_difference(self) -> NutrientAmount | None:
        return self.get(Nutrient.CARBOHYDRATE_BY_DIFFERENCE)

    @property
    def sugars(self) -> NutrientAmount | None:
        return self.get(Nutrient.SUGARS)

    @property
    def fiber(self) -> NutrientAmount | None:
        return self.get(Nutrient.FIBER)

    @property
    def salt(self) -> NutrientAmount | None:
        return self.get(Nutrient.SALT)

    @property
    def sodium(self) -> NutrientAmount | None:
        return self.get(Nutrient.SODIUM)

    @property
    def alcohol(self) -> NutrientAmount | None:
        return self.get(Nutrient.ALCOHOL)

    @property
    def calcium(self) -> NutrientAmount | None:
        return self.get(Nutrient.CALCIUM)

    @property
    def iron(self) -> NutrientAmount | None:
        return self.get(Nutrient.IRON)

    @property
    def magnesium(self) -> NutrientAmount | None:
        return self.get(Nutrient.MAGNESIUM)

    @property
    def phosphorus(self) -> NutrientAmount | None:
        return self.get(Nutrient.PHOSPHORUS)

    @property
    def potassium(self) -> NutrientAmount | None:
        return self.get(Nutrient.POTASSIUM)

    @property
    def vitamin_b12(self) -> NutrientAmount | None:
        return self.get(Nutrient.VITAMIN_B12)

    @property
    def vitamin_c(self) -> NutrientAmount | None:
        return self.get(Nutrient.VITAMIN_C)


@dataclass(frozen=True, slots=True)
class Nutrition(_Record):
    sets: tuple[NutritionSet, ...]

    def __post_init__(self) -> None:
        object.__setattr__(
            self, "sets", _items(self.sets, lambda item: _record(item, NutritionSet))
        )

    def _preferred(
        self, matches: Callable[[NutritionSet], bool]
    ) -> NutritionSet | None:
        candidates = filter(matches, self.sets)
        first = next(candidates, None)
        if first is None or first.provider_recommended:
            return first
        return next((item for item in candidates if item.provider_recommended), first)

    def _standard_amount(self, unit: Unit) -> NutritionSet | None:
        return self._preferred(
            lambda item: item.basis is NutritionBasis.STANDARD_AMOUNT
            and item.amount == 100.0
            and item.unit == unit
        )

    @property
    def per_100g(self) -> NutritionSet | None:
        return self._standard_amount(Unit.GRAM)

    @property
    def per_100ml(self) -> NutritionSet | None:
        return self._standard_amount(Unit.MILLILITER)

    @property
    def per_serving(self) -> NutritionSet | None:
        return self._preferred(lambda item: item.basis is NutritionBasis.SERVING)

    def serving(self, serving_id: str) -> NutritionSet | None:
        return self._preferred(
            lambda item: item.basis is NutritionBasis.SERVING
            and item.serving_id == serving_id
        )


@dataclass(frozen=True, slots=True)
class FoodIdentity(_Record):
    provider_id: str
    external_id: str
    gtin: Gtin | None = None

    def __post_init__(self) -> None:
        _required_text(self.provider_id)
        _required_text(self.external_id)
        object.__setattr__(self, "gtin", _optional(self.gtin, Gtin))


@dataclass(frozen=True, slots=True)
class Provenance(_Record):
    """Source attribution and UTC timestamps retained as exact wire text.

    Use the SDK's shared JSON importer to validate and normalize external timestamps.
    """

    retrieved_at: str
    source_url: str | None = None
    license: str | None = None
    updated_at: str | None = None

    def __post_init__(self) -> None:
        _timestamp(self.retrieved_at)
        _optional(self.source_url, _text)
        _optional(self.license, _text)
        _optional(self.updated_at, _timestamp)


class FoodType(_StringEnum):
    GENERIC = "generic"
    BRANDED = "branded"
    PREPARED = "prepared"
    RESTAURANT = "restaurant"
    SUPPLEMENT = "supplement"
    OTHER = "other"
    UNKNOWN = "unknown"

    @classmethod
    def _missing_(cls, value: object) -> FoodType | None:
        return cls.UNKNOWN if isinstance(value, str) else None


@dataclass(frozen=True, slots=True)
class Serving(_Record):
    id: str
    amount: float
    unit: Unit
    weight_g: float | None = None
    volume_ml: float | None = None
    description: str | None = None

    def __post_init__(self) -> None:
        _required_text(self.id)
        object.__setattr__(self, "unit", Unit(self.unit))
        for name in ("amount", "weight_g", "volume_ml"):
            value = getattr(self, name)
            if value is not None or name == "amount":
                value = _finite(value)
                if value <= 0:
                    raise ValueError("Serving quantity must be positive")
                object.__setattr__(self, name, value)
        _optional(self.description, _text)


@dataclass(frozen=True, slots=True)
class Ingredients(_Record):
    text: str | None = None
    items: tuple[str, ...] | None = None

    def __post_init__(self) -> None:
        _optional(self.text, _text)
        object.__setattr__(self, "items", _optional(self.items, _strings))


@dataclass(frozen=True, slots=True)
class Allergens(_Record):
    contains: tuple[str, ...] | None = None
    traces: tuple[str, ...] | None = None

    def __post_init__(self) -> None:
        object.__setattr__(self, "contains", _optional(self.contains, _strings))
        object.__setattr__(self, "traces", _optional(self.traces, _strings))


@dataclass(frozen=True, slots=True)
class FoodImage(_Record):
    url: str
    role: str | None = None
    language: str | None = None
    license: str | None = None

    def __post_init__(self) -> None:
        _required_text(self.url)
        _optional(self.role, _text)
        _optional(self.language, _text)
        _optional(self.license, _text)


@dataclass(frozen=True, slots=True)
class Packaging(_Record):
    shape: str | None = None
    material: str | None = None
    quantity: str | None = None

    def __post_init__(self) -> None:
        _optional(self.shape, _text)
        _optional(self.material, _text)
        _optional(self.quantity, _text)


@dataclass(frozen=True, slots=True)
class LocalizedFood(_Record):
    name: str | None = None
    description: str | None = None
    ingredients_text: str | None = None

    def __post_init__(self) -> None:
        _optional(self.name, _text)
        _optional(self.description, _text)
        _optional(self.ingredients_text, _text)


@dataclass(frozen=True, slots=True)
class Localization(_Record):
    language: str | None = None
    variants: Mapping[str, LocalizedFood] = field(default_factory=dict)

    def __post_init__(self) -> None:
        _optional(self.language, _text)
        object.__setattr__(
            self,
            "variants",
            MappingProxyType(
                {
                    tag: _record(value, LocalizedFood)
                    for tag, value in _object(self.variants).items()
                }
            ),
        )

    def to_dict(self) -> dict[str, Any]:
        result = _Record.to_dict(self)
        if not self.variants:
            result.pop("variants")
        return result


@dataclass(frozen=True, slots=True)
class Food(_Record):
    """A provider's normalized record, retaining its own identity and provenance."""

    identity: FoodIdentity
    name: str
    provenance: Provenance
    brands: tuple[str, ...] | None = None
    description: str | None = None
    manufacturer: str | None = None
    food_type: FoodType | None = None
    categories: tuple[str, ...] | None = None
    tags: tuple[str, ...] | None = None
    nutrition: Nutrition | None = None
    servings: tuple[Serving, ...] | None = None
    ingredients: Ingredients | None = None
    allergens: Allergens | None = None
    additives: tuple[str, ...] | None = None
    media: tuple[FoodImage, ...] | None = None
    packaging: tuple[Packaging, ...] | None = None
    localization: Localization | None = None
    extensions: Mapping[str, Mapping[str, Any]] | None = field(default=None, repr=False)
    raw_data: str | None = field(default=None, repr=False)

    def __post_init__(self) -> None:
        _required_text(self.name)
        object.__setattr__(self, "identity", _record(self.identity, FoodIdentity))
        object.__setattr__(self, "provenance", _record(self.provenance, Provenance))
        object.__setattr__(self, "food_type", _optional(self.food_type, FoodType))
        _optional(self.description, _text)
        _optional(self.manufacturer, _text)
        for name in ("brands", "categories", "tags", "additives"):
            object.__setattr__(self, name, _optional(getattr(self, name), _strings))
        for name, model in (
            ("nutrition", Nutrition),
            ("ingredients", Ingredients),
            ("allergens", Allergens),
            ("localization", Localization),
        ):
            value = getattr(self, name)
            if value is not None:
                object.__setattr__(self, name, _record(value, model))
        for name, model in (
            ("servings", Serving),
            ("media", FoodImage),
            ("packaging", Packaging),
        ):
            value = getattr(self, name)
            if value is not None:
                object.__setattr__(
                    self, name, _items(value, lambda item: _record(item, model))
                )
        if self.servings is not None:
            ids = {serving.id for serving in self.servings}
            if len(ids) != len(self.servings):
                raise ValueError("Serving IDs must be unique within a food")
        if self.extensions is not None:
            namespaces = _object(self.extensions)
            object.__setattr__(
                self,
                "extensions",
                MappingProxyType(
                    {
                        name: _freeze_json(_object(value))
                        for name, value in namespaces.items()
                    }
                ),
            )
        _optional(self.raw_data, _text)

    @property
    def gtin(self) -> Gtin | None:
        return self.identity.gtin


class DataProfile(_StringEnum):
    BASIC = "basic"
    NUTRITION = "nutrition"
    PRODUCT = "product"
    FULL = "full"
    CUSTOM = "custom"


class FoodField(_StringEnum):
    BRANDS = "brands"
    DESCRIPTION = "description"
    MANUFACTURER = "manufacturer"
    FOOD_TYPE = "food_type"
    CATEGORIES = "categories"
    TAGS = "tags"
    NUTRITION = "nutrition"
    SERVINGS = "servings"
    INGREDIENTS = "ingredients"
    ALLERGENS = "allergens"
    ADDITIVES = "additives"
    MEDIA = "media"
    PACKAGING = "packaging"
    LOCALIZATION = "localization"


class RankingStrategy(_StringEnum):
    DEFAULT = "default"
    PROVIDER_PRIORITY = "provider_priority"
    RELEVANCE = "relevance"
    DATA_COMPLETENESS = "data_completeness"
    CUSTOM = "custom"
    NONE = "none"


class LanguageFallback(_StringEnum):
    ORIGINAL = "original"
    NONE = "none"


class FallbackTrigger(_StringEnum):
    NETWORK = "network"
    TIMEOUT = "timeout"
    RATE_LIMIT = "rate_limit"
    PROVIDER_UNAVAILABLE = "provider_unavailable"
    AUTHENTICATION = "authentication"
    UNSUPPORTED_OPERATION = "unsupported_operation"
    PARSE = "parse"


@dataclass(frozen=True, slots=True)
class FallbackConfig(_Record):
    enabled: bool = False
    providers: tuple[str, ...] | None = None
    triggers: tuple[FallbackTrigger, ...] | None = None
    max_attempts: int | None = None

    def __post_init__(self) -> None:
        _bool(self.enabled)
        if self.providers is not None:
            providers = _collection(self.providers, _required_text)
            if len(set(providers)) != len(providers):
                raise ValueError("Duplicate fallback provider ID")
            object.__setattr__(self, "providers", providers)
        if self.triggers is not None:
            object.__setattr__(
                self, "triggers", _collection(self.triggers, FallbackTrigger)
            )
        _optional(self.max_attempts, lambda count: _unsigned(count, 32))


@dataclass(frozen=True, slots=True)
class SearchFilters(_Record):
    brand: str | None = None
    category: str | None = None
    country: str | None = None

    def __post_init__(self) -> None:
        _optional(self.brand, _text)
        _optional(self.category, _text)
        _optional(self.country, _text)


@dataclass(frozen=True, slots=True)
class QueryOptions(_Record):
    """Optional overrides. None inherits the applicable configured value."""

    providers: tuple[str, ...] | None = None
    profile: DataProfile | None = None
    fields: tuple[FoodField, ...] | None = None
    nutrients: tuple[str, ...] | None = None
    include_extensions: bool | None = None
    include_raw_data: bool | None = None
    page_size: int | None = None
    language: str | None = None
    language_fallback: LanguageFallback | None = None
    fallback_languages: tuple[str, ...] | None = None
    country: str | None = None
    filters: SearchFilters | None = None
    ranking: RankingStrategy | None = None
    provider_priorities: Mapping[str, int] | None = None
    deduplicate: bool | None = None
    bypass_cache: bool | None = None
    fallback: FallbackConfig | None = None

    def __post_init__(self) -> None:
        if self.providers is not None:
            object.__setattr__(self, "providers", _items(self.providers, _text))
        if self.fields is not None:
            object.__setattr__(self, "fields", _collection(self.fields, FoodField))
        if self.nutrients is not None:
            object.__setattr__(
                self, "nutrients", _collection(self.nutrients, _nutrient_id)
            )
        if self.fallback_languages is not None:
            object.__setattr__(
                self, "fallback_languages", _items(self.fallback_languages, _text)
            )
        object.__setattr__(self, "profile", _optional(self.profile, DataProfile))
        _optional(self.include_extensions, _bool)
        _optional(self.include_raw_data, _bool)
        _optional(self.page_size, _positive_u32)
        _optional(self.language, _text)
        object.__setattr__(
            self,
            "language_fallback",
            _optional(self.language_fallback, LanguageFallback),
        )
        _optional(self.country, _text)
        object.__setattr__(self, "ranking", _optional(self.ranking, RankingStrategy))
        _optional(self.deduplicate, _bool)
        _optional(self.bypass_cache, _bool)
        if self.filters is not None:
            object.__setattr__(self, "filters", _record(self.filters, SearchFilters))
        if self.provider_priorities is not None:
            priorities = MappingProxyType(
                {
                    key: _signed32(value)
                    for key, value in _object(self.provider_priorities).items()
                }
            )
            object.__setattr__(self, "provider_priorities", priorities)
        if self.fallback is not None:
            object.__setattr__(self, "fallback", _record(self.fallback, FallbackConfig))


class ErrorCode(_StringEnum):
    NETWORK = "network"
    TIMEOUT = "timeout"
    RATE_LIMIT = "rate_limit"
    AUTHENTICATION = "authentication"
    PROVIDER_UNAVAILABLE = "provider_unavailable"
    UNSUPPORTED_OPERATION = "unsupported_operation"
    INVALID_REQUEST = "invalid_request"
    PARSE = "parse"
    CANCELLED = "cancelled"
    CLIENT_CLOSED = "client_closed"


class InvalidRequestReason(_StringEnum):
    EMPTY_QUERY = "empty_query"
    EMPTY_PROVIDER_SELECTION = "empty_provider_selection"
    INVALID_PROVIDER_ID = "invalid_provider_id"
    DUPLICATE_PROVIDER = "duplicate_provider"
    CONFLICTING_PROVIDER_SELECTION = "conflicting_provider_selection"
    UNKNOWN_PROVIDER = "unknown_provider"
    DISABLED_PROVIDER = "disabled_provider"
    NO_ELIGIBLE_PROVIDER = "no_eligible_provider"
    INVALID_PROVIDER_DEFAULTS = "invalid_provider_defaults"
    MISSING_CUSTOM_RANKER = "missing_custom_ranker"
    INVALID_EXTERNAL_ID = "invalid_external_id"
    EMPTY_BATCH = "empty_batch"
    INVALID_LANGUAGE = "invalid_language"
    DUPLICATE_FALLBACK_LANGUAGE = "duplicate_fallback_language"
    EMPTY_COUNTRY = "empty_country"
    EMPTY_FILTER = "empty_filter"


@dataclass(frozen=True, slots=True)
class ErrorDetails(_Record):
    http_status: int | None = None
    retry_after_millis: int | None = None
    invalid_request: InvalidRequestReason | None = None

    def __post_init__(self) -> None:
        _optional(self.http_status, lambda status: _unsigned(status, 16))
        _optional(self.retry_after_millis, lambda millis: _unsigned(millis, 64))
        object.__setattr__(
            self,
            "invalid_request",
            _optional(self.invalid_request, InvalidRequestReason),
        )


class SdkError(Exception):
    """A stable SDK error with sanitized structured detail."""

    def __init__(
        self, code: ErrorCode | str, details: ErrorDetails | None = None
    ) -> None:
        self._code = ErrorCode(code)
        self._details = (
            ErrorDetails() if details is None else _record(details, ErrorDetails)
        )
        super().__init__(self.code.value)

    @property
    def code(self) -> ErrorCode:
        return self._code

    @property
    def details(self) -> ErrorDetails:
        return self._details

    @classmethod
    def from_dict(cls, data: Mapping[str, Any]) -> SdkError:
        return cls(
            ErrorCode(data["code"]),
            _optional(data.get("details"), ErrorDetails.from_dict),
        )

    def to_dict(self) -> dict[str, Any]:
        return {"code": self.code.value, "details": self.details.to_dict()}

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, SdkError):
            return NotImplemented
        return self._code is other._code and self._details == other._details

    def __hash__(self) -> int:
        return hash((self._code, self._details))

    def __repr__(self) -> str:
        return f"SdkError(code={self._code!r}, details={self._details!r})"


def _error(value: SdkError | Mapping[str, Any]) -> SdkError:
    return value if isinstance(value, SdkError) else SdkError.from_dict(_object(value))


@dataclass(frozen=True, slots=True)
class FoodGroup(_Record):
    primary: Food
    alternatives: tuple[Food, ...] = ()

    def __post_init__(self) -> None:
        object.__setattr__(self, "primary", _record(self.primary, Food))
        alternatives = _items(self.alternatives, lambda item: _record(item, Food))
        object.__setattr__(self, "alternatives", alternatives)


class ProviderOutcomeStatus(_StringEnum):
    SUCCESS = "success"
    PARTIAL = "partial"
    FAILED = "failed"


@dataclass(frozen=True, slots=True)
class ProviderOutcome(_Record):
    status: ProviderOutcomeStatus
    retrieved_count: int | None = None
    total_count: int | None = None
    error: SdkError | None = None

    def __post_init__(self) -> None:
        status = ProviderOutcomeStatus(self.status)
        object.__setattr__(self, "status", status)
        if status is ProviderOutcomeStatus.FAILED:
            if self.retrieved_count is not None or self.total_count is not None:
                raise ValueError("A failed provider outcome cannot include counts")
        else:
            _unsigned(self.retrieved_count, 32)
            _optional(self.total_count, lambda count: _unsigned(count, 64))
        if (self.error is None) != (status is ProviderOutcomeStatus.SUCCESS):
            raise ValueError(
                "Expected an error for a partial or failed provider outcome"
            )
        object.__setattr__(self, "error", _optional(self.error, _error))


@dataclass(frozen=True, slots=True)
class ProviderResult(_Record):
    provider_id: str
    outcome: ProviderOutcome

    def __post_init__(self) -> None:
        _required_text(self.provider_id)
        object.__setattr__(self, "outcome", _record(self.outcome, ProviderOutcome))


def _provider_results(items: Sequence[Any]) -> tuple[ProviderResult, ...]:
    return _items(items, lambda item: _record(item, ProviderResult))


def _food_groups(items: Sequence[Any]) -> tuple[FoodGroup, ...]:
    return _items(items, lambda item: _record(item, FoodGroup))


def _has_partial_results(results: tuple[ProviderResult, ...]) -> bool:
    return any(result.outcome.error is not None for result in results) and any(
        result.outcome.status is not ProviderOutcomeStatus.FAILED for result in results
    )


@dataclass(frozen=True, slots=True)
class SearchResult(_Record):
    items: tuple[FoodGroup, ...]
    has_next_page: bool
    provider_results: tuple[ProviderResult, ...]
    total_count: int | None = None
    _next_page: Callable[..., Awaitable[SearchResult | None]] | None = field(
        default=None, init=False, repr=False, compare=False
    )
    _include_null = frozenset({"total_count"})

    def __post_init__(self) -> None:
        object.__setattr__(self, "items", _food_groups(self.items))
        object.__setattr__(
            self, "provider_results", _provider_results(self.provider_results)
        )
        _optional(self.total_count, lambda count: _unsigned(count, 64))
        if type(self.has_next_page) is not bool:
            raise TypeError("Pagination status must be boolean")

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
        *,
        next_page: Callable[..., Awaitable[SearchResult | None]] | None = None,
    ) -> SearchResult:
        result = super(SearchResult, cls).from_dict(data)
        if result.has_next_page:
            object.__setattr__(result, "_next_page", next_page)
        return result

    async def next_page(
        self, *, cancellation: CancellationToken | None = None
    ) -> SearchResult | None:
        if self._next_page is None:
            return None
        if cancellation is None:
            return await self._next_page()
        return await self._next_page(cancellation)

    @property
    def is_partial(self) -> bool:
        return _has_partial_results(self.provider_results)


@dataclass(frozen=True, slots=True)
class LookupResult(_Record):
    items: tuple[FoodGroup, ...]
    provider_results: tuple[ProviderResult, ...]

    def __post_init__(self) -> None:
        object.__setattr__(self, "items", _food_groups(self.items))
        object.__setattr__(
            self, "provider_results", _provider_results(self.provider_results)
        )

    @property
    def is_partial(self) -> bool:
        return _has_partial_results(self.provider_results)


class BatchItemStatus(_StringEnum):
    FOUND = "found"
    NOT_FOUND = "not_found"
    FAILED = "failed"


@dataclass(frozen=True, slots=True)
class BatchItemOutcome(_Record):
    status: BatchItemStatus
    food: Food | None = None
    error: SdkError | None = None

    def __post_init__(self) -> None:
        status = BatchItemStatus(self.status)
        object.__setattr__(self, "status", status)
        if (self.food is not None) != (status is BatchItemStatus.FOUND):
            raise ValueError("Only a found batch item carries a food record")
        if (self.error is not None) != (status is BatchItemStatus.FAILED):
            raise ValueError("Only a failed batch item carries an error")
        object.__setattr__(
            self, "food", _optional(self.food, lambda value: _record(value, Food))
        )
        object.__setattr__(self, "error", _optional(self.error, _error))


@dataclass(frozen=True, slots=True)
class BatchItem(_Record):
    external_id: str
    outcome: BatchItemOutcome

    def __post_init__(self) -> None:
        _required_text(self.external_id)
        object.__setattr__(self, "outcome", _record(self.outcome, BatchItemOutcome))


@dataclass(frozen=True, slots=True)
class BatchResult(_Record):
    provider_id: str
    items: tuple[BatchItem, ...]

    def __post_init__(self) -> None:
        _required_text(self.provider_id)
        object.__setattr__(
            self, "items", _items(self.items, lambda item: _record(item, BatchItem))
        )

    @property
    def is_partial(self) -> bool:
        return any(
            item.outcome.status is BatchItemStatus.FAILED for item in self.items
        ) and any(
            item.outcome.status is not BatchItemStatus.FAILED for item in self.items
        )


class BatchSupport(_StringEnum):
    NATIVE = "native"
    SDK_EMULATED = "sdk_emulated"
    UNSUPPORTED = "unsupported"


class ProviderStatus(_StringEnum):
    UNKNOWN = "unknown"
    AVAILABLE = "available"
    UNAVAILABLE = "unavailable"
    RATE_LIMITED = "rate_limited"


class ClientLifecycle(_StringEnum):
    CREATED = "created"
    ACTIVE = "active"
    CLOSING = "closing"
    CLOSED = "closed"


@dataclass(frozen=True, slots=True)
class FilterCapabilities(_Record):
    brand: bool = False
    category: bool = False
    country: bool = False

    def __post_init__(self) -> None:
        _bool(self.brand)
        _bool(self.category)
        _bool(self.country)


@dataclass(frozen=True, slots=True)
class LocalizationCapabilities(_Record):
    language: bool = False
    country: bool = False

    def __post_init__(self) -> None:
        _bool(self.language)
        _bool(self.country)


@dataclass(frozen=True, slots=True)
class ProviderRestrictions(_Record):
    allow_caching: bool = False
    allow_raw_data: bool = False
    allow_extensions: bool = False

    def __post_init__(self) -> None:
        _bool(self.allow_caching)
        _bool(self.allow_raw_data)
        _bool(self.allow_extensions)


@dataclass(frozen=True, slots=True)
class ProviderCapabilities(_Record):
    text_search: bool = False
    barcode_lookup: bool = False
    id_lookup: bool = False
    batch_lookup: bool = False
    pagination: bool = False
    upstream_field_selection: bool = False
    filters: FilterCapabilities = field(default_factory=FilterCapabilities)
    localization: LocalizationCapabilities = field(
        default_factory=LocalizationCapabilities
    )
    max_page_size: int | None = None
    max_batch_size: int | None = None
    restrictions: ProviderRestrictions = field(default_factory=ProviderRestrictions)

    def __post_init__(self) -> None:
        for flag in (
            self.text_search,
            self.barcode_lookup,
            self.id_lookup,
            self.batch_lookup,
            self.pagination,
            self.upstream_field_selection,
        ):
            _bool(flag)
        _optional(self.max_page_size, _positive_u32)
        _optional(self.max_batch_size, _positive_u32)
        object.__setattr__(self, "filters", _record(self.filters, FilterCapabilities))
        object.__setattr__(
            self, "localization", _record(self.localization, LocalizationCapabilities)
        )
        object.__setattr__(
            self, "restrictions", _record(self.restrictions, ProviderRestrictions)
        )

    @property
    def batch_support(self) -> BatchSupport:
        if self.batch_lookup:
            return BatchSupport.NATIVE
        if self.id_lookup:
            return BatchSupport.SDK_EMULATED
        return BatchSupport.UNSUPPORTED


@dataclass(frozen=True, slots=True)
class ProviderInfo(_Record):
    id: str
    enabled: bool
    priority: int
    capabilities: ProviderCapabilities
    status: ProviderStatus

    def __post_init__(self) -> None:
        _required_text(self.id)
        _bool(self.enabled)
        _signed32(self.priority)
        object.__setattr__(
            self, "capabilities", _record(self.capabilities, ProviderCapabilities)
        )
        object.__setattr__(self, "status", ProviderStatus(self.status))

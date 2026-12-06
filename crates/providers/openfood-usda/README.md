# USDA FoodData Central provider

`openfood-usda` provides search, FoodData Central ID lookup, barcode verification,
and native batch lookup. Register `UsdaProvider` with the OpenFood SDK to use
the shared transport, deadlines and quotas.

On native platforms, construct `UsdaProvider::new(api_key)` with a locally
supplied key. The adapter sends the key only to the official USDA HTTPS API.
Browser clients can use `UsdaProvider::with_proxy(https_base)` with a
consumer-operated compatible endpoint. The proxy obtains and holds its own
credentials.

Search supports up to 200 results per page and native batches up to 20 IDs.
Barcode lookup verifies the normalized GTIN in the results of a bounded
Branded Foods search. It reports an incomplete search when its page budget is
exhausted. Search filters for brand, category and country and general upstream
field projection are unavailable through this adapter.

FoodData Central data is CC0 1.0. Records retain an official source URL,
retrieval timestamp, and nutrition basis when known. FoodData Central reports
`modifiedDate` and `publicationDate` as date-only values (`YYYY-MM-DD`), so
`Provenance.updated_at` stays `None` unless an RFC 3339 timestamp is supplied
(the adapter never synthesizes a midnight UTC time); when `include_extensions`
is enabled, the raw `modified_date` and `publication_date` strings are retained
under `extensions["usda"]`. Foundation Foods energy
methods are distinct. Branded label values remain separate from values reported
per 100 g or 100 mL. See the [USDA API guide](https://fdc.nal.usda.gov/api-guide/)
and [Branded Foods documentation](https://fdc.nal.usda.gov/GBFPD_Documentation/).

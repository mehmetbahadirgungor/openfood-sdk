# Open Food Facts provider

Create an `OpenFoodFacts` provider with your application's identifying User-Agent and pass it to the OpenFood client. The provider uses the client's injected HTTPS transport and does not require an API key. Browser requests use the browser-managed User-Agent and depend on the endpoint's CORS support. `with_endpoints` accepts compatible consumer-managed HTTPS endpoints.

Product detail requests use Product Opener v3.6. Search uses the privacy-oriented Search-a-licious POST route with current `brands`, `categories` and `countries` filter names. Filter values are OFF taxonomy terms or IDs where supported. Country preferences localize detail requests. Search-a-licious has no documented country preference, and only explicit country filters narrow the result. The provider uses distinct request quotas of 15 product attempts and 10 search attempts per minute. The search cap is a conservative SDK setting while Search-a-licious has no documented quota. Batching uses core-emulated ID lookups.

Search requests use indexed fields for basic product data. Projections requiring rich nutrition, packaging, or other detail-only data use at most four detail lookups per upstream page and retain indexed records if enrichment fails. The provider never combines competing nutrient measurements. Raw responses and extensions are separate opt-ins.

OFF data is attributed under the ODbL and hosted OFF images are identified separately as CC BY-SA. See the [Open Food Facts API and licensing documentation](https://openfoodfacts.github.io/openfoodfacts-server/api/) and the [Search-a-licious field names](https://openfoodfacts.github.io/search-a-licious/users/how-to-upgrade-from-1-4/).

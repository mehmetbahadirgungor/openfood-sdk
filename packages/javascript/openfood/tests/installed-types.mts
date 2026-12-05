import { OpenFoodClient, type FoodProvider, type FoodRanker, type SearchPage } from "openfood";

const provider: FoodProvider = {
  id: "pantry",
  capabilities: { textSearch: true },
  search(request, options) {
    const query: string = request.query;
    const signal: AbortSignal = options.signal;
    return { foods: [], totalCount: BigInt(query.length) + BigInt(signal.aborted) };
  },
};
const ranker: FoodRanker = ({ candidates }) => candidates.map(({ priority }) => BigInt(priority));
const client = new OpenFoodClient({ providers: [provider], ranker });
const result: SearchPage = await client.search("oats", { ranking: "custom" });
const count: bigint | null | undefined = result.totalCount;
void count;
await client.close();

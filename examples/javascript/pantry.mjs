import { OpenFoodClient } from "openfood";

const pantry = {
  id: "pantry",
  capabilities: { textSearch: true },
  search({ query }) {
    const foods = [
      { id: "rolled-oats", name: "Rolled oats" },
      { id: "brown-rice", name: "Brown rice" },
    ].filter(({ name }) => name.toLowerCase().includes(query.toLowerCase()));
    return {
      foods: foods.map(({ id, name }) => ({
        identity: { providerId: "pantry", externalId: id },
        name,
        provenance: { retrievedAt: "2026-01-01T00:00:00Z" },
      })),
      totalCount: BigInt(foods.length),
    };
  },
};

const client = new OpenFoodClient({ providers: [pantry] });
try {
  const result = await client.search("oats");
  for (const { primary } of result.items) {
    console.log(`${primary.name} (${primary.identity.providerId})`);
  }
} finally {
  await client.close();
}

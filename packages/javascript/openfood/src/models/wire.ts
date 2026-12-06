export type JsonValue =
  | null
  | boolean
  | number
  | string
  | readonly JsonValue[]
  | { readonly [key: string]: JsonValue };

export interface Codec<T> {
  readonly read: (value: unknown) => T;
  readonly write: (value: unknown) => JsonValue;
}

export type Decoded<C> = C extends Codec<infer T> ? T : never;

export function invalid(expected: string): never {
  throw new TypeError(`Expected ${expected} in the OpenFood model`);
}

export function object(value: unknown): Readonly<Record<string, unknown>> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    invalid("an object");
  }
  return value as Readonly<Record<string, unknown>>;
}

export function ownValue(value: Readonly<Record<string, unknown>>, key: string): unknown {
  return Object.prototype.hasOwnProperty.call(value, key) ? value[key] : undefined;
}

function primitive<T extends number | string | boolean>(
  accepts: (value: unknown) => value is T,
  expected: string,
): Codec<T> {
  const read = (value: unknown): T => accepts(value) ? value : invalid(expected);
  return { read, write: read };
}

export const text = primitive((value): value is string => typeof value === "string", "a string");

export const boolean = primitive(
  (value): value is boolean => typeof value === "boolean",
  "a boolean",
);

export const number = primitive(
  (value): value is number => typeof value === "number" && Number.isFinite(value),
  "a finite number",
);

export const nonNegativeNumber: Codec<number> = {
  read(value) {
    if (typeof value !== "number" || !Number.isFinite(value) || value < 0) {
      invalid("a non-negative finite number");
    }
    return value === 0 ? 0 : value;
  },
  write(value) {
    if (typeof value !== "number" || !Number.isFinite(value) || value < 0) {
      invalid("a non-negative finite number");
    }
    return value === 0 ? 0 : value;
  },
};

export function integer(min: number, max: number): Codec<number> {
  return primitive(
    (value): value is number =>
      typeof value === "number" && Number.isInteger(value) && value >= min && value <= max,
    "an in-range integer",
  );
}

export const u32 = integer(0, 0xffff_ffff);
export const nonzeroU32 = integer(1, 0xffff_ffff);
export const i32 = integer(-0x8000_0000, 0x7fff_ffff);

const maxU64 = (1n << 64n) - 1n;
const maxSafeInteger = BigInt(Number.MAX_SAFE_INTEGER);

export const u64: Codec<bigint> = {
  read(value) {
    if (typeof value === "number" && Number.isSafeInteger(value) && value >= 0) {
      return BigInt(value);
    }
    if (typeof value === "string" && /^(0|[1-9]\d{0,19})$/u.test(value)) {
      const exact = BigInt(value);
      if (exact <= maxU64 && exact.toString() === value) return exact;
    }
    return invalid("an exact unsigned 64-bit integer");
  },
  write(value) {
    if (typeof value !== "bigint" || value < 0n || value > maxU64) {
      return invalid("an unsigned 64-bit bigint");
    }
    return value <= maxSafeInteger ? Number(value) : value.toString();
  },
};

export function strings<const T extends readonly string[]>(...values: T): Codec<T[number]> {
  return primitive((value): value is T[number] =>
    typeof value === "string" && values.includes(value), "a known SDK identifier");
}

export function optional<T>(codec: Codec<T>): Codec<T | null | undefined> {
  return {
    read: (value) => value === null || value === undefined ? value : codec.read(value),
    write: (value) => value === null ? null : codec.write(value),
  };
}

export function defaulted<T>(codec: Codec<T>, fallback: T): Codec<T> {
  return {
    read: (value) => value === undefined ? fallback : codec.read(value),
    write: (value) => codec.write(value === undefined ? fallback : value),
  };
}

export function array<T>(codec: Codec<T>): Codec<readonly T[]> {
  function entries(value: unknown): readonly unknown[] {
    return Array.isArray(value) ? value : invalid("an array");
  }
  return {
    read: (value) => Object.freeze(Array.from(entries(value), codec.read)),
    write: (value) => Array.from(entries(value), codec.write),
  };
}

export function dictionary<T>(codec: Codec<T>): Codec<Readonly<Record<string, T>>> {
  return {
    read(value) {
      const result = Object.create(null) as Record<string, T>;
      for (const [key, item] of Object.entries(object(value))) {
        result[key] = codec.read(item);
      }
      return Object.freeze(result);
    },
    write: (value) => Object.fromEntries(
      Object.entries(object(value)).map(([key, item]) => [key, codec.write(item)]),
    ),
  };
}

type Fields = Readonly<Record<string, Codec<unknown>>>;
type RecordOf<T extends Fields> = {
  readonly [K in keyof T as undefined extends Decoded<T[K]> ? never : K]: Decoded<T[K]>;
} & {
  readonly [K in keyof T as undefined extends Decoded<T[K]> ? K : never]?:
    Exclude<Decoded<T[K]>, undefined>;
};

export function record<const T extends Fields>(fields: T): Codec<RecordOf<T>> {
  return buildRecord(fields, false);
}

export function strictRecord<const T extends Fields>(fields: T): Codec<RecordOf<T>> {
  return buildRecord(fields, true);
}

function buildRecord<const T extends Fields>(fields: T, rejectUnknownOnWrite: boolean): Codec<RecordOf<T>> {
  const schema = Object.entries(fields).map(([modelKey, codec]) => ({
    modelKey,
    wireKey: modelKey.replace(/[A-Z]/gu, (letter) => `_${letter.toLowerCase()}`),
    codec,
  }));
  const knownModelKeys = rejectUnknownOnWrite ? new Set(schema.map(({ modelKey }) => modelKey)) : undefined;
  return {
    read(value) {
      const input = object(value);
      const properties = schema.flatMap(({ modelKey, wireKey, codec }) => {
        const field = codec.read(ownValue(input, wireKey));
        return field === undefined ? [] : [[modelKey, field]];
      });
      return Object.freeze(Object.fromEntries(properties)) as RecordOf<T>;
    },
    write(value) {
      const input = object(value);
      if (knownModelKeys !== undefined) {
        for (const key of Object.keys(input)) {
          if (!knownModelKeys.has(key)) invalid("known fields");
        }
      }
      return Object.fromEntries(schema.flatMap(({ modelKey, wireKey, codec }) => {
        const field = ownValue(input, modelKey);
        if (field === undefined && codec.read(undefined) === undefined) return [];
        return [[wireKey, codec.write(field)]];
      }));
    },
  };
}

/** A provider-owned JSON value. Its keys are never treated as SDK fields. */
export const json: Codec<JsonValue> = {
  read(value) {
    if (value === null || typeof value === "boolean" || typeof value === "string") return value;
    if (typeof value === "number") return number.read(value);
    if (Array.isArray(value)) return array(json).read(value);
    if (Object.prototype.toString.call(value) !== "[object Object]") invalid("a JSON value");
    return dictionary(json).read(value);
  },
  write(value) {
    if (value === null || typeof value === "boolean" || typeof value === "string") return value;
    if (typeof value === "number") return number.write(value);
    if (Array.isArray(value)) return array(json).write(value);
    if (Object.prototype.toString.call(value) !== "[object Object]") invalid("a JSON value");
    return dictionary(json).write(value);
  },
};

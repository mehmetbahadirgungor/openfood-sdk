export function invalid(expected) {
    throw new TypeError(`Expected ${expected} in the OpenFood model`);
}
export function object(value) {
    if (value === null || typeof value !== "object" || Array.isArray(value)) {
        invalid("an object");
    }
    return value;
}
export function ownValue(value, key) {
    return Object.prototype.hasOwnProperty.call(value, key) ? value[key] : undefined;
}
function primitive(accepts, expected) {
    const read = (value) => accepts(value) ? value : invalid(expected);
    return { read, write: read };
}
export const text = primitive((value) => typeof value === "string", "a string");
export const boolean = primitive((value) => typeof value === "boolean", "a boolean");
export const number = primitive((value) => typeof value === "number" && Number.isFinite(value), "a finite number");
export const nonNegativeNumber = {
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
export function integer(min, max) {
    return primitive((value) => typeof value === "number" && Number.isInteger(value) && value >= min && value <= max, "an in-range integer");
}
export const u32 = integer(0, 0xffff_ffff);
export const nonzeroU32 = integer(1, 0xffff_ffff);
export const i32 = integer(-0x8000_0000, 0x7fff_ffff);
const maxU64 = (1n << 64n) - 1n;
const maxSafeInteger = BigInt(Number.MAX_SAFE_INTEGER);
export const u64 = {
    read(value) {
        if (typeof value === "number" && Number.isSafeInteger(value) && value >= 0) {
            return BigInt(value);
        }
        if (typeof value === "string" && /^(0|[1-9]\d{0,19})$/u.test(value)) {
            const exact = BigInt(value);
            if (exact <= maxU64 && exact.toString() === value)
                return exact;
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
export function strings(...values) {
    return primitive((value) => typeof value === "string" && values.includes(value), "a known SDK identifier");
}
export function optional(codec) {
    return {
        read: (value) => value === null || value === undefined ? value : codec.read(value),
        write: (value) => value === null ? null : codec.write(value),
    };
}
export function defaulted(codec, fallback) {
    return {
        read: (value) => value === undefined ? fallback : codec.read(value),
        write: (value) => codec.write(value === undefined ? fallback : value),
    };
}
export function array(codec) {
    function entries(value) {
        return Array.isArray(value) ? value : invalid("an array");
    }
    return {
        read: (value) => Object.freeze(Array.from(entries(value), codec.read)),
        write: (value) => Array.from(entries(value), codec.write),
    };
}
export function dictionary(codec) {
    return {
        read(value) {
            const result = Object.create(null);
            for (const [key, item] of Object.entries(object(value))) {
                result[key] = codec.read(item);
            }
            return Object.freeze(result);
        },
        write: (value) => Object.fromEntries(Object.entries(object(value)).map(([key, item]) => [key, codec.write(item)])),
    };
}
export function record(fields) {
    return buildRecord(fields, false);
}
export function strictRecord(fields) {
    return buildRecord(fields, true);
}
function buildRecord(fields, rejectUnknownOnWrite) {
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
            return Object.freeze(Object.fromEntries(properties));
        },
        write(value) {
            const input = object(value);
            if (knownModelKeys !== undefined) {
                for (const key of Object.keys(input)) {
                    if (!knownModelKeys.has(key))
                        invalid("known fields");
                }
            }
            return Object.fromEntries(schema.flatMap(({ modelKey, wireKey, codec }) => {
                const field = ownValue(input, modelKey);
                if (field === undefined && codec.read(undefined) === undefined)
                    return [];
                return [[wireKey, codec.write(field)]];
            }));
        },
    };
}
/** A provider-owned JSON value. Its keys are never treated as SDK fields. */
export const json = {
    read(value) {
        if (value === null || typeof value === "boolean" || typeof value === "string")
            return value;
        if (typeof value === "number")
            return number.read(value);
        if (Array.isArray(value))
            return array(json).read(value);
        if (Object.prototype.toString.call(value) !== "[object Object]")
            invalid("a JSON value");
        return dictionary(json).read(value);
    },
    write(value) {
        if (value === null || typeof value === "boolean" || typeof value === "string")
            return value;
        if (typeof value === "number")
            return number.write(value);
        if (Array.isArray(value))
            return array(json).write(value);
        if (Object.prototype.toString.call(value) !== "[object Object]")
            invalid("a JSON value");
        return dictionary(json).write(value);
    },
};

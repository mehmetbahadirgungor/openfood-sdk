export type JsonValue = null | boolean | number | string | readonly JsonValue[] | {
    readonly [key: string]: JsonValue;
};
export interface Codec<T> {
    readonly read: (value: unknown) => T;
    readonly write: (value: unknown) => JsonValue;
}
export type Decoded<C> = C extends Codec<infer T> ? T : never;
export declare function invalid(expected: string): never;
export declare function object(value: unknown): Readonly<Record<string, unknown>>;
export declare function ownValue(value: Readonly<Record<string, unknown>>, key: string): unknown;
export declare const text: Codec<string>;
export declare const boolean: Codec<boolean>;
export declare const number: Codec<number>;
export declare const nonNegativeNumber: Codec<number>;
export declare function integer(min: number, max: number): Codec<number>;
export declare const u32: Codec<number>;
export declare const nonzeroU32: Codec<number>;
export declare const i32: Codec<number>;
export declare const u64: Codec<bigint>;
export declare function strings<const T extends readonly string[]>(...values: T): Codec<T[number]>;
export declare function optional<T>(codec: Codec<T>): Codec<T | null | undefined>;
export declare function defaulted<T>(codec: Codec<T>, fallback: T): Codec<T>;
export declare function array<T>(codec: Codec<T>): Codec<readonly T[]>;
export declare function dictionary<T>(codec: Codec<T>): Codec<Readonly<Record<string, T>>>;
type Fields = Readonly<Record<string, Codec<unknown>>>;
type RecordOf<T extends Fields> = {
    readonly [K in keyof T as undefined extends Decoded<T[K]> ? never : K]: Decoded<T[K]>;
} & {
    readonly [K in keyof T as undefined extends Decoded<T[K]> ? K : never]?: Exclude<Decoded<T[K]>, undefined>;
};
export declare function record<const T extends Fields>(fields: T): Codec<RecordOf<T>>;
export declare function strictRecord<const T extends Fields>(fields: T): Codec<RecordOf<T>>;
/** A provider-owned JSON value. Its keys are never treated as SDK fields. */
export declare const json: Codec<JsonValue>;
export {};

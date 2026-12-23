/** @ghostpaw/souls: evidence-backed identities for agents, on SQLite. */
import type { SoulsDb } from './database.ts';

/** Creates everything but the tables of the traces, which come with the first trace. */
declare function initSoulsTables(db: SoulsDb): void;

export { initSoulsTables };
export type { SoulsDb };
export * from './errors.ts';
export * as errors from './errors.ts';
export * as ether from './ether/index.ts';
export * as read from './read.ts';
export { getSoulsConfig, resolveStrict, traceTablesExist } from './read.ts';
export type * from './skills/index.ts';
export * as skills from './skills/index.ts';
export type * from './soul.ts';
export * as soul from './soul.ts';
export type * from './tools/index.ts';
export * as tools from './tools/index.ts';
export type * from './types.ts';
export * as types from './types.ts';
export * as write from './write.ts';
export { initTraceTables, setSoulsConfig } from './write.ts';

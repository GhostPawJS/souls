// The public surface of @ghostpaw/souls. All behaviour comes from the OCaml core.

export { getSoulsConfig, resolveStrict, traceTablesExist } from '#melange/read.js';
export { install as initSoulsTables } from '#melange/schema.js';
export { initTraceTables, setSoulsConfig } from '#melange/write.js';
export * from './errors.js';
export * as errors from './errors.js';
export * as ether from './ether.js';
export * as read from './read.js';
export * as skills from './skills.js';
export * as soul from './soul.js';
export * as tools from './tools.js';
export * as types from './types.js';
export * as write from './write.js';

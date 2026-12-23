import { run } from '#melange/main.js';
import { serveSoulsMcp } from './mcp.js';

run((dbPath) => serveSoulsMcp({ dbPath }));

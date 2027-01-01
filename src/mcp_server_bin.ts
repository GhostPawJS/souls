import { serveSoulsMcp } from './surface/serve_souls_mcp.ts';

const args = process.argv.slice(2);
let readOnly = false;
let dbPath: string | undefined;
for (let i = 0; i < args.length; i++) {
	if (args[i] === '--read-only') {
		readOnly = true;
		continue;
	}
	if (args[i] !== '--db' || !args[i + 1] || args[i + 1]?.startsWith('--'))
		throw new Error('Usage: node dist/mcp-server.js [--db <path>] [--read-only]');
	dbPath = args[++i];
}
await serveSoulsMcp({ readOnly, ...(dbPath === undefined ? {} : { dbPath }) });

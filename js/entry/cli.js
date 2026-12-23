import { run } from '#melange/main.js';
import { serveSoulsMcp } from './mcp.js';

// A reader that has gone away, like `head`, is no failure: the work is done.
process.stdout.on('error', (error) => {
	if (error.code === 'EPIPE') process.exit(0);
	throw error;
});

run((dbPath) => serveSoulsMcp({ dbPath }));

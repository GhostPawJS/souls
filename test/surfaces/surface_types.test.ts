import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createMcpServer } from '@ghostpaw/souls/mcp';

test('default error predicate includes clarification but accepts ordinary objects', async () => {
	const isError = async (value: unknown) => {
		const server = createMcpServer({
			name: 'test',
			version: '1',
			tools: [
				{ name: 't', description: '', inputSchema: { type: 'object' }, handler: () => value },
			],
			context: () => null,
		});
		await server.handleMessage({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} });
		const reply = await server.handleMessage({
			jsonrpc: '2.0',
			id: 2,
			method: 'tools/call',
			params: { name: 't', arguments: {} },
		});
		return (reply as { result: { isError?: boolean } }).result.isError ?? false;
	};
	for (const value of [
		{ ok: false, outcome: 'error' },
		{ ok: false, outcome: 'needs_clarification' },
	])
		assert.equal(await isError(value), true);
	for (const value of [null, [], 0, { ok: true }, { error: 'text' }])
		assert.equal(await isError(value), false);
});

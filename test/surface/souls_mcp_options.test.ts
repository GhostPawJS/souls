import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createSoulsMcpServer } from '@ghostpaw/souls/mcp';
import { soulsTools } from '../support/api.ts';
import { openSoulsDb, soulsMcpSurfaceTools } from '../support/core.ts';

interface Described {
	name: string;
	annotations: Record<string, boolean>;
}

test('MCP bindings preserve the registry and describe local side effects', async () => {
	const db = await openSoulsDb(':memory:');
	try {
		const server = createSoulsMcpServer({ db });
		const ask = async <T>(method: string, params: object): Promise<T> =>
			((await server.handleMessage({ jsonrpc: '2.0', id: 1, method, params })) as { result: T })
				.result;
		const { serverInfo } = await ask<{ serverInfo: { name: string } }>('initialize', {});
		assert.equal(serverInfo.name, 'ghostpaw-souls');
		const { tools } = await ask<{ tools: Described[] }>('tools/list', {});
		assert.deepEqual(
			tools.map((tool) => tool.name),
			soulsTools.map((tool) => tool.name),
		);
		for (const { name, annotations } of tools) {
			const readOnly = soulsMcpSurfaceTools.find((tool) => tool.name === name)?.readOnly;
			assert.equal(annotations.readOnlyHint, readOnly);
			assert.equal(annotations.idempotentHint, readOnly);
			assert.equal(annotations.openWorldHint, false);
			assert.equal(
				annotations.destructiveHint,
				['manage_soul', 'refine_soul', 'level_up_soul'].includes(name),
			);
		}
		const result = await ask<{ structuredContent: { ok: boolean } }>('tools/call', {
			name: 'manage_soul',
			arguments: {
				action: 'create',
				name: 'Reviewer',
				essence: 'Read intent',
				description: 'Review identity',
			},
		});
		assert.ok(result.structuredContent.ok);
	} finally {
		db.close();
	}
});

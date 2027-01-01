import type { SoulsDb } from '../database.ts';
import { createMcpServer } from '../surfaces/mcp_server.ts';
import { serveMcpStdio } from '../surfaces/mcp_stdio.ts';
import { openSoulsDb } from './open_souls_db.ts';
import { resolveSoulsDbPath } from './resolve_souls_db_path.ts';
import { soulsMcpOptions } from './souls_mcp_options.ts';

export function soulsServer(options: Parameters<typeof serveSoulsMcp>[0] = {}) {
	const path = options.dbPath ?? resolveSoulsDbPath();
	let memory: Promise<SoulsDb> | undefined;
	const config = soulsMcpOptions(() => options.db as SoulsDb);
	const tools = config.tools.map((tool) => ({
		...tool,
		async handler(db: SoulsDb, input: Record<string, unknown>) {
			if (options.readOnly && !tool.readOnly) throw new Error('--read-only refuses writes');
			if (db) return tool.handler(db, input);
			// Keep in-memory writes visible to later calls on this server.
			if (path === ':memory:' && (memory || !tool.readOnly)) {
				memory ??= openSoulsDb(path);
				return tool.handler(await memory, input);
			}
			const owned = await openSoulsDb(path, { readOnly: !!tool.readOnly });
			try {
				return await tool.handler(owned, input);
			} finally {
				owned.close();
			}
		},
	}));
	return {
		server: createMcpServer({ ...config, tools }),
		close: async () => (await memory)?.close(),
	};
}

export async function serveSoulsMcp(
	options: { db?: SoulsDb; dbPath?: string; readOnly?: boolean } = {},
): Promise<void> {
	const { server, close } = soulsServer(options);
	try {
		await serveMcpStdio(server);
	} finally {
		await close();
	}
}

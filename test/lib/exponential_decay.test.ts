import { ok, strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import type { ShardRecord } from '../support/api.ts';
import { clusterShards } from '../support/core.ts';

const DAY = 86_400_000;
/** The freshness of a shard that is so many days old. */
const freshness = (days: number): number => {
	const createdAt = Date.now() - days * DAY;
	const shard = { id: 1, content: 'Seen', source: 'test', soulIds: [], traitIds: [], tags: [] };
	const record = { ...shard, status: 'pending', sealed: false, createdAt, updatedAt: createdAt };
	return clusterShards([record as ShardRecord])[0]?.avgFreshness as number;
};

describe('freshness', () => {
	it('is 1 at age 0', () => {
		ok(Math.abs(freshness(0) - 1) < 1e-6);
	});

	it('is a value between 0 and 1 for positive ages', () => {
		const val = freshness(30);
		ok(val > 0 && val < 1);
	});

	it('decreases as age increases', () => {
		ok(freshness(10) > freshness(60));
	});

	it('falls to 1/e in 60 days', () => {
		strictEqual(freshness(60).toFixed(6), Math.exp(-1).toFixed(6));
	});
});

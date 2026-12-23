import { deepStrictEqual, ok, strictEqual } from 'node:assert/strict';
import { describe, it } from 'node:test';
import { clusterTexts, trigramJaccard } from '../support/core.ts';

describe('clusterTexts', () => {
	it('returns empty array for empty input', () => {
		strictEqual(clusterTexts([], 0.5).length, 0);
	});

	it('puts each item in its own cluster when nothing is similar', () => {
		strictEqual(clusterTexts(['apple', 'banana', 'cherry'], 1).length, 3);
	});

	it('merges items that share similarity above threshold', () => {
		const clusters = clusterTexts(['red apple', 'red apples', 'banana'], 0.5);
		strictEqual(clusters.length, 2);
		const bigCluster = clusters.find((members) => members.length === 2);
		ok(bigCluster);
		ok(bigCluster.includes(0));
		ok(bigCluster.includes(1));
	});

	it('merges transitive bridges while preserving member and cluster order', () => {
		const texts = ['abcdefgh', 'efghijkl', 'zzzz', 'cdefghij'];
		ok(trigramJaccard('abcdefgh', 'cdefghij') >= 0.25);
		ok(trigramJaccard('efghijkl', 'cdefghij') >= 0.25);
		ok(trigramJaccard('abcdefgh', 'efghijkl') < 0.25);
		deepStrictEqual(clusterTexts(texts, 0.25), [[0, 3, 1], [2]]);
	});
});

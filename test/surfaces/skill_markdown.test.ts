import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { soulsSkills, soulsTools } from '../support/api.ts';
import { renderSkillMarkdown } from '../support/core.ts';

const document = renderSkillMarkdown();

test('skill output has deterministic frontmatter, CLI, MCP and references', () => {
	assert.equal(document, renderSkillMarkdown());
	assert.doesNotMatch(document, /references\//);
	assert.ok(document.startsWith('---\nname: souls\ndescription: '));
	for (const expected of [
		'MCP:',
		'ghostpaw-souls call <tool>',
		...soulsSkills.map((skill) => `ghostpaw-souls skill ${skill.name}\`: ${skill.description}`),
		...soulsTools.map((tool) => tool.name),
		'Read-only.',
		'| action | string | yes |',
	])
		assert.ok(document.includes(expected), expected);
});

test('skill metadata is within the limits of agent skills', () => {
	const [, name = '', description = ''] =
		/^---\nname: (.*)\ndescription: (.*)\n/.exec(document) ?? [];
	assert.match(name, /^[a-z0-9]+(-[a-z0-9]+)*$/);
	assert.ok(name.length <= 64);
	assert.ok(description.length > 0 && description.length <= 1024);
	assert.match(description, /Use when/);
});

test('published documents are the rendered one', () => {
	for (const path of ['SKILL.md', 'skills/souls/SKILL.md'])
		assert.equal(readFileSync(path, 'utf8'), document);
});

test('release install opens the skill and npm fallback closes it', () => {
	assert.match(document, /^# .+\n\n## Install\n/m);
	const [body, fallback] = document.split('## Without the binary');
	assert.ok(body?.includes('install.sh | sh'));
	assert.ok(body?.includes('install.ps1 | iex'));
	assert.ok(body?.includes('~/.local/bin/ghostpaw-souls'));
	assert.doesNotMatch(body ?? '', /npx|npm|Node/);
	assert.ok(fallback?.includes('npx -y @ghostpaw/souls ...'));
	assert.ok(fallback?.includes('Node 24+'));
	assert.ok(fallback?.includes('as a library'));
});

test('nested objects show required fields and small optional fields', () => {
	assert.match(document, /\| plan.newEssence \| string \| yes \|/);
	assert.match(document, /\| shards\[\].content \| string \| yes \|/);
	assert.match(document, /\| shards\[\].sealed \| boolean \| no \|/);
});

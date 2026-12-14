// Builds the v2 workflow scripts from the v1 scripts (charters and prompts are reused verbatim) plus the
// v2 pieces in this folder, then syntax-checks every workflow script here.
//   node tools/workflows/compose.mjs <dir holding the v1 scripts>
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const srcDir = process.argv[2]
const read = f => fs.readFileSync(f, 'utf8').replace(/\r\n/g, '\n')
const must = (text, needle, label) => { if (!text.includes(needle)) throw new Error('anchor not found: ' + label) }

const KEEP = 'Keep the summary field of your report under 120 words.'
const BUDGET = [
	'Budget discipline (an earlier attempt at this project died on a usage limit with almost nothing saved; do not repeat that):',
	'- WRITE EARLY: save every file to disk the moment it is drafted. Never hold more than one file of unwritten work.',
	'- RESUME: files you own may already exist from an interrupted attempt. Check first; keep what is good; finish what is missing.',
	'- FEW ROUND TRIPS: every tool round re-sends your whole context. Batch independent tool calls into one message (read several files at once, write several files at once). Never re-read a file you just wrote. Do not explore beyond what your task needs.',
	'- Decide and move: put design decisions in code comments or your spec, not in long deliberation.',
].join('\n')

const META_BUILD = [
	'export const meta = {',
	"  name: 'wagyu-build-v2',",
	"  description: 'Wagyu Empire build v2: wave 1 (kernel, simulation, persistence, server, UI kit, world) then wave 2 (client shell, screens, client world) with as-built specs',",
	'  phases: [',
	"    { title: 'Wave 1', detail: '12 groups build against the frames in parallel' },",
	"    { title: 'Wave 2', detail: '6 client groups build against real wave-1 code' },",
	'  ],',
	'}',
].join('\n')

if (srcDir) {
	// ---- game build ----
	{
		const t = read(path.join(srcDir, 'wagyu-foundation-build-wf_c71e743e-e2b.js'))
		const start = t.indexOf('const ROOT = args.root')
		const cut = t.indexOf('const specPrompt = g =>')
		if (start < 0 || cut < 0) throw new Error('build v1 anchors not found')
		let body = t.slice(start, cut)
		must(body, KEEP, 'build RULES')
		body = body.replace(KEEP, () => BUDGET + '\n' + KEEP)
		fs.writeFileSync(path.join(here, 'build-v2.js'), META_BUILD + '\n\n' + body + read(path.join(here, 'build-v2.tail.js')))
	}
	// ---- marketing ----
	{
		let t = read(path.join(srcDir, 'wagyu-marketing-prep-wf_8ea2127e-c61.js'))
		t = t.split('agent(').join('A(')
		must(t, 'const ROOT = args.root\n', 'marketing ROOT')
		t = t.replace('const ROOT = args.root\n', () => 'const ROOT = args.root\n\n' + read(path.join(here, 'marketing-v2.header.js')) + '\n')
		must(t, KEEP, 'marketing MRULES')
		t = t.replace(KEEP, () => BUDGET + '\n' + KEEP)
		const oldResearch = 'const research = await parallel(RESEARCH.map(researchAgent))'
		must(t, oldResearch, 'marketing research barrier')
		t = t.replace(oldResearch, () => read(path.join(here, 'marketing-v2.research.js')).trimEnd())
		fs.writeFileSync(path.join(here, 'marketing-v2.js'), t)
	}
}

// ---- reconciliation round: the team charters of build-v2.js + reconcile-v1.tail.js (needs no v1 scripts) ----
{
	const b = read(path.join(here, 'build-v2.js'))
	const start = b.indexOf('const ROOT = args.root')
	const cut = b.indexOf('// ---------------------------------------------------------------------------------------------\n// v2 orchestration.')
	if (start < 0 || cut < 0) throw new Error('build-v2 anchors not found')
	const META_REC = [
		'export const meta = {',
		"  name: 'wagyu-reconcile',",
		"  description: 'Reconciliation round: each team applies the requests other teams addressed to it and clears the mechanical findings in its own files',",
		"  phases: [{ title: 'Reconcile', detail: 'one agent per team, in parallel' }],",
		'}',
	].join('\n')
	fs.writeFileSync(path.join(here, 'reconcile-v1.js'), META_REC + '\n\n' + b.slice(start, cut) + read(path.join(here, 'reconcile-v1.tail.js')))
}

const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor
let bad = 0
for (const f of fs.readdirSync(here).filter(f => /^(build-v\d+|marketing-v\d+|headless-v\d+|mocks-v\d+|reconcile-v\d+)\.js$/.test(f)).sort()) {
	const src = read(path.join(here, f))
	try {
		if (!/^export const meta = \{/.test(src)) throw new Error('script must begin with export const meta')
		new AsyncFunction('agent', 'parallel', 'pipeline', 'phase', 'log', 'args', 'budget', 'workflow', src.replace(/^export const meta/, 'const meta'))
		const agents = (src.match(/label: '/g) || []).length
		console.log(`syntax ok  ${f}  ${src.split('\n').length} lines, ${(src.length / 1024).toFixed(0)} KB, ${agents} labelled agent call sites`)
	} catch (e) {
		bad++
		console.log(`SYNTAX ERROR  ${f}: ${e.message}`)
	}
}
process.exit(bad ? 1 : 0)

// Routes cross-team requests to per-team inboxes.
//   node tools/route-requests.mjs [--since <inboxDirOfPreviousRound>]
// Source lines in design/requests/<From>.md look like:   -> <Target>[ / <Target> ...] | <file> | <what is needed>
// Output: design/inbox/<Team>.md (regenerated whole), one line per request, and a summary on stdout.
// A request already present in design/inbox/<Team>.seen.txt (written by this tool) is marked "(seen)" so a
// later round can tell old requests from new ones.
import fs from 'node:fs'
import path from 'node:path'

const reqDir = 'design/requests'
const outDir = 'design/inbox'
const TEAM = /\b(K|G\d+[ab]?|orchestrator)\b/gi
const CANON = new Map(['K', 'G1', 'G2', 'G3', 'G4', 'G5', 'G6a', 'G6b', 'G7', 'G8', 'G9a', 'G9b', 'G10', 'G11', 'G12a', 'G12b', 'G13a', 'G13b', 'orchestrator'].map(t => [t.toLowerCase(), t]))

const inbox = new Map()
const unrouted = []
let total = 0

if (!fs.existsSync(reqDir)) {
	console.log('RESULT requests=0 teams=0 unrouted=0 (no design/requests directory)')
	process.exit(0)
}

for (const f of fs.readdirSync(reqDir).filter(f => f.endsWith('.md')).sort()) {
	const from = f.replace(/\.md$/, '')
	const lines = fs.readFileSync(path.join(reqDir, f), 'utf8').split(/\r?\n/)
	for (const line of lines) {
		const m = /^\s*(?:[-*]\s*)?->\s*([^|]+)\|(.*)$/.exec(line)
		if (!m) continue
		total++
		const rest = m[2].trim()
		const targets = new Set()
		for (const t of m[1].matchAll(TEAM)) {
			const canon = CANON.get(t[1].toLowerCase())
			if (canon) targets.add(canon)
		}
		// broadcasts: "ALL core groups" = the simulation teams, "ALL screen groups" = the screen teams, "ALL" = every team
		if (targets.size === 0 && /\ball\b/i.test(m[1])) {
			const group = /core|system|sim/i.test(m[1])
				? ['G1', 'G2', 'G3', 'G4', 'G5', 'G6a', 'G6b']
				: /screen|client|ui/i.test(m[1])
					? ['G9b', 'G10', 'G11', 'G12a', 'G12b', 'G13b']
					: [...CANON.values()].filter(t => t !== 'orchestrator')
			for (const t of group) targets.add(t)
		}
		if (targets.size === 0) {
			unrouted.push(`${from}: ${line.trim()}`)
			continue
		}
		for (const team of targets) {
			if (!inbox.has(team)) inbox.set(team, [])
			inbox.get(team).push({ from, rest })
		}
	}
}

fs.mkdirSync(outDir, { recursive: true })
const summary = []
for (const team of [...inbox.keys()].sort()) {
	const seenFile = path.join(outDir, team + '.seen.txt')
	const seen = new Set(fs.existsSync(seenFile) ? fs.readFileSync(seenFile, 'utf8').split(/\r?\n/).filter(Boolean) : [])
	const items = inbox.get(team)
	let fresh = 0
	const out = items.map(it => {
		const key = `${it.from} | ${it.rest}`
		const isNew = !seen.has(key)
		if (isNew) fresh++
		return `- ${isNew ? 'NEW' : 'seen'} | from ${it.from} | ${it.rest}`
	})
	fs.writeFileSync(
		path.join(outDir, team + '.md'),
		`# Requests addressed to ${team}\n\nRouted mechanically from design/requests/*.md. One line per request: NEW or seen (already routed in an earlier round) | who asks | which file | what they need.\n\n${out.join('\n')}\n`,
	)
	// Only --mark records the current requests as "seen" (do it when a round that will handle them is launched).
	if (process.argv.includes('--mark')) fs.writeFileSync(seenFile, items.map(it => `${it.from} | ${it.rest}`).join('\n') + '\n')
	summary.push(`${team}=${items.length}${fresh !== items.length ? `(${fresh} new)` : ''}`)
}
if (unrouted.length) fs.writeFileSync(path.join(outDir, '_unrouted.md'), unrouted.map(u => '- ' + u).join('\n') + '\n')
console.log(summary.join('  '))
console.log(`RESULT requests=${total} teams=${inbox.size} unrouted=${unrouted.length}`)

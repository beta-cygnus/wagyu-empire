// Salvages the work of agents that died before writing their deliverable (usage limit, crash).
// Reads agent transcripts (JSONL) and writes a compact digest per agent: what it searched, what it
// fetched, the notes it wrote to itself. Tool results are truncated; local file reads are skipped.
//
//   node tools/salvage-transcripts.mjs <transcriptDir> <outDir> [--only <substring of the prompt>]
import fs from 'node:fs'
import path from 'node:path'

const [dir, outDir] = process.argv.slice(2)
const onlyIdx = process.argv.indexOf('--only')
const only = onlyIdx > 0 ? process.argv[onlyIdx + 1] : null
if (!dir || !outDir) {
	console.error('usage: node tools/salvage-transcripts.mjs <transcriptDir> <outDir> [--only <text>]')
	process.exit(2)
}
fs.mkdirSync(outDir, { recursive: true })

const LIMITS = { WebSearch: 1400, WebFetch: 2200, default: 500 }
const SKIP_RESULTS = new Set(['Read', 'Write', 'Edit', 'Glob', 'Grep', 'ToolSearch', 'StructuredOutput'])

const textOf = c => typeof c === 'string' ? c : Array.isArray(c) ? c.map(b => (b && b.type === 'text') ? b.text : '').join('\n') : ''
const clip = (s, n) => s.length > n ? s.slice(0, n) + ` …[+${s.length - n} chars]` : s

let total = 0
for (const file of fs.readdirSync(dir).filter(f => f.startsWith('agent-') && f.endsWith('.jsonl')).sort()) {
	const lines = fs.readFileSync(path.join(dir, file), 'utf8').split('\n').filter(Boolean)
	const toolNames = new Map()
	const out = []
	let prompt = ''
	const counts = {}
	for (const line of lines) {
		let o
		try { o = JSON.parse(line) } catch { continue }
		const msg = o.message
		if (!msg || !msg.content) continue
		if (o.type === 'user' && !prompt) {
			prompt = textOf(msg.content)
			continue
		}
		const blocks = Array.isArray(msg.content) ? msg.content : [{ type: 'text', text: String(msg.content) }]
		for (const b of blocks) {
			if (!b) continue
			if (b.type === 'text' && b.text && b.text.trim()) {
				out.push(`\n### note\n${b.text.trim()}`)
			} else if (b.type === 'tool_use') {
				toolNames.set(b.id, b.name)
				counts[b.name] = (counts[b.name] || 0) + 1
				if (b.name === 'WebSearch') out.push(`\n### search: ${b.input && b.input.query}`)
				else if (b.name === 'WebFetch') out.push(`\n### fetch: ${b.input && b.input.url}\nasked: ${clip(String((b.input && b.input.prompt) || ''), 200)}`)
				else if (b.name === 'Write') out.push(`\n### wrote file: ${b.input && b.input.file_path}`)
			} else if (b.type === 'tool_result') {
				const name = toolNames.get(b.tool_use_id) || 'default'
				if (SKIP_RESULTS.has(name)) continue
				const text = textOf(b.content).trim()
				if (!text) continue
				out.push(clip(text, LIMITS[name] || LIMITS.default))
			}
		}
	}
	if (only && !prompt.includes(only)) continue
	const role = (prompt.match(/ROLE:\s*([^\n.]+)/) || prompt.match(/You are ([^\n.]{0,80})/) || [null, file])[1].trim()
	const slug = role.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 48) || file
	const head = `# Salvaged working notes — ${role}\n\nSource: transcript of an agent that was cut off by a usage limit before writing its deliverable.\n` +
		`UNVERIFIED raw material: search queries, fetched URLs with truncated extracts, and the agent's own notes.\n` +
		`Tool calls: ${Object.entries(counts).map(([k, v]) => `${k}=${v}`).join(', ')}\n` +
		`Assignment (first 600 chars): ${clip(prompt.replace(/\s+/g, ' '), 600)}\n`
	const body = head + out.join('\n') + '\n'
	const target = path.join(outDir, `${slug}__${file.slice(6, 14)}.md`)
	fs.writeFileSync(target, body)
	total += body.length
	console.log(`${path.basename(target)}  ${(body.length / 1024).toFixed(0)} KB  ${Object.entries(counts).map(([k, v]) => `${k}=${v}`).join(' ')}`)
}
console.log(`RESULT digests written, total ${(total / 1024).toFixed(0)} KB`)

// ---------------------------------------------------------------------------------------------
// v2 orchestration. The first attempt (specs -> audit -> builds -> verifies, 49 agents on the
// most expensive model tier) died on a usage limit with nothing finished. v2: two build waves,
// as-built specs instead of a spec stage, cross-team wiring pinned in GAME_FRAME section 12,
// mechanical verification afterwards, builders on a tier with its own allowance.
// ---------------------------------------------------------------------------------------------
const EXTRA_SPEC = {
  K: 'design/specs/K_Kernel.md', G7: 'design/specs/G7_Data.md',
  G10: 'design/specs/G10_ScreensA.md', G11: 'design/specs/G11_ScreensB.md',
  G12a: 'design/specs/G12a_ScreensC.md', G12b: 'design/specs/G12b_ScreensD.md',
}
const specOf = g => g.specFile || EXTRA_SPEC[g.key]
const WAVE2 = ['G9b', 'G10', 'G11', 'G12a', 'G12b', 'G13b']
const isWave2 = g => WAVE2.indexOf(g.key) >= 0

const WAVE_NOTE = {
  1: `You are in WAVE 1 (kernel, simulation systems, persistence, server, UI kit, world server). Every other wave-1 group is coding at this same moment, so their code may not exist yet: code against the frames. GAME_FRAME section 5 has the exact cross-group function signatures and GAME_FRAME section 12 pins the shared ids, config shapes, flag grants and event payloads. Exception: kernel files under src/shared/Core that already exist are ground truth for the kernel API.`,
  2: `You are in WAVE 2 (client shell, screens, client world). Wave 1 is finished: the simulation, server and UI kit exist on disk and every wave-1 group left an AS-BUILT summary in design/specs/. Read the summaries your charter names (plus design/specs/K_Kernel.md); they describe real code. When a summary is ambiguous or silent, open the owning source file: the code is ground truth. Never guess a command name, state path, event payload or Kit function.
The other wave-2 groups are coding at this same moment. design/specs/G9b_App.md is the FROZEN public API of the client shell: screens and world modules code against it exactly as written while group G9b implements it.`,
}
const G9B_NOTE = `Special rule for G9b: design/specs/G9b_App.md already exists and four screen teams plus the world team are coding against it at this moment. Treat every signature, field name and behaviour in it as frozen and implement it exactly. Where it conflicts with the frames, the frames win: implement the frame's version, correct that passage of the spec, and list the change under requests so the screen teams hear about it. Otherwise only append an "Implementation notes" section.`

const v2Prompt = g => `${RULES}

${g.charter}

HOW THIS RUN WORKS (this overrides anything in the charter about a "spec stage", an "audit", or another group's spec "being written now"): there is one stage, BUILD, in two waves.
${WAVE_NOTE[isWave2(g) ? 2 : 1]}
${g.key === 'G9b' ? G9B_NOTE : ''}
Order of work:
1. Read both frames (GAME_FRAME section 12 is new and binding). If ${specOf(g)} already exists it is this group's own earlier draft, possibly unfinished: read it and build to it where it is sound. List which of your files already exist and continue from them.
2. Implement every file your group owns, completely, saving each file to disk as soon as it is written.
3. Pure modules get thorough specs under tests/specs (TECH_FRAME section 5).
4. LAST, make ${specOf(g)} the AS-BUILT interface summary that other teams code against: exact and skimmable, types and tables over prose, describing the code as it really is. For simulation groups: state slice type; every command (full name, args, result, error codes); events emitted with payload fields; exported functions with signatures; modifiers consumed and contributed; unlock flags granted and checked; stat keys bumped; state.derived fields for the UI; the content ids you shipped. For client groups: the public API (signatures, props, one example each), screen ids, onOpen params, and every HintId you set. Aim for under 250 lines unless you are documenting an API that others call (G9a, G9b, G8, G13a). If a longer draft already exists, correct what differs instead of rewriting it.
5. Cross-group needs go to design/requests/${g.key}.md (TECH_FRAME section 8).
Tests: if .tools/lune/lune.exe exists, run your specs, fix until green and put the final RESULT line in testsRun. Otherwise set testsRun to "not executed" and desk-check every file once, carefully, for Luau syntax, nil paths and contract mismatches. A mechanical checker (parser, undefined-name and cross-reference analysis) runs over your code afterwards.
Report linesOfCode as the total lines you wrote.`

const TIER = { model: 'opus', effort: 'high' }
const runGroup = (g, wave) => agent(v2Prompt(g), { label: 'build:' + g.key, phase: 'Wave ' + wave, schema: RESULT, model: TIER.model, effort: TIER.effort })
const slimV2 = (r, g) => r
  ? { key: g.key, summary: r.summary, files: (r.filesWritten || []).length, loc: r.linesOfCode, openIssues: r.openIssues, requests: r.requests, tests: r.testsRun, startedAt: r.startedAt, finishedAt: r.finishedAt }
  : { key: g.key, failed: true }

const W1 = GROUPS.filter(g => !isWave2(g))
const W2 = GROUPS.filter(isWave2)

phase('Wave 1')
log('Wave 1: ' + W1.map(g => g.key).join(' ') + ' on ' + TIER.model)
const r1 = await parallel(W1.map(g => () => runGroup(g, 1)))
const failed1 = W1.filter((g, i) => !r1[i]).map(g => g.key)
if (failed1.length > 0) {
  log('Wave 1 incomplete (' + failed1.join(' ') + '): wave 2 not started. Resume this run to retry only the failed groups.')
  return { wave1: r1.map((r, i) => slimV2(r, W1[i])), wave2: 'not started', failed: failed1 }
}

phase('Wave 2')
log('Wave 2: ' + W2.map(g => g.key).join(' '))
const r2 = await parallel(W2.map(g => () => runGroup(g, 2)))
return {
  wave1: r1.map((r, i) => slimV2(r, W1[i])),
  wave2: r2.map((r, i) => slimV2(r, W2[i])),
  failed: W2.filter((g, i) => !r2[i]).map(g => g.key),
}

// v2: a model tier per role (none on the scarce top tier), limit-safe prompts, salvaged research.
const TIERS = {
  research: ['sonnet', 'medium'], condense: ['sonnet', 'medium'], pipeline: ['opus', 'high'],
  strategy: ['opus', 'high'], critique: ['sonnet', 'high'], writers: ['opus', 'medium'],
  kit: ['sonnet', 'medium'], 'game-hooks': ['opus', 'high'], qa: ['opus', 'high'], 'calendar+runbook': ['sonnet', 'medium'],
}
const A = (prompt, opts) => {
  const t = TIERS[String(opts.label).split(':')[0]] || ['opus', 'high']
  return agent(prompt, Object.assign({}, opts, { model: t[0], effort: t[1] }))
}

export const meta = {
  name: 'wagyu-video-review',
  description: 'Review every rendered marketing video frame by frame against the current game and the platform rules, fix the storyboards, then fix what is systemic in the render pipeline',
  phases: [
    { title: 'Review', detail: 'one reviewer per batch of videos: contact sheets, claims, captions, fixes to the storyboards' },
    { title: 'Pipeline', detail: 'systemic fixes in the renderer, review tools, real-screenshot shots' },
  ],
}

const ROOT = args.root
const BATCHES = args.batches

const RULES = `You work on the marketing of "Wagyu Empire", a Roblox business simulator (raise wagyu cattle, grade and sell beef, breed bloodlines, build a ranch empire). Short vertical videos were rendered tonight by the project's own renderer from storyboard files; nothing has been published and nothing will be without the owner's approval.
Project root (your working directory): ${ROOT}
Where things are: marketing/MARKETING_FRAME.md (the rules of this marketing effort: read it first), marketing/STRATEGY.md (platforms, formats, hooks: read the parts on video format and on what must never be claimed), marketing/GAME_HOOKS.md (what in the game is worth showing), marketing/content/storyboards/*.json (one file per video), marketing/pipeline/ (the renderer: node marketing/pipeline/render.mjs <storyboard.json> [--draft] [--out <file>], node marketing/pipeline/validate.mjs <storyboard.json>), marketing/out/final/*.mp4 (the rendered videos; the folder is not committed).
The truth about the game: design/GAME_FRAME.md and the config files under src/shared/Config (prices, grades, star tiers, timings: the numbers were rebalanced twice tonight, so trust the files, not the storyboards), and what the real game looks like tonight in Roblox Studio: design/studio/shots/roundC-hud-2210.jpg (look at it).
HARD RULES: nothing leaves this machine: no uploads, no posts, no web requests, no downloads, no accounts. Never start Roblox Studio. Never edit anything outside marketing/. Another program on this machine works on a different game: never touch a process or file this project did not create. Do not run more than one ffmpeg or render process at a time, and never a full render unless your role says so: the machine is shared and short of memory. No git.
Timing evidence: your very first shell command must be  Get-Date -Format o  (report as startedAt) and your very last the same (finishedAt).
Save files the moment they are drafted; batch independent tool calls; write UTF-8 without a byte-order mark. Keep the summary field under 100 words.`

const R_SCHEMA = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    videos: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          storyboard: { type: 'string' },
          verdict: { type: 'string', enum: ['ready', 'ready-after-rerender', 'needs-work', 'cut'] },
          hookSeconds: { type: 'string' },
          problems: { type: 'array', items: { type: 'string' } },
          fixesApplied: { type: 'array', items: { type: 'string' } },
          claimsChecked: { type: 'array', items: { type: 'string' } },
        },
        required: ['storyboard', 'verdict', 'problems', 'fixesApplied'],
      },
    },
    systemic: { type: 'array', items: { type: 'string' } },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'videos', 'systemic', 'startedAt', 'finishedAt'],
}

const P_SCHEMA = {
  type: 'object',
  properties: {
    role: { type: 'string' },
    summary: { type: 'string' },
    filesWritten: { type: 'array', items: { type: 'string' } },
    fixed: { type: 'array', items: { type: 'string' } },
    notFixed: { type: 'array', items: { type: 'string' } },
    results: { type: 'string' },
    startedAt: { type: 'string' },
    finishedAt: { type: 'string' },
  },
  required: ['role', 'summary', 'filesWritten', 'fixed', 'notFixed', 'results', 'startedAt', 'finishedAt'],
}

function reviewPrompt(batch, i) {
  return `${RULES}

Role R${i + 1}: reviewer and editor of these storyboards (you own exactly these files and may edit them): ${batch.map((b) => `marketing/content/storyboards/${b.file}${b.video ? ` (rendered: marketing/out/final/${b.video})` : ' (NOT rendered yet: review the storyboard itself)'}`).join('; ')}.
For each video:
1. Look at it. Make a contact sheet into marketing/out/review/<id>_sheet.png with one ffmpeg command, two frames per second so captions and cuts are visible, for example:  ffmpeg -v error -y -i <video> -vf "fps=2,scale=216:-1,tile=10x8" -frames:v 1 <sheet.png>  (more tiles for longer videos), and read the image. Then look closely at the first two seconds and at any frame that looks wrong (extract single frames at full size with  -ss <t> -frames:v 1 ). Listen by measurement: ffmpeg's volumedetect or ebur128 for loudness, silencedetect for dead air, and check the narration text of the storyboard against the caption text on screen.
2. Judge it as a stranger scrolling a feed would, and as the platform's reviewer would:
   - the first 1.5 seconds: is there a reason to keep watching (a question, a number, a face, motion), readable with the sound off?
   - every caption: readable on a phone (size, contrast, time on screen at least about 0.06 s per character), inside the safe area (not under where the platform draws its own buttons and text: top 12 %, bottom 22 %, right 14 % of a 9:16 frame), never covering the subject, never covered by another element (in an earlier draft the disclosure label "Animated concept, not gameplay" sat on top of the cow);
   - truth: every number, feature and promise in captions and narration must be true of the game as it is in the files tonight (prices and star premiums changed: check each figure against src/shared/Config; a claim you cannot find in the game is a problem), nothing may promise free Robux, real money or rewards outside the game, the audience includes children (no pressure to spend, no fear of missing out aimed at kids), and the disclosure label that this is animation, not gameplay footage, must be visible whenever drawn art could be taken for the game itself (the real game looks like the screenshot above: blocky 3D; the videos are flat drawn art);
   - craft: pacing (a shot that holds too long, a cut mid-word), repeated shots, empty frames, text overflowing its box, clashing colours, an ending that says what to do next (search the game's name on Roblox) without a link that cannot be clicked;
   - sameness across your batch: videos that would look like duplicates in one feed.
3. Fix what the storyboard controls (text, timing, order, wording, numbers, which shots, the hook) directly in the storyboard file and run  node marketing/pipeline/validate.mjs <file>  until it is clean (also fix a storyboard id that differs from its file name only if nothing else refers to the old id: search marketing/ first). Do NOT render. A problem that the storyboard cannot fix (where the renderer puts labels, fonts, safe areas, transitions, audio mixing, a missing kind of shot) goes into "systemic", described so that the renderer's maintainer can reproduce it: which video, which second, what is on screen, what it should be.
Verdicts: ready (publishable as rendered), ready-after-rerender (your storyboard fixes and/or the systemic fixes are enough), needs-work (say exactly what), cut (not worth publishing: say why). Be strict: a weak video costs reach for the whole account.
claimsChecked = the factual claims you checked against the config, with file and value. hookSeconds = what a viewer sees and reads in the first 1.5 seconds.`
}

phase('Review')
const reviews = (
  await parallel(
    BATCHES.map((batch, i) => () =>
      agent(reviewPrompt(batch, i), { label: `R${i + 1} ${batch.map((b) => b.file.replace('.json', '')).join(', ').slice(0, 60)}`, phase: 'Review', schema: R_SCHEMA, model: 'opus', effort: 'medium' }),
    ),
  )
).filter(Boolean)

const systemic = reviews.flatMap((r) => (r.systemic || []).map((s) => `[${r.role}] ${s}`))
const verdicts = reviews.flatMap((r) => r.videos.map((v) => `${v.storyboard}: ${v.verdict}`))
log(`Review: ${verdicts.join('; ').slice(0, 900)}`)
log(`Systemic problems reported: ${systemic.length}`)

phase('Pipeline')
const pf = await agent(
  `${RULES}

Role PF: maintainer of the renderer. You own marketing/pipeline/** (and only that). Six reviewers have just examined all 22 videos and fixed their storyboards. These are the problems they could not fix because the renderer causes them (several reviewers may describe the same cause):
${systemic.length ? systemic.map((s, i) => `${i + 1}. ${s}`).join('\n') : '(none reported)'}
Known from the batch render: story_004_the_rival failed with "could not run PowerShell for TTS: spawnSync powershell.exe ETIMEDOUT" while the machine was out of memory; the batch then went on (good) but the failure was only visible in the log.
Tasks, in this order:
1. Group the problems by cause, reproduce each on one frame (render single frames or one short draft, never the whole batch), fix the cause in the renderer, and show the fixed frame. Rules that must hold for every video afterwards and that the renderer itself should enforce (fail the render or warn loudly, do not leave it to reviewers): every text inside the safe area (top 12 %, bottom 22 %, right 14 % of the frame are reserved for the platform's own interface), no text element overlapping another or the main subject of the shot, the disclosure label always visible in a corner inside the safe area, captions on screen at least 0.06 s per character, no text overflowing its box.
2. Speech: make the narration step robust (a timeout that scales with the text, one retry, and a clear per-video result line), and make a batch run end with a table of what rendered and what failed and a non-zero exit code when anything failed.
3. Review tools so the next review costs minutes, not hours:  node marketing/pipeline/sheet.mjs <video|folder>  (contact sheet with time codes, two frames per second) and  node marketing/pipeline/probe.mjs <video|folder>  (one line per video: size, frame rate, duration, audio loudness in LUFS, longest silence, darkest and brightest frame, and PASS or the list of violated limits for vertical short video on TikTok, Reels and Shorts: 1080x1920, 30 fps, under 60 s, audio present, loudness between -16 and -12 LUFS, no silence over 1.5 s). Run probe on the 21 rendered videos and report the table.
4. Real footage: the real game now runs in Roblox Studio and real screenshots exist (design/studio/shots/*.jpg; more will come, one per screen). Add a shot kind that shows a real screenshot (fit, slow push-in or pan, optional highlight box and caption) so storyboards can cut real game images in, with the label "Real game footage, in development" instead of the animation disclosure on those shots. Prove it with a 3-second draft that uses design/studio/shots/roundC-hud-2210.jpg, and document the shot kind in the pipeline's README.
5. A batch option that renders only storyboards whose file changed since their video was rendered (or whose video is missing), runs at low process priority, one video at a time, and prints the summary table. Do not run the batch yourself: the orchestrator will.
Verify with  node marketing/pipeline/validate.mjs marketing/content/storyboards  that every storyboard still validates after the reviewers' edits and your changes.
fixed = one line per cause, with the video and second where you checked it. notFixed = what remains and why. results = the probe table (compact) and the exact batch command the orchestrator should run.`,
  { label: 'PF renderer', phase: 'Pipeline', schema: P_SCHEMA, model: 'opus', effort: 'high' },
)

return { reviews, systemic, pipeline: pf }

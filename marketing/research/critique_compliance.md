# Critique of STRATEGY.md: compliance and safety lens

Reviewer: adversarial compliance reviewer, 2026-12-13. Read: MARKETING_FRAME, GAME_FRAME, STRATEGY, R1-R6 (the validator's banned/pressure lists were also spot-checked). Line numbers refer to `marketing/STRATEGY.md`. Praise omitted by design. Not legal advice.

Severity key: **blocker** = contradicts a MARKETING_FRAME section 1 line or cannot be executed lawfully as written; fix before the strategy is used. **major** = likely to get a post, account, the group or the game restricted, or to mislead or pressure minors. **minor** = tighten.

---

## Blockers

### 1. Agents are given a path to publish (contradicts MARKETING_FRAME 1.7) - BLOCKER
**Passage:** step 8 (line ~261) "owner publishes approved posts via the connector (or directs a session to, naming the batch)"; weekly table (line ~312) "Owner (or owner-directed session) | Schedule the approved posts"; Discord (lines ~411-413) "Patch notes and event times can be posted by a webhook the owner creates ... triggered only from an owner-approved file."
**Why wrong:** MARKETING_FRAME 1.7 says "Agents never call posting tools" and nothing is sent outside the machine by an agent. A session that calls the scheduler's schedule/publish tools, or a script that fires a Discord webhook, is an agent publishing. "Owner-approved file" does not change who performs the act. The strategy's own preamble (line ~11) claims the opposite, so the document contradicts itself. The same loophole will turn into default behaviour by week 3 (approval fatigue is already listed as a risk).
**Correction:** Delete both parentheticals. Scheduling is done by the owner personally in the connector UI (or by the owner running a script they have read, themselves, on their machine). Discord announcements are pasted by the owner. If the owner genuinely wants agent-run scheduling, that is an amendment to MARKETING_FRAME 1.7 that the owner must write into the frame first; the strategy cannot grant it.

### 2. `player_spotlight` features minors' content with no workable consent route - BLOCKER
**Passage:** pillar table (line ~138) "A player's ranch featured (real capture, consent, no usernames or personal data shown)"; hooks "A player built this in 3 hours" / "Ranch of the week"; line ~376 "starts in week 3 from real captures, with consent".
**Why wrong:** Roblox's player base is heavily under 18 and, for farm-type games, heavily under 13 (R5 table: 35% of Grow a Garden players under 13). Valid consent for a child needs a parent. The only ways to obtain it are DMs, comment threads or forms, which the strategy itself forbids (section 7 "never ask commenters for usernames, ages or contact details; never move anyone to DMs"; frame 1.4 no collection of personal data). A capture of someone else's ranch also usually shows their avatar, display name, chat and ranch name, which are personal data and, for the avatar, Roblox trade dress. Two rules in the plan cannot both be satisfied. COPPA/CARU exposure: featuring a child's creation in advertising is exactly the "child-oriented activities and incentives" factor R4 F5 cites.
**Correction:** Remove the pillar from the launch plan. Replace with "ranch of the week" built only from the owner's own test accounts or staff accounts the owner controls, shot with names/chat hidden. Reinstate only when (a) the owner has a written, parent-verifiable consent procedure reviewed by a lawyer, (b) the player is a verified adult who contacted us first, and (c) no avatar, display name, ranch name or chat is visible. Drop "A player built this in 3 hours" from the hook list.

---

## Majors

### 3. Fictional first-person "gameplay diary" with a weak label - MAJOR (line 3, fake gameplay)
**Passage:** hooks (line ~133) "I started with ONE cow", "¥3,000 to my first A5", "Day 3: the butchery opens", "Why I sold my best cow"; honesty rule (lines ~125-128) label applies to "any shot that depicts a mechanic" and "(or the post caption says it)".
**Why wrong:** A first-person narrator plus "Day N" and a yen counter reads as a real playthrough. The game does not exist yet and there is no footage. The label is only a lower-third on mechanic shots, and the caption alternative is invisible after TikTok/Instagram truncate captions; R4 F6 itself says description-only disclosure is not enough. Section 6 later targets "at least one real-capture shot" per post (line ~391); a video mixing rendered shots with one real shot, labelled only on some shots, tells viewers nothing about which is which, which is the textbook way fake gameplay arises.
**Correction:** (a) Every rendered video carries a persistent corner badge "Animated concept, not gameplay" for its whole duration and in the first line of the caption; lint on the badge. (b) Rendered stories are third person ("A rancher starts with one cow"); ban "I", "my ranch", "my first A5" and "Day N of playing" in rendered content until real playthrough footage exists. "Day N" is allowed only for in-fiction days, clearly styled. (c) Mixed videos carry two badges ("In-game capture" on real shots, "Animated concept" on rendered shots). (d) Replace the hook "¥3,000 to my first A5" with a statement tied to a verified balance run (see item 4).

### 4. Pre-launch claims have no "is it in the build" gate - MAJOR (line 3, claims the game cannot back up)
**Passage:** Phase 0 (line ~324) "warm the accounts ... Coming to Roblox"; checks only "true to GAME_FRAME" (line ~121, 503).
**Why wrong:** GAME_FRAME is a design contract, not a shipped game. Features, prices and the A5 timeline (first A5 at 60-90 min, GAME_FRAME section 9) will change in balancing or be cut. Posts promising "Day 3: the butchery opens", "15 minutes of care. Grade?", a server-wide A5 shout or a "¥3,000 to my first A5" journey are untestable claims; "Coming to Roblox" promises a release with no date, and the game may be 16+ only (item 5). "15 minutes of care" next to "A5" also contradicts the 60-90 min first-A5 anchor.
**Correction:** Add a lint/check input: a `marketing/GAME_STATUS.md` (written by the engineering team or owner) listing each system as shipped / in build / design only. Posts may depict only shipped or in-build systems; design-only items need the words "planned" or "concept". Numbers (yen, minutes, grades) must come from the balance simulator output, not GAME_FRAME targets. "Coming to Roblox" only with an owner-confirmed publish path; otherwise "In development".

### 5. Availability limits are never stated in the posts - MAJOR (misleading by omission, minors)
**Passage:** Phase 1 (line ~346) CTA "Now on Roblox - search [exact name]"; audience table line ~88 (only age-checked 16+ can open an unevaluated game); R1 F4 / R4 F4.
**Why wrong:** Until the all-ages evaluation clears, under-16 viewers (much of the TikTok/Reels audience of a Roblox-adjacent post) cannot open the game. The CTA sends them to a page they cannot play and the plan's only mitigation is tone. That wastes the click and is a misleading-availability claim aimed at an audience that includes children.
**Correction:** While unevaluated, every end card and caption states "Currently open to age-verified 16+ players on Roblox." Lint for it until the owner records in a status file that the all-ages evaluation passed.

### 6. The plan seeks child audiences while promising not to target them - MAJOR (frame 1.4, R4 F5)
**Passage:** "We never aim content at under-13s" (line ~93) vs segment B "Cozy farm / animal-care players (Grow-a-Garden / farm adjacent)" (line ~89); Phase 2 "start the evaluation" for Kids/Select (lines ~364-365); owner action 6 and section 12 (paying for Plus, the 1,000 Robux fee, Ads Manager "Engagement/HEP" objective to clear the bar).
**Why wrong:** The reason to pass Kids/Select is to be shown to ages 5-15. Segment B is the audience that R5 says is about 35% under 13. Once the game is deliberately open to 5-8 and 9-15 accounts, a "not child-directed" claim rests on tone alone, and the FTC "directed to children" factors (animation, child-oriented activities, music, incentives) point at our rendered cartoon-toy style, synthesised cheerful music and a creator list of Roblox YouTubers. The risk table (line ~544) rates this "low-medium" and the mitigation list does not change once Kids/Select is pursued. There is also no decision recorded on who the owner is aiming at.
**Correction:** Force an explicit owner decision in section 11 before Phase 2: (A) stay 16+/adult-skewed and do not pursue Kids/Select, or (B) go all-ages and then treat the social accounts as mixed-audience, with a lawyer's COPPA/CARU read, comments restricted/filtered, no under-13 data of any kind, and a documented children's-advertising review of every pillar. Remove "Grow-a-Garden / farm adjacent" from the segment description (naming another game as the audience also invites a "borrowing" claim) and describe segment B by behaviour only.

### 7. Hook/voice/length A/B tests publish near-duplicate videos and contradict the diversity check - MAJOR (spam/unoriginal, Roblox duplicative-content rule)
**Passage:** section 4.4 "Hook A/B: same video, different first 2 s, on different days"; "Voice A/B ... same story"; "Length A/B: 20-30 s vs 40-45 s"; vs diversity check (line ~281) rejects "the same hook line, the same scene + time + cow set, or the same number sequence".
**Why wrong:** R4 lists "repeated near-identical uploads" and "post identical videos repeatedly" as the punished behaviour on all three platforms and in Roblox's duplicative-content rule. The A/B plan produces precisely that, on the same account, within days. The strategy's own diversity check would reject its own test variants.
**Correction:** Test variables across different stories (change one variable per story, compare aggregates over 6+ posts, as §4.4 already requires for sample size) and never publish two renders of the same storyboard on one account within 30 days. If an exact A/B is wanted, split it by platform (variant A on TikTok, B on Reels) and disclose nothing differently; never both on the same account.

### 8. Originality defences are string-level only; the human contribution R2 required was dropped - MAJOR (Instagram originality, TikTok unoriginal, YouTube inauthentic)
**Passage:** diversity check (lines ~281-283), risk row line ~539 "IG Account Status shows non-recommendable -> pause posting 7 days".
**Why wrong:** 40-60 posts in 30 days from one engine, two TTS voices, five music presets and eight scenes will look templated whatever the hook strings say. R2 §3.8 told the team to "make a human-edited, original element in every video"; the strategy omitted it. The only kill trigger is reactive (the penalty has already landed, and R4 notes penalties show up as reach limits, not strikes, so detection lags weeks). Instagram judges eligibility on a rolling 30 days.
**Correction:** Add a mandatory per-post owner-authored element recorded in `batch.md` (owner-written hook line or owner-recorded voice/text, or a real capture shot) and cap templated-only posts at 50% of any week's batch. Add a proactive trigger: if median views fall more than 40% over two weeks with no content change, treat as suspected suppression and halve cadence. Add the Account Status check to the Thursday approval, not only a weekly screenshot.

### 9. Labels and disclosures are a checklist, not a hard gate; the lint is not implemented as described - MAJOR (frame 1.5)
**Passage:** lint "block on match" (line ~273); "Connector realities to verify once" (lines ~295-301); weekly loop schedules posts without a precondition.
**Why wrong:** (a) Nothing says no TikTok or Instagram post is scheduled until the connector is proven to set `is_aigc`, `brand_organic_toggle` and the Instagram AI flag. The loop lets week 1 go out first and relies on "any TikTok warning -> stop" (line ~542). TikTok's own text makes missing own-business disclosure a visibility and posting-restriction issue. (b) The validator in `pipeline/validate.mjs` only warns when `aiDisclosure` is false and treats pressure wording ("limited time", "last chance", "buy now") as warnings, so "block on match" does not hold; there is no check for the "Animated" badge, the end-card name or for most listed phrases ("like/follow", "promo code", "mystery/random", "kids"). (c) Risk register omits the connector-level risk R4 F8 / R6 F1 name: TikTok disallows "utility tools that upload to accounts you manage", so a ban of the provider's app or of our account is possible; the strategy treats the connector as risk-free.
**Correction:** Add an explicit precondition: no scheduling on a platform until the owner has made one real test post per platform and confirmed in writing, in a status file, that AI label and (TikTok) "Your brand" are set by the connector, or else that the owner sets them in-app for every post. `batch.md` gets a per-post tick-box for each label and the owner ticks them; a post without ticks is rejected. Hand PV2 a list of lint items that must be hard errors (all section 5 phrases, missing badge, `aiDisclosure` not true). Add the connector/TikTok-ToS risk to the risk table with a stop trigger (any notice from the platform about third-party posting tools).

### 10. Creator outreach: audience and creator age, perks as material connections, no monitoring - MAJOR (frame 1.4, FTC/CARU, R4 F6)
**Passage:** section 7 "exclude creators whose audience is mostly under 13"; offers "early access, a private server ... a credit on an in-game 'friends of the ranch' board"; "state the disclosure duty ... in language a child understands"; "One email per creator" (lines ~415-427).
**Why wrong:** (a) Creators of Roblox simulator content with 1k-50k followers overwhelmingly have mostly under-13 audiences and many are minors themselves; audience age is not knowable for small channels, so the exclusion cannot be applied and the plan is effectively a child-directed influencer campaign, the Genshin Impact fact pattern in R4 F5. (b) Early access, a private server and an in-game credit are material connections; the brand shares liability and must monitor. The strategy states the duty in the email but has no step to check each resulting video, ask for fixes, or log evidence. (c) Naming creators on an in-game board means displaying their channel or handle in-game, which R1/R3 say Roblox bans (in-game text may only say "Links on our game's page"), and the credit is itself a reward for promotion. (d) Unsolicited commercial email has its own rules (CAN-SPAM postal address and opt-out; PECR/GDPR for EU/UK sole traders); nothing in the plan covers them. R4's own recommendation was "none in this plan."
**Correction:** Hold outreach until the item 6 decision. Then: creators must be self-identified adults with an adult audience profile (verifiable demographic stats or the creator's statement) and a public business email; skip anyone who may be a minor. Email template carries a postal address, an honest "sent by the owner, reply STOP to never hear from me" line, and no follow-up. Remove the in-game credit board (or credit with Roblox usernames only, with consent, and no external names). Add a monitoring step: owner watches each creator video within 48 hours; if disclosure is missing or unclear, ask once for a fix, record it, and do not send further access.

### 11. In-game "How did you find us?" survey - MAJOR (frame 1.4 data collection; Roblox off-platform references)
**Passage:** section 4.2 item 4 and section 8 item 5: "one-tap, skippable choice after the first sale (TikTok / Instagram / YouTube / Friend ...)", "logged as an AnalyticsService custom event".
**Why wrong:** It is a survey inside a game with minors, logged against a player's persistent ID (R6 notes no official Roblox text on in-game surveys). It also puts external platform names in the experience, in tension with the rule the strategy cites itself ("In-game we may say only 'Links on our game's page'"). Self-report is declared biased and "only a cross-check" (line ~191), so the benefit is marginal against frame 1.4.
**Correction:** Delete it. Rely on share-link attribution (already planned), Acquisition analytics and time-series correlation.

### 12. Paid clipping campaigns and "buy engagement" claims - MAJOR (frame 1.2)
**Passage:** section 12 "None of these buy engagement"; row "Paid clipping campaigns ... $0.31-2 per 1,000 views ... Many creators posting clips"; row "Roblox Ads Manager ... 'Engagement' (HEP) objective ... can help the Kids/Select HEP bar".
**Why wrong:** Pay-per-1,000-views is the structure that produces view-botting, clip farms, reposted-watermarked and mass-templated output (all of which the strategy forbids elsewhere); disclosure on dozens of third-party minors' accounts cannot be policed. Frame 1.2 forbids "purchased ... views" and sock-puppet networks. Paying an ads product specifically to hit the Highly Engaged Player count of a platform evaluation also buys a gate score, and the sentence "None of these buy engagement" is simply false for both rows.
**Correction:** Delete the paid clipping row. Keep Roblox Ads Manager only with the "Maximize Plays" objective and say plainly that it buys plays; remove the claim that Engagement/HEP spending "helps the bar" until the owner has read Roblox's current rule on ad-sourced HEP. Fix the sentence to "Ads Manager buys impressions and plays through Roblox's own disclosed product; nothing else here buys engagement."

### 13. Discord and Roblox Community moderation duty falls on one person with minors present - MAJOR (safety)
**Passage:** section 7 Discord channels incl. `#creator-corner`, "no staff DMs to minors"; Community with "slow mode"; ranking row 8 says acquisition is about 0.
**Why wrong:** The plan itself values Discord at zero acquisition yet creates a chat space with 13-15 year olds that a solo owner must moderate (grooming/CSAM/scam reporting duties, 24/7 exposure). `#creator-corner` mixes creators and teens. The Roblox Community wall has the same issue if enabled. Safety risk is high, benefit near zero.
**Correction:** Defer Discord until there are at least two adult moderators and written rules. Until then run an announcements-only server (members cannot post, no DMs open from the server, no voice) or skip it. Turn the Community wall off or restrict to approved members; no `#creator-corner` for creators and players in one space.

---

## Minors

### 14. Duet/stitch left on - MINOR
**Passage:** section 7 "Leave duets/stitches on"; appendix row "Duet/stitch ... On; owner may switch off". R6 F1: connector default is off.
**Why:** Unmoderated third-party remixes of a brand account that draws young viewers; the owner is the only moderator. **Correction:** Default off (the connector's default) until two weeks of comment moderation are comfortably handled; revisit at the day-30 review.

### 15. "Guess the grade" invites engagement bait and public comments from kids - MINOR
**Passage:** pillar table `grade_reveal` "guess the grade before the stamp"; hook "Guess the grade before the stamp".
**Why:** If the post or end card says "comment your guess" it is engagement bait (Instagram and TikTok down-rank it) and asks minors for public posts. The lint list (line ~273) blocks "like/follow/subscribe" but not "comment", "tag a friend", "share this", "duet this". **Correction:** Add those phrases to the lint; the hook is a self-contained on-screen challenge with no ask.

### 16. Hashtag and third-party name policy missing; lint conflicts with `#roblox` - MINOR
**Passage:** lint "'Roblox' other than as plain 'on Roblox'"; checklist "hashtag sets" (standing approval); R2 vendor sets (#robloxfyp, etc.).
**Why:** The lint as written would flag `#roblox`, which the plan intends to use; no rule stops trending-tag piggybacking (#fyp, other games' tags, creator names), which TikTok/Instagram treat as spam and Roblox as misleading metadata. **Correction:** Hashtags must describe the content, at most 5, from an owner-approved list (#roblox, one genre tag, 1-2 specific); no other game's or creator's name in captions, hashtags or comparisons ("like Grow a Garden"). Update the lint to allow "#roblox" and "on Roblox" only.

### 17. Notifications and retention hooks could use pressure on young players - MINOR
**Passage:** section 8 item 12 "PromptOptIn only after a successful first A5 or payout ... only real in-game triggers ('your batch is ready')".
**Why:** The lint only covers social posts. Asking for opt-in at the emotional peak, plus daily-streak rewards (GAME_FRAME section 6b), plus messages that can exploit loss ("your streak ends", "don't miss out"), is the pressure pattern CAP/CARU/EU guidance targets. **Correction:** Add: no streak-loss, scarcity or guilt wording; no sends between 21:00 and 08:00 local; opt-in prompt appears once and is never repeated within the session; all notification copy goes through the same lint.

### 18. Windows TTS licence not a posting gate - MINOR
**Passage:** risk row line ~546 "Windows TTS licence unclear ... If not allowed -> captions-only"; owner action 3; Phase 0 voice A/B publishes TTS.
**Why:** Unconfirmed terms are resolved after publication. Frame 1.6 authorises built-in TTS, but R4 F10 says the Microsoft terms were never read. **Correction:** Default `voice: none` for every published post until the owner confirms the terms in writing in a status file; run the voice A/B only after that.

### 19. Agent-run analytics script uses the owner's API key - MINOR
**Passage:** section 11 item 8 and weekly row "Agent: Pull Roblox analytics".
**Why:** Keeps a live credential in an environment the agents' shell can read, and agents then send authenticated requests outside the machine with the game's universe ID in the URL (frame 1.8 hygiene). **Correction:** Owner runs the pull script themselves and drops the CSV into `marketing/out/metrics/`; agents only read the file. Never put the key or the universe ID in a project file or a prompt.

### 20. `wagyu_explained` presents game simplifications as real-world facts - MINOR
**Passage:** hooks "What A5 actually means", "Why calm cows grade higher", "A, B or C? Yield explained".
**Why:** The game's rules (quality = minimum of four sub-scores, calmness driving colour score) are design choices; the lint only checks truth against GAME_FRAME, not against Japanese grading practice. A false "this is how real wagyu works" claim to a mostly young audience is misleading. **Correction:** Each explainer states "in the game" or is source-checked against the official Japanese grading standard, with the source noted in `batch.md`.

### 21. Name clearance covers Roblox titles only - MINOR
**Passage:** owner action 1 "check it does not collide with existing Roblox titles".
**Why:** Fixing "Wagyu Empire" on two social accounts and in all content before any trademark search risks a forced rename after posting (the strategy calls renaming high impact). **Correction:** Add a basic trademark and app-store name search (USPTO/EUIPO/J-PlatPat, plus existing games and company names) before the first public post.

### 22. "Warm the accounts" wording invites inauthentic behaviour - MINOR
**Passage:** Phase 0 goals "warm the accounts".
**Why:** "Account warming" in practice means following, liking and commenting to look organic, which is forbidden (frame 1.2). **Correction:** Say "build a hook library" and add: no following, liking or commenting by any automated process; the owner may interact personally.

### 23. Mutual developer shout-outs are material connections - MINOR
**Passage:** "off-platform mutual shout-outs between small developers (one social post each)".
**Why:** A reciprocal exchange is a material connection; FTC and ASA expect disclosure. **Correction:** Label such posts ("Partner game") and keep them out of any "organic recommendation" framing.

### 24. No check that the rendered cast does not resemble Roblox avatars - MINOR
**Passage:** section 3 "our own blocky-toy 3D".
**Why:** Frame 1.5 forbids Roblox avatars or trade dress presented as ours; the strategy relies on the engine's intent but has no review step. "Blocky toy" characters can drift toward the default avatar silhouette. **Correction:** Add to the first-batch approval: owner compares the rancher, judge and crowd models against Roblox default avatar silhouettes; no R6/R15 proportions, no Roblox-style faces, no "noob" colour schemes.

### 25. Own-promotion disclosure on Instagram is "tone" only - MINOR
**Passage:** per-platform table, Instagram "clearly promotional tone".
**Why:** UK/EU treat brand-owned posts as advertising (R4 F5). **Correction:** Bio states "Official game account" and the end card always shows the game name; if the owner targets UK/EU, add "Ad" on-video only if a lawyer or ASA guidance says needed.

---

## Summary of required edits before use
1. Items 1 and 2 are blockers: remove agent-run publishing and the player spotlight as written.
2. Items 3-13 are majors: mainly (a) honest labelling and a feature-in-build gate, (b) an explicit owner decision on the 16+ versus all-ages audience, (c) no near-duplicate A/B publishing, (d) hard gates for labels and lint, (e) drop paid clipping, the in-game survey and under-moderated Discord.

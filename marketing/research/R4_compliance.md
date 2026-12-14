# R4 Compliance, policy and platform rules (Wagyu Empire marketing)

Written 2026-12-13. Web access worked. Method: spot-checked the earlier salvage evidence (_salvage/R4_evidence.md) on the decisions that matter (Instagram and TikTok AI labels, Instagram originality, COPPA dates, YouTube inauthentic content, EU minors rules, CARU, music) with about 17 searches/fetches. Items marked "salvage" were taken from the earlier researcher's fetches and not re-verified by me. Most search results were secondary (news, law firms, vendors); where I did not see the primary page I say so. Not legal advice.

## 1. Bottom line

1. Nothing in our plan (organic, original, code-rendered videos on one Instagram and one TikTok account, no incentives, no data collection) is prohibited; the real risks are labelling and "own-business" disclosure mistakes, repetitive near-identical output, and anything that rewards or pressures kids.
2. Set the AI label (TikTok `is_aigc`, Instagram `is_ai_generated`) on every post anyway: it is cheap, Meta says labels do not reduce reach, and our stylised cartoon output is probably exempt but nobody has confirmed that for TTS narration.
3. Turn on TikTok's commercial-content disclosure ("promoting your own business") on every game post; use only original audio or TikTok's commercial library.
4. Never reward or ask for likes, follows, favourites, reviews, group joins or notification opt-ins in videos, run no giveaways or codes, never say "free Robux", never use the Roblox logo; mention "Now on Roblox" only as plain text.
5. Do not present the game as for under-13s: it is a Roblox experience that may be unreachable to under-16s until Roblox's evaluation passes, and any child-directed look raises COPPA/CARU/CAP exposure.

## 2. Key findings, ranked by importance

**F1. Instagram now limits reach of unlabelled realistic AI content, and of accounts that post unoriginal content.**
Claim: since 2026-12-02 Instagram requires disclosure for realistic AI content "that could be mistaken for an authentic photo"; stylised content (cartoons, digital art) and minor AI edits are exempt; unlabelled realistic content becomes ineligible for recommendation to non-followers, profiles that repeatedly do it lose recommendation eligibility, creators are notified and can add a label or request review; labels do not affect distribution; creators are warned pre-publish if files carry industry AI signals. Separately, since 2026-04-30 accounts that mainly post unoriginal reels/photos/carousels are excluded from recommendations; eligibility is judged on a rolling 30-day window and visible in Account Status. Templates and automation are not mentioned on the originality page; the test is whether your contribution is material.
Evidence: https://techcrunch.com/2026/12/02/instagram-cracks-down-on-undisclosed-realistic-ai-generated-content/ (2026-12-02, fetched); https://creators.instagram.com/original-content-guidelines/ (fetched 2026-12-13); https://techcrunch.com/2026/04/30/instagram-restricts-reach-of-content-aggregators-in-new-crackdown/ (2026-04-30, search snippet); Graph API field `is_ai_generated` (salvage: https://developers.facebook.com/documentation/instagram-platform/instagram-graph-api/reference/ig-user/media).
Confidence: high on the penalty; medium on whether our cartoon-like renders count as "stylised" (very likely yes). One vendor article disputed whether images need labels; Meta primary text not seen. Audio/TTS not addressed.

**F2. TikTok requires labelling realistic AI content AND disclosure of commercial content, including promoting your own business.**
Claim: Community Guidelines (released 2026-08-25, effective 2026-09-24) require creators to label AI-generated or significantly edited content showing realistic scenes or people; unlabelled content can be removed, restricted or labelled. Regulated Commercial Activities: commercial content, including promoting your own business, product or service, must use the content disclosure setting; undisclosed content can get reduced visibility; repeated failure can mean temporary posting restriction or ban. The API field is `brand_organic_toggle` (own business) and `is_aigc`. Disclosure labels do not reduce reach (TikTok internal study, ~2M videos).
Evidence (salvage, not re-fetched): https://www.tiktok.com/community-guidelines/en/integrity-authenticity ; https://www.tiktok.com/community-guidelines/en/regulated-commercial-activities ; https://ads.tiktok.com/resources/help/article/about-the-content-disclosure-setting-for-creators ; https://developers.tiktok.com/doc/content-posting-api-reference-direct-post. I tried the TikTok AI-content support page today; it redirects and returned no text. Cartoon and generic-TTS exemptions come only from 2024 press (Fortune 2024-05-09) and Hootsuite/vendor guides, not from TikTok text.
Confidence: high on the rules; medium on interpretation for cartoons/TTS (low-risk, label anyway).

**F3. Roblox: what is not allowed on-platform and in promotion.**
Claim: Community Standards ban deceptive/sensational/duplicative content or metadata to drive discoverability, repeated near-identical uploads, spam, bots and "disruptive" automation, off-platform links or social handles in-game (except the Social Links feature, 16+ age-checked users), Robux giveaways/third-party Robux trade, contests with Robux or real-money prizes, off-platform promotions bundled with on-platform rewards (needs a Roblox contract), and gambling. Advertising Standards: ads outside Roblox units need clear disclosures, must not look like non-ads, may not be personalised for under-18s; no reward mechanics to incentivise under-13s to engage with ads. Brand: Roblox logo and Tilt are not for general use; only the "Now on Roblox" badge (or plain text) may be used, commercial use needing approval; "Roblox"/"Blox" not allowed in game titles, usernames, group names. Advertising Integrations policy (effective 2026-05-04) applies to paid brand placements in experiences, not to us.
Evidence (salvage): https://about.roblox.com/community-standards ; https://en.help.roblox.com/api/v2/help_center/en-us/articles/13722260778260.json ; https://en.help.roblox.com/api/v2/help_center/en-us/articles/115001708126.json ; https://devforum.roblox.com/t/new-advertising-policies-standards/4527365 (2026-03-20, updated 2026-12-04).
Confidence: high (fetched by earlier researcher, consistent with my memory).

**F4. Roblox audience reality: Kids/Select accounts and publishing gates.**
Claim: Roblox Kids (5-8) and Select (9-15) launched globally 2026-06-16; games reach them only after an evaluation (age-checked, ID verified, 2FA, refundable fee or Plus/Premium; evaluation by age-checked 16+ then "Highly Engaged Players"); unevaluated games are open only to age-checked 16+. So early marketing reaches a mostly 16+ eligible audience, and teen/child-looking promotion would send under-16s to a game they cannot open.
Evidence (salvage): https://about.roblox.com/newsroom/2026/04/introducing-roblox-kids-and-select-accounts ; https://devforum.roblox.com/t/new-publishing-requirements-evaluation-process-for-games/4573166 (2026).
Confidence: high on policy, medium on thresholds (change quickly).

**F5. Children's advertising law: COPPA, FTC, CARU, UK CAP, EU.**
- COPPA applies to services directed to under-13s or with actual knowledge; amended rule fully in force since 2026-04-22; the FTC's 2026-02-25 policy statement eases age-verification data collection for mixed-audience services. Organic posting that collects no viewer data has low exposure; the exposure is the game's own data practices (the engineering team's job) and the appearance of "child-directed" marketing. The Genshin Impact case (Jan 2025) shows the FTC treating influencer marketing aimed at under-13s as part of a COPPA violation. FTC "directed to children" factors: subject matter, animation and child-oriented activities and incentives, music, models, language, audience data.
  Sources: https://www.federalregister.gov/documents/2025/04/22/2025-05904/childrens-online-privacy-protection-rule (2025-04-22); https://www.hunton.com/privacy-and-cybersecurity-law-blog/coppa-rule-amendment-compliance-deadline-approaches ; https://www.davispolk.com/insights/client-update/ftc-prioritizes-coppa-enforcement-new-compliance-obligations-take-effect ; https://www.reedsmith.com/en/perspectives/2025/02/ftc-starts-2025-with-a-focus-on-safeguarding-kids (2025-02); https://www.ftc.gov/business-guidance/blog/2019/11/youtube-channel-owners-your-content-directed-children (2019-11-22, salvage). Confidence: high on dates, medium on how a cartoon game video is classified.
- CARU guidelines (revised, effective 2022-01-01): influencer/free-product relationships must be clear in language kids understand; in-game purchases must be clearly real money; no social pressure or deceptive door-openers; ad content must not blur with game content. CARU found Roblox-programme influencers did not disclose clearly to kids. Sources: https://bbbprograms.org/media/insights/blog/in-app-ads-kids ; https://www.pcgamer.com/advertising-watchdog-slams-roblox-because-of-paid-for-influencers-shilling-robux-without-disclosure-children-can-understand (search result, date not shown). Confidence: high on content, medium that nothing newer exists.
- UK CAP Code section 5 (children = under 16): no exploiting credulity or loyalty, no implying inferiority for not buying, no exaggeration of what a child can achieve, no direct exhortation (salvage). ASA treats brand-owned social content promoting its own goods as advertising (guidance 2026-08-06); acceptable labels "Ad"/"Advert"/"Advertising"; "Gifted" or "thanks to" are not enough. https://www.asa.org.uk/advice-online/recognising-ads-social-media.html ; https://www.asa.org.uk/type/non_broadcast/code_section/05.html ; in-game purchase guidance https://www.asa.org.uk/resource/guidance-on-advertising-in-game-purchases.html. Confidence: high.
- EU: CPC Network principles on in-game currencies (2025-03) say existing consumer law already applies (no hiding real cost, no direct exhortation to children, pressure tactics). The Commission's proposed Digital Fairness Act (reported 2026-11-11, still a proposal) would disable paid virtual currency by default for minors, bar paid loot boxes for minors and restrict pay-to-win. Sources: https://www.euronews.com/2025/03/21/european-commission-targets-in-game-currency-in-childrens-video-games ; https://www.pinsentmasons.com/out-law/analysis/digital-fairness-act-proposal-puts-video-game-monetisation-models-in-focus ; https://chambers.com/articles/the-proposed-digital-fairness-act-what-video-game-companies-should-watch-out-for . Confidence: medium (proposal text not read; article numbers unverified).

**F6. Endorsement and free-access disclosure.**
Claim: if a creator gets free access, in-game items, early access or any perk, the relationship must be disclosed in the video itself (visually, early; description-only is "very unlikely" clear on TikTok; on Instagram it must show without tapping "more"); both creator and brand are responsible; UK needs "Ad"; CARU needs child-understandable wording; platform "Paid partnership" tools alone may not suffice. In-game items are not specifically named by FTC but "no cash value" perks still count. Today we plan no creator outreach, so this applies only if the owner starts one.
Sources (salvage): https://www.ftc.gov/business-guidance/resources/ftcs-endorsement-guides-what-people-are-asking ; ASA page above. Confidence: high.

**F7. Incentivised engagement.**
Claim: no official Roblox rule text found that bans rewarding likes/favourites; DevForum is split (several threads say reward-for-like is against Community Rules, others say nothing enforces it; one thread of 2026-03-08 had no staff reply); older Community Rules text banned "artificially inflating likes or visits"; Roblox has no API to check likes. Experience Notifications are 13+ opt-in only, with no dark patterns, and may not be required for play. Incentivising opt-in is not addressed. On our own social accounts: Instagram/TikTok prohibit content that manipulates people into inflating likes/follows from FYF eligibility (TikTok, salvage). Our lines already forbid it; the game team should not reward likes or favourites either.
Sources: https://devforum.roblox.com/t/is-rewarding-players-for-liking-favoriting-a-game-allowed/2926286 ; https://devforum.roblox.com/t/the-issue-of-bribing-players-for-likes/4495969 ; https://create.roblox.com/docs/production/promotion/experience-notifications . Confidence: low-medium (unresolved) so do not rely on it.

**F8. Automation, scheduling, multiple accounts, spam.**
- Instagram: official Graph API publishing is the approved route (our connector uses it); limits reported as 100 API-published posts per rolling 24h (Meta docs, salvage) but vendors say 50; irrelevant to our 1-3 posts/day. Unofficial bots or automated likes/comments/follows violate terms (vendor statements, medium). No explicit Meta rule on identical content across multiple accounts found; our lines forbid sock-puppet networks anyway. Sources: https://developers.facebook.com/documentation/instagram-platform/content-publishing ; https://help.metricool.com/en/article/daily-posting-limits-on-social-media-kcqb91 ; https://www.planoly.com/blog/safe-way-to-automate-instagram-reels-with-ai . Confidence: medium.
- TikTok: "strictly prohibit automation tools, scripts, or other tricks designed to bypass our systems"; multiple accounts allowed if not used to deceive; Content Posting API: unaudited clients post private-only; roughly 15 API posts/day cap per creator; error codes `spam_risk_too_many_posts`. Official-API scheduling via an approved third-party tool is the legitimate path (our connector). The content-sharing guidelines list "utility tools that upload to accounts you manage" as not the intended use; this is the connector provider's compliance, not ours, but a ban risk for the app exists. Sources (salvage): https://developers.tiktok.com/doc/content-sharing-guidelines . Confidence: medium-high.
- YouTube (not in current plan; connector slot full): monetisation policy "inauthentic content" (renamed from "repetitious content", July 2025) removes monetisation channel-wide for mass-produced, template-based, near-identical videos; TechCrunch 2026-07-20 reports YouTube clarified three categories (generic/template content, distressing content, AI personas) and Tubefilter says it is not a new policy. API: videos.insert from unaudited API projects created after 2020-07-28 are locked private; default 10,000 units/day. We are not monetising, so the monetisation policy matters mainly for reach. Sources: https://support.google.com/youtube/answer/1311392 ; https://techcrunch.com/2026/07/20/youtube-clarifies-policies-around-ai-slop-and-upsetting-videos/ ; https://developers.google.com/youtube/v3/guides/quota_and_compliance_audits . Confidence: medium-high.
- Repetition is the real automation risk: all three platforms rank or limit "low-effort"/mass-produced content (Instagram originality test; YouTube inauthentic; TikTok unoriginal content ineligible for FYF; Roblox bans duplicative content). Our generator outputs similar visuals: vary hooks, scenes, data and narration, and make each video carry real game facts.

**F9. YouTube AI disclosure (if we add YouTube).** Disclosure needed for realistic altered/synthetic content; not needed for clearly unrealistic/animated content, minor edits, script help, voice-clones of your own voice for voiceover, gameplay footage; since 2026-05 YouTube auto-labels significant photorealistic AI and labels do not change recommendation or monetisation. Sources: https://support.google.com/youtube/answer/14328491 ; https://blog.youtube/news-and-events/improving-ai-labels-viewers-creators/ (2026-05-27). Confidence: high.

**F10. Synthetic voice and music.**
- Windows built-in TTS (David/Zira) is generic, not a real person's voice: no platform rule found requiring a label for generic TTS (TikTok: only secondary sources say generic TTS is excluded; Instagram: silent; YouTube: not required for unrealistic content). Do not imitate a real person or a known creator's voice. Licensing of the Windows voices for commercial video: Microsoft terms were not checked (open question).
- Music: our music is synthesised in pure JS (original compositions), so no third-party copyright. TikTok business accounts only see the Commercial Music Library; original audio and voice-overs are reportedly allowed on all account types (vendor source). Promotional posts should not use general-library music. Sources: https://ads.tiktok.com/resources/help/article/commercial-music-library ; https://www.soundstripe.com/blogs/tiktok-music-licensing-rules . Confidence: medium.

**F11. Giveaways and promo codes.** Roblox bans contests offering Robux or real-money prizes and Robux giveaways; promo codes redeemed in-game are not addressed in what I found, off-platform promotions tied to on-platform rewards require a Roblox contract. US sweepstakes law needs official rules, "no purchase necessary" and often adult-only entry; Instagram/TikTok promotion rules require platform disclaimers. Conclusion: no giveaways, no codes, until the owner has a lawyer-checked plan. Sources: https://www.viralsweep.com/blog/no-purchase-necessary (vendor); Roblox Community Standards. Confidence: medium.

**F12. Paid random items.** GAME_FRAME already says no paid randomness. Roblox rules (salvage, Community Standards): odds disclosed, every outcome gives value, honour `ArePaidRandomItemsRestricted`. Marketing must not tease "mystery" or random paid rewards, and must not imply an item's value beyond what is sold. Confidence: high.

## 3. What this means for us

Per-post automation requirements (put into the pipeline/scheduler config; owner approves in the connector):
1. Every post: set AI label (TikTok `is_aigc` true; Instagram `is_ai_generated` true or the in-app "AI info" toggle) if the connector exposes it; if it does not, the owner toggles it in-app on each approved post. Reason: free, avoids the Instagram penalty if our renders ever read as realistic, and labels do not reduce reach. Caption wording: end with "Made with AI tools" or similar plain line. The storyboard field `post.aiDisclosure` should default true.
2. TikTok: turn on the commercial content disclosure as "Your brand" (promoting own business) for every game-promoting video; no "Paid partnership" label unless a third party pays or gifts.
3. Captions and end cards: say "Now on Roblox" in plain text only (no logo, no Roblox avatars/trade dress, no "Roblox" in the account name). Do not put external links in-game; link only on our own profiles.
4. Content gating (add to the validator or a post-render lint): block words/claims "free Robux", "giveaway", "win", "code", "like/follow/favourite to unlock", "buy now/spend", "limited time" pressure, "mystery/random/gacha" for paid items, rarity odds claims, any claim not in GAME_FRAME. Allowed CTAs: "Play Wagyu Empire on Roblox", "Link in bio".
5. Keep prices/in-game purchases accurate; disclose that some items cost Robux (real money) if mentioned; never say or show children's pocket money, parents' cards, or "ask your parents".
6. Audience: no child-directed hooks ("kids", "for all ages", cartoon mascots aimed at under-10s, schoolyard references). Tone stays "cattle-ranching business sim" (GAME_FRAME all-ages but craft pride). Do not collect or reply with anything that harvests data: no "comment your username", no DMs, no forms. Agents never reply to children in comments; owner decides whether to moderate.
7. Variation: enforce minimum diversity across a 30-day window (distinct hook line, scene, cow set, number set, music, narration) and cap posting cadence at 1-2/day per platform at the start; avoid posting the same video to both platforms at the same minute is fine, but do not recycle one video across multiple accounts or create extra accounts.
8. Music and voice: only synthesised music and built-in TTS; never imitate a named person; never use trending-sound audio in promotional posts; keep a licences note (Windows voices) for the owner to confirm.
9. Roblox side (hand to the engineering team): honour PolicyService restrictions, age-appropriate notification prompt (13+, never required, no incentive for opt-in), no likes/favourites rewards (risk), no social handles in-game.
10. Creators/outreach: none in this plan. If the owner later gifts access, require visible on-video disclosure ("Ad"/"Gifted by the game's developer" in the first seconds and in audio) and avoid creators whose audience is mostly under-13.
11. Review loop: weekly, the agent checks Instagram Account Status and TikTok account notifications (owner screenshots), because penalties show up as reach limits not strikes.
12. Draft files only; the owner approves every publish (matches MARKETING_FRAME 1.7).

## 4. What does not work, myths, and things that get accounts or games punished

- Myth: "labelling AI kills reach". Meta, YouTube and TikTok all say labels alone do not reduce distribution; unlabelled realistic content is what gets restricted (Instagram) or removed/restricted (TikTok).
- Myth: "cartoon = never needs a label". Likely true for TikTok/Instagram/YouTube, but it comes from press and vendor summaries; labelling is the safe default.
- Myth: "own-brand posts are not ads". TikTok says promoting your own business needs the disclosure; UK ASA treats brand-controlled promotion as advertising.
- Myth: "description-only disclosure is fine". FTC says not for TikTok or hidden behind "more".
- Myth: "free Robux / codes / giveaways are an easy growth hack". Banned by Roblox (Robux fraud, contests), invites sweepstakes law, and is the classic scam pattern that platforms and CARU target.
- Myth: "rewarding likes is fine because everyone does it". Unresolved by Roblox staff; some devs report enforcement ambiguity; and the 2021-22 rule text banned artificial inflation. Treat as a risk.
- Punished: repeated near-identical uploads; bots, mass DMs/comments; unofficial automation or scraping posters; multiple accounts to evade bans or to push the same content; reposting others' content with watermarks/captions only; buying followers; fake gameplay; misleading thumbnails/metadata; undisclosed commercial content; unlabelled realistic AI; using the Roblox logo or "Roblox" in names; third-party music in promotional posts on a business account; targeting under-13s with data collection.
- Penalties are mostly gradual: reduced recommendation, FYF ineligibility, posting restrictions, then bans. Roblox can remove or restrict the game; with Kids/Select the downside of a violation is losing eligibility for those audiences.

## 5. Numbers we can plan with

| Number | Value | Source | Confidence |
|---|---|---|---|
| Instagram API posts per rolling 24h | 100 (Meta docs, salvage); vendors say 50 | https://developers.facebook.com/documentation/instagram-platform/content-publishing | medium |
| Instagram caption / hashtags / tags | 2,200 chars / 30 / 20 | same | high |
| Instagram originality recovery window | rolling 30 days | https://creators.instagram.com/original-content-guidelines/ | high |
| TikTok API posts per day per creator | about 15, shared across clients | https://developers.tiktok.com/doc/content-posting-api-reference-direct-post | medium |
| TikTok API requests | 6 per minute per token; unaudited clients private-only | same | medium |
| TikTok commercial-disclosure effect on reach | none measured (internal study ~2M videos) | ads.tiktok.com help article, April 2026 | medium |
| TikTok labelled AI videos | 1.3 billion by 2025-11-24 | https://newsroom.tiktok.com/more-ways-to-spot-shape-and-understand-ai-generated-content | high |
| YouTube Data API defaults | 10,000 units/day, 100 videos.insert/day, unaudited uploads private | https://developers.google.com/youtube/v3/guides/quota_and_compliance_audits | medium |
| COPPA full compliance date | 2026-04-22 | Federal Register 2025-04-22 | high |
| Under-13 age gates | Experience Notifications 13+ only; rewarded video 13+; Social Links 16+ | Roblox docs (salvage) | high |
| Roblox Kids/Select | Kids 5-8, Select 9-15, launched 2026-06-16 | Roblox newsroom | high |
| Roblox notification limits | 1 per user/day, 100+ visits to be eligible, 99 chars | create.roblox.com docs | high |
| Planned cadence (our decision) | 1-2 posts per day per platform | R4 recommendation | n/a |

## Risk register

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Realistic-looking render gets flagged, Instagram limits reach | Low | Medium | Always set AI label; keep stylised look; monitor Account Status |
| Missing TikTok own-brand disclosure, reduced visibility or posting restriction | Medium if not automated | Medium | Make toggle part of the approval checklist; verify connector exposes it |
| Connector does not expose `is_aigc` / `brand_organic_toggle` | Medium | Low-Medium | Owner toggles in-app; check the connector settings once |
| Repetitive output seen as mass-produced/unoriginal | Medium | High (reach) | Diversity rules, human-readable game facts per video, 1-2 posts/day |
| TikTok bans app/tool-posting or account | Low | High | Use only official connector; no extra accounts; no engagement automation |
| Content read as child-directed, COPPA/CARU/CAP exposure | Low-Medium | High | Teen/adult tone, no data collection, no exhortation, no under-13 claims |
| In-game paid randomness or pressure language | Low (design forbids) | High | Lint captions; honour PolicyService; no "limited time" pressure |
| Roblox moderation action (misleading metadata, off-platform links, rewards for likes) | Low-Medium | High | Honest metadata, no handles in-game, no like rewards |
| Use of Roblox logo or name misuse | Low | Medium | Plain text only; asset check in renderer |
| Giveaway/code run by owner later | Low | High | Do not do it without legal check |
| Policy drift (rules changed Aug-Dec 2026) | High | Medium | Re-check quarterly; log the date of each rule |
| Windows TTS or music licensing question | Low | Low-Medium | Owner confirms Microsoft terms for voice in commercial video; use synthesised music |
| Kids/Select evaluation fails, audience unreachable | Medium | High (marketing waste) | Coordinate with engineering; do not target under-16s until evaluated |

## Do / Do not checklist

DO: label AI; set commercial disclosure; use plain "on Roblox"; original synthesised audio only; vary content; check Account Status weekly; keep claims true to GAME_FRAME; show Robux cost honestly; draft only, owner approves.
DO NOT: use Roblox logo/avatars; say free Robux/codes/giveaways; reward or beg for likes, follows, reviews, favourites, group joins, notification opt-ins; DM or comment in bulk; run extra accounts; use trending sounds or third-party footage; imitate a real voice; address under-13s; collect any viewer data; hide a disclosure in the description only; post identical videos repeatedly.

## Table of required labels and disclosures

| Situation | Instagram | TikTok | YouTube (if added) |
|---|---|---|---|
| Realistic AI image/video/audio | AI disclosure required (2026-12-02); unlabelled loses recommendations | Label required; may be removed/restricted | Disclosure required; auto-labels |
| Stylised/cartoon/animated, TTS narration | Exempt (stylised); TTS not addressed; label anyway | Press says exempt; official text not seen; label anyway | Not required for unrealistic/animated |
| Our own game promotion | Not required by Meta; UK/EU still treat as advertising, keep clearly promotional | Required: commercial content disclosure, "Your brand" | No specific toggle; paid promotion box only for paid |
| Creator given free access/items | "Paid partnership" tool plus on-video "Ad" | Branded content/Paid partnership toggle plus on-video | "Includes paid promotion" plus on-video |
| Third-party music | n/a (we use none) | CML only for business/promo | n/a |
| API field | `is_ai_generated`; `is_paid_partnership` | `is_aigc`; `brand_organic_toggle`; `brand_content_toggle` | `containsSyntheticMedia` (from memory) |

## 6. Open questions we could not answer

1. Does the Publora connector expose `is_aigc`, `brand_organic_toggle` and `is_ai_generated`, and is its TikTok client audited? (Test with owner.)
2. Official TikTok text on cartoon and TTS exemptions (support page returned nothing).
3. Roblox official position on rewarding likes, favourites, group joins and notification opt-ins.
4. Whether in-game promo codes redeemed from social posts count as a Roblox "off-platform promotion with on-platform reward".
5. Microsoft licence terms for using Windows voices in commercial video.
6. The text and date of the EU Digital Fairness Act proposal and CARU's current numbering; CARU's Roblox decision text (fetch failed earlier).
7. Instagram API limit (100 vs 50) and any rule on identical content across accounts.
8. Whether the amended COPPA and state laws (US) alter how we should treat an animated game page as "directed to children".
9. Exact penalty ladder for unlabelled AI on TikTok in practice.

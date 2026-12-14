# R6 Automation and measurement (research, 2026-12-13)

Web access: yes. Evidence = an earlier researcher's salvaged notes (R6_evidence.md, spot-checked) plus 9 fresh web calls this run. Where I only have the salvage notes I say "salvage". Key weakness: safe zones, loudness and TTS-vs-captions have NO official sources; only vendor blogs.

## 1. Bottom line

- Our posting path is the already-linked scheduler (Publora) to one IG and one TikTok account: legitimate, no audit needed, but the reach cost is small and real (about -8% to -11% views for small accounts per a vendor study) and Trial Reels are not usable.
- That scheduler returns NO Instagram or TikTok analytics (salvage), so close the loop with the owner's weekly manual export (or a one-time Meta app for the IG Graph API) plus Roblox Analytics API; budget the owner 10 minutes a week.
- Attribute for free with one Roblox share link per channel/video batch (needs 5 new users before it shows metrics), short alphanumeric launch tags, and an in-game one-tap "how did you find us" choice; avoid personal data.
- Produce videos at 1080x1920, H.264, -14 LUFS, text kept in the central safe area (top 15%, bottom 25-30% clear), burned-in captions; set aiGenerated true on TikTok and Instagram for realistic content (our stylized look is exempt on IG).
- Do not build a direct-post app, do not automate Reddit or X, and never put social links inside the game.

## 2. Key findings, ranked by importance

1. **Scheduler route is the only realistic posting path; own direct-post TikTok app would fail audit.** TikTok unaudited clients can post only private (SELF_ONLY) for up to 5 users/24h; audit guidelines say "a utility tool for uploading to accounts that you or your team manage is not acceptable". Rate: 6 init requests/min/user token; about 15 posts/day/creator cap. Sources: https://developers.tiktok.com/doc/content-sharing-guidelines (updated Nov 30, 2026, salvage-read); https://developers.tiktok.com/doc/content-posting-api-reference-direct-post (undated). Confidence: high. Publora supplies TikTok settings: aiGenerated (is_aigc), commercialContent, viewerSetting, comment/duet/stitch default false; no cover field documented (https://docs.publora.com/raw/platforms/tiktok, undated, salvage).
2. **API/scheduled posts get modestly fewer views on IG and TikTok for small accounts.** Zernio (vendor, 2026-12-01; 2.7M matched posts, Mar 1-Nov 17 2026): IG feed posts -9.4% views vs native; TikTok about -8% overall, accounts under 1K followers -11.2% (95% range -15 to -8), 1K-10K accounts -9.1% first month then -0.8%; gaps within +/-7% treated as noise; comments per view +5-9% higher. Observational, vendor sells scheduling; authors suspect missing in-app features (music used in under 1% of API posts). Source: https://zernio.com/blog/do-scheduled-posts-get-less-reach.md (fetched this run). Other sources (Hootsuite 2025-04-30, n=5) are weak; no official platform statement of a penalty. Confidence: medium. Trial Reels via API got about 78% fewer views than regular Reels (same study); Publora does not document trial reels anyway.
3. **Analytics gap: Publora gives post/profile stats only for Mastodon, Bluesky (and LinkedIn); none for IG or TikTok; analytics need a paid plan** (https://docs.publora.com/raw/guides/analytics, undated, salvage). This contradicts the frame's "analytics available". Confidence: medium-high (read by predecessor; owner should verify in the connector once: call account_context / post_stats).
4. **Meta Instagram Graph API gives rich Reel metrics but needs a one-time developer app.** Reel media insights: views, reach, saved, shares, likes, comments, total_interactions, ig_reels_avg_watch_time, ig_reels_video_view_total_time, reels_skip_rate (left within 3 s; announced 2025-12-03). Profile visits/follows are NOT available per Reel; account-level has profile_links_taps, reach, views; follower demographics need 100 followers; data lag up to 48 h. Sources: https://developers.facebook.com/docs/instagram-platform/reference/instagram-media/insights/ (undated); https://developers.facebook.com/blog/post/2025/12/03/instragram-api-updates/ (2025-12-03). Confidence: high on fields; medium on how hard app review is for own-account use (not verified; own-account use in development mode normally works without review, from memory).
5. **TikTok programmatic analytics are thin.** Display API video object returns only view, like, comment, share counts, duration, is_aigc, cover, share_url; no watch time, completion or profile views (https://developers.tiktok.com/doc/tiktok-api-v2-video-object, fetched this run; scope not stated; Display API also needs an app registration). Watch time and completion exist only in TikTok Studio/in-app (CSV export availability unverified). Confidence: medium-high.
6. **Roblox share links are the best free attribution.** Creator Dashboard > Creations > Share Links; unlimited links per experience, custom campaign name and LaunchData; metrics for new users only (qualified plays, 7-day playtime, D7 retention, 30-day revenue) and shown only once at least 5 new users joined via the link; links cannot be deleted. Sources: https://create.roblox.com/docs/production/promotion/share-links ; https://devforum.roblox.com/t/analytics-track-your-off-platform-user-acquisition-with-share-links/3504691 (launched 2025-02-24). Confidence: high. LaunchData: max 200 bytes decoded, read via Player:GetJoinData().LaunchData, user-modifiable; the older deeplink method is flagged deprecated; special characters have double-encoding bugs, so use short alphanumeric tags like tt01 (devforum, medium).
7. **Roblox Open Cloud Analytics Query API (beta) can export daily metrics to the pipeline.** POST apis.roblox.com/analytics-query-api/v1/universes/{id}/metrics, async (202 then poll); key permission universe.analytics:read; 30 queries/min, 3,000 polls/min; 1,468 days history; metrics include DailyActiveUsers, Visits, D1/D7/D30 retention, session length, revenue, acquisition CVRs by AcquisitionSource. Sources: https://create.roblox.com/docs/cloud/guides/analytics (undated); devforum 2026-07-23 community post (only DAU verified working). Confidence: medium. Whether share-link id is a queryable dimension is unconfirmed; the dashboard view shows it.
8. **Roblox Open Cloud has no acquisition marketing lever.** Experience notifications (POST /cloud/v2/users/{id}/notifications) reach only existing opted-in 13+ players, must be personalized by in-game activity (not ads), 1/user/day/experience, needs 100+ visits, message assets created in the dashboard only. Source: https://create.roblox.com/docs/production/promotion/experience-notifications (undated). Confidence: high. Use later for retention only. Experience events (free, up to 10; trending needs 1,000 RSVPs) are a manual dashboard job.
9. **In-game social links are banned now.** Roblox says links cannot be shared inside experiences; PolicyService external link endpoint is being sunset; social links go on the experience page (age-checked 16+ owners, up to 3). Source: https://devforum.roblox.com/t/age-check-requirement-to-chat-now-live-globally/4226101 and Roblox help center (found via search this run; exact dates unverified). Confidence: medium. So never plan "follow us on TikTok" inside the game; "use code X" style channel codes are fine if no link.
10. **AI-content policies hit templated, realistic content, not stylized cartoons.** Instagram (TechCrunch 2026-12-02): unlabeled realistic AI content limited from recommendation to new audiences; stylized cartoon/digital art exempt; repeated undisclosed posters lose eligibility. YouTube Partner Program (2026-07-16; TechCrunch 2026-07-20): templated mass-produced videos ineligible for monetization. TikTok has is_aigc; labels did not change engagement in cited studies (Tubefilter 2026-07-14). URLs: https://techcrunch.com/2026/12/02/instagram-cracks-down-on-undisclosed-realistic-ai-generated-content/ ; https://techcrunch.com/2026/07/20/youtube-clarifies-policies-around-ai-slop-and-upsetting-videos/ ; https://www.tubefilter.com/2026/07/14/tiktok-ai-transparency-tools-content-labels/ (all salvage). Confidence: medium-high.
11. **Other platforms' APIs: usable but low priority or costly.** YouTube videos.insert 100 uploads/day, 1 unit each in its own bucket; since 2026-11-02 unverified projects' uploads are no longer forced private; thumbnails.set works for Shorts (https://developers.google.com/youtube/v3/revision_history, salvage; high). Threads 250 posts/24h, 1,000 replies; video up to 300 s (https://developers.facebook.com/docs/threads/overview, high). X is pay-per-use: $0.015 per post, $0.20 if post has a URL (https://docs.x.com/x-api/getting-started/pricing, medium-high). Reddit: public API access ends March 2027, bots must register by 2027-01-12 (TechCrunch 2026-09-30, high). Discord: 50 req/s global per bot, webhooks fine for own server (https://docs.discord.com/developers/topics/rate-limits, high). Bluesky: 10-minute video (Aug 2026, medium); rate limit numbers unconfirmed (page fetch returned empty twice).
12. **Encoding specs are solid; style specs are not.** IG Reels: MP4/MOV, moov first, H.264/HEVC, closed GOP, 4:2:0, AAC <=48 kHz, 23-60 fps, VBR <=25 Mbps, 3 s-15 min, cover JPEG 9:16 (https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media, high). TikTok: MP4/H.264, 23-60 fps, 360-4096 px (media transfer guide, high). YouTube: AAC-LC 48 kHz, High profile, closed GOP, tag BT.709 (https://support.google.com/youtube/answer/1722171, high). Our -14 LUFS/1080x1920 preset is compatible with all. Loudness: no platform publishes TikTok/Reels targets; vendor consensus -14 LUFS, -1 dBTP is safe (several blogs, fetched via search this run; low-medium). Safe zones: marketing blogs disagree; TikTok guide numbers: top 108 px, bottom 320 px, left 60, right 120; IG Reels: top 150-220, bottom 300-420 (search this run; low). Use the union: keep text within x 120..960, y 220..1450 of 1080x1920.
13. **Captions and voice: no rigorous evidence.** Vendor claims (unsourced): captions raise watch time 12-40%; 80% of viral TikToks captioned; keep 3-7 words/chunk, 1-3 s per chunk, bold sans-serif, white with black outline, centre or upper-middle (https://www.opus.pro/blog/tiktok-caption-subtitle-best-practices, 2025-11-11, modified 2026-12-10; low). A vendor argues TikTok's recommender does not distinguish TTS from a human voice (low). Consumers notice AI voices and trust humans more (Adobe via contentgrip, number-free, low). Decision: run our own A/B (same story, captions only vs captions+TTS).
14. **Link in bio on TikTok:** most sources say 1,000 followers or a business account is needed for a clickable link; fallback is putting the game name/search term in the bio text (https://stan.store/blog/tiktok-link-bio-requirements-2026-guide/, 2026; low-medium). Since Roblox discovery is search/in-app, the call to action "search Wagyu Empire on Roblox" must work without a link.

## 3. What this means for us

Recommended architecture (all local scripts; the owner does one-time setup):

1. **Render** (existing node pipeline) -> MP4 + cover PNG + post.json. Add an ffmpeg QA step: ffprobe check of codec/fps/size, moov at front (-movflags +faststart), loudnorm to -14 LUFS / -1 dBTP / LRA 11, `-threads 2`. Cover frame: pick a high-contrast frame at 1.0-1.5 s in the safe area; host it publicly only if the scheduler needs coverUrl (IG), else rely on the default first frame (design the first frame as the cover).
2. **Schedule** via Publora MCP: public https mediaUrls (60 URL ingests/hour limit) or the upload-URL route (video <=150 MB). Free plan (if that is what is linked): 15 posts/month, 3 pending, 7-day horizon, so about 3-4 posts/week total across both accounts; the frame says quota is generous, so owner confirms plan (Pro about $5.99/month/account would lift to 5,000 posts). Always set aiGenerated true on TikTok; on IG set true for anything realistic, keep our stylized look labeled in the caption "made with code" for safety. Do not set a fake "brand" flag; commercialContent only if we promote our own game: set brandOrganic true on TikTok (own business promo).
3. **Measure**:
   - Roblox side (automatic): Open Cloud key with universe.analytics:read; script pulls daily Visits, DAU, D1/D7, new-user counts by AcquisitionSource into a local CSV. Rate limit trivial (a few queries/day).
   - Share-link side (semi-manual): create one share link per channel (ig, tt) and per weekly batch (ig_w50, tt_w50). The owner reads the dashboard weekly and pastes four numbers into a file (the 5-new-user threshold means pool videos into batches, not one link per video).
   - Platform side: owner exports TikTok Studio and IG Insights weekly (or one-time Meta developer app in development mode on the owner's own account for Graph API pulls: no review needed for own-account use, from memory, verify). Agent reads the export files.
   - In-game: AnalyticsService custom event "Source" (Channel custom field) from a first-session tap-choice "How did you find us? TikTok / Instagram / Friend / Search / Other" (no free text, no personal data, skippable). Limits: 120+20xCCU events/min, 3 custom fields, 100 event names. Self-reports are biased but useful as a cross-check on share-link numbers.
   - Per-channel promo codes: in-game code entry "TT10"/"IG10" granting a small cosmetic reward (not Robux, no real-money value); counts redemptions per channel. Post the code in the video only. Keep it a tiny perk, no pressure, all-ages safe.
4. **Weekly learning loop** (agent, 1 run/week): collect last-7-day numbers; per post compute views, 3-s skip rate (IG), avg watch time / completion (from export), shares and saves per view; rank by shares+saves per view and completion, not likes; tag by pillar, hook, voice (captions-only vs TTS), length; pick the top quartile's traits, retire the bottom ones; plan next week with 1 explicit experiment (one variable). Min sample before judging: about 1,000 views per variant (my rule of thumb) so run each experiment 3+ posts. Then match with Roblox side: new users via share link per batch, D1/D7 retention (quality of traffic).
5. **Owner one-time setup**:
   - Roblox: create Open Cloud API key (analytics:read) and add the experience; create share links (ig, tt, plus weekly batches); enable in-game survey event (engineers).
   - IG must be a professional account (already works with Publora); TikTok: set a business account if the owner wants a link in bio; check the connector plan quota.
   - Optional: Meta developer app for Graph API insights; a YouTube channel plus swapping a connection if we add Shorts (YouTube is the platform with the best API and a 100 uploads/day cap, and templated-content monetization risk is irrelevant at zero followers).
   - Weekly: 10-minute export drop of TikTok Studio and IG Insights plus share-link numbers.

Platform priorities for zero cost: IG + TikTok now; YouTube Shorts as a third (needs owner connection swap) because upload API is the most permissive; skip X and Reddit automation.

## 4. What does not work, myths, and things that get punished

- Own TikTok direct-post app: private-only until audited; audit bars own-account utilities.
- Myth: "scheduled posts are shadow-banned". No official statement; measured effect is small (see finding 2); a brand-new account suddenly connecting a scheduler may look odd (vendor claim, low), so do 2-3 native posts first by owner if cheap.
- Instagram Trial Reels through the connector: not documented in Publora, about 78% fewer views via API, and need 200 (help text) or 1,000 followers (vendor text; conflict).
- Reposting TikTok-watermarked video to Reels: deprioritized (several blogs, low); always export our own clean render (our pipeline already does).
- Social links inside Roblox experiences: now banned; a developer reported an experience placed under review after link issues.
- Notifications as ads: Roblox bans disguised ads, false urgency, bait rewards; only existing players.
- Unlabeled realistic AI imagery on IG: limited recommendation. Our blocky stylized 3D should be exempt but label anyway.
- Bulk and templated sameness: YouTube treats repetitive template videos as inauthentic; vary hooks, scenes, scripts.
- Never trust LaunchData or promo-code counts as security; users can edit them.
- Reddit/X/Discord automation: Reddit requires registered bots and ends public API in 2027; X link-posts cost $0.20 each; mass joins or unsolicited DMs violate our own rules.
- Free-text survey fields or collecting age/identity: forbidden for a game with minors.

## 5. Numbers we can plan with

| Item | Number | Source | Confidence |
|---|---|---|---|
| TikTok init requests | 6/min/token; about 15 posts/day/account | TikTok docs (salvage) | high |
| TikTok unaudited client | private only, 5 users/24h | TikTok guidelines | high |
| TikTok caption | 2,200 UTF-16 chars | direct-post ref | high |
| IG API publishing | 100 posts/24h (page also says 50 carousel) | Meta docs | medium |
| IG caption | 2,200 chars, 30 hashtags | Meta docs | high |
| IG Reel length | 3 s to 15 min; 23-60 fps; <=25 Mbps; <=300 MB | Meta docs | high |
| YouTube uploads | 100/day, 100/min per project, 1 unit | Google docs | high |
| Threads | 250 posts, 1,000 replies per 24h | Meta docs | high |
| X | $0.015 post; $0.20 post with URL | X docs | medium-high |
| Discord bot | 50 req/s global | Discord docs | high |
| Publora free | 15 posts/month, 3 connections, 3 pending, 7-day horizon; media-URL 60/h; video <=150 MB | Publora docs (salvage) | medium-high |
| Publora Pro | from $5.99/month/account, 5,000 posts | Publora docs | medium |
| Scheduler reach cost | IG about -9%; TikTok about -8%, under-1K accounts -11% | Zernio 2026-12-01 | medium |
| Roblox analytics API | 30 queries/min; 1,468 days | Roblox docs | medium |
| Share link | metrics after 5 new users; D7 and 30-day revenue | Roblox devforum 2025 | high |
| LaunchData | 200 bytes decoded | Roblox docs | high |
| Custom events | 120+20xCCU/min; 3 fields; 100 names | Roblox docs | high |
| Notifications | 1/user/day; 13+; opt-in; game needs 100 visits | Roblox docs | high |
| Loudness | -14 LUFS, -1 dBTP | vendor blogs | low-medium |
| Safe zone (1080x1920) | keep text x 120-960, y 220-1450 | blogs, union | low |
| Captions | 3-7 words, 1-3 s chunks | OpusClip 2025 | low |
| TikTok completion benchmark | about 55% for 30 s videos | blog | low |
| Roblox views-to-plays conversion | not found | none | none |

## 6. Open questions

- Which Publora plan is attached, and does post_stats return anything for IG/TikTok (salvage says no)? Owner or one MCP call can answer.
- Does TikTok Studio offer CSV export with watch time/completion for our account type, and is there any official API for it?
- Is share-link id a queryable dimension in the Analytics Query API; does every creator account have beta access?
- Instagram app review and access level for reading own-account insights; actual Meta developer setup friction.
- Real views-to-Roblox-plays conversion for short video promotion (no benchmark found).
- Bluesky and Reddit exact rate limits and self-promo rules (fetches failed).
- Whether TTS vs captions-only changes retention for our content: needs our own A/B.
- Roblox rules for in-game surveys and reward codes: no official text found; engineering/owner should check Roblox Community Standards before shipping, and keep it to tap-choice with no personal data.
- Exact date and scope of the Roblox ban on in-experience social links.

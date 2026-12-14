# DISCORD.md - server blueprint for Wagyu Empire

Status: DRAFT for the owner. Nothing here has been created. Sources: STRATEGY section 7, R3 F1/F11, R4 F5/F7. Placeholders: [GAME_NAME] is the final locked name (never "Roblox" in the server name).

## 0. Purpose and timing
- Discord is a **retention, support and creator contact point**, not acquisition (R3 F1, F11; discovery needs 1,000 members + 8 weeks and excludes teens). Create it **after launch, when there is news** (STRATEGY section 7). Do not advertise it in-game: in-game text may only say "Links on our game's page". Put the invite in the Roblox game page Social Links and the Community, and on the owner's own social bios.
- Discord minimum age is 13 and accounts are teen-by-default (R3 F11). The server rules say 13+ and the tone is a craft-pride ranch club, not a kids club (R4 F5).
- No incentive to join: no codes, items, Robux or "boosts" for joining or inviting (R4 F7). Codes may be *posted* in #announcements only if CODES.md gate is cleared.

## 1. Roles (top to bottom)
| Role | Who | Permissions |
|---|---|---|
| Owner | The owner | Admin |
| Moderator | 2+ trusted **adults (18+)** the owner knows personally; never a single mod | Manage messages, timeout, kick; no ban without owner. No DMs to members (see 5) |
| Ranch Hand | Optional later: helpful long-term members, 13+ | Slow mode exempt in #help-and-tips only. No mod powers |
| Creator | Creators who accepted outreach, added by owner by hand | Post in #creator-corner, embed links there only |
| Tester | Invited bug reporters | Read #testing; same chat rules |
| Rancher | Everyone who accepts the rules | Read/write public channels, slow mode applies |
| Announcer | Webhook identity (not a role; webhook name "[GAME_NAME] News") | Posts only in announcement channels |

## 2. Channels (categories)
**START HERE** (read-only for Rancher)
- #welcome - what the game is in 3 lines, how to find it ("Search [GAME_NAME] on Roblox"), link to #rules.
- #rules - section 4 text.
- #announcements - updates, events, news. Webhook-fed. Followable. Read-only.
- #patch-notes - patch notes only. Webhook-fed. Read-only.
- #events-calendar - event dates in UTC plus local-time stamps. Webhook-fed. Read-only.

**RANCH TALK** (slow mode 10 s)
- #general-ranch - chat about the game.
- #help-and-tips - questions, grade tips, "why did my cow grade B3?". Slow mode 15 s.
- #ranch-showcase - screenshots of your own ranch. Images only plus a caption. No usernames of other players in captions.
- #suggestions - one idea per post; mods tag status (Planned / Maybe / Not planned). Slow mode 60 s.
- #bug-reports - template pinned: what happened, what you expected, device (phone/PC/console), about when. **Never** ask for passwords, ages or real names. Slow mode 60 s.
- #off-topic - clean chat. Slow mode 10 s.

**FANS AND CREATORS**
- #fan-art-and-clips - fan content under FAN_CONTENT.md. Slow mode 5 min.
- #creator-corner - Creator role only to post, everyone reads. Press-kit pointer, new build notices, private-server requests handled by the owner.

**MODERATION** (staff only)
- #mod-log, #mod-chat, #automod-alerts, #report-queue.

Keep it to roughly 12 public channels; more empty channels look dead.

## 3. Onboarding (Discord Community server features)
1. Enable Community, verification level **Medium** (verified email + account older than 5 minutes) at least; raise to High (10 min on server) if raids start. Explicit-media filter: **all members**. (UI names from memory; confirm in Server Settings.)
2. Rules screening: members must accept #rules before they can post.
3. Onboarding questions (no personal data, all skippable, no age or location questions):
   - "What are you here for?" -> Playing and tips (#help-and-tips, #general-ranch) / Showing my ranch (#ranch-showcase) / Reporting bugs (#bug-reports) / Making videos (#fan-art-and-clips, #creator-corner info).
   - "Want news pings?" -> Announcements / Patch notes / Events (assigns opt-in notification roles `ping-news`, `ping-patch`, `ping-events`; opt-in only, never @everyone).
4. Default channels: #welcome, #rules, #announcements, #general-ranch, #help-and-tips.
5. DM-spam filter and raid protection on (Safety Setup). Set "Restrict members from sending DMs to members they don't share a safe channel with" as the server default where Discord offers it.

## 4. Rules (written for 13+, short, plain)
> **Welcome to the ranch! Five rules keep it friendly.**
> 1. **Be kind.** No bullying, hate, slurs or harassment. Disagree with ideas, not people.
> 2. **Keep it clean.** Nothing scary, sexual, violent or gross. No swearing aimed at people.
> 3. **Keep yourself safe.** Never share your real name, address, school, phone number, passwords or photos of yourself. Never ask anyone else for theirs. Staff will never ask you for them or DM you first.
> 4. **No scams, spam or begging.** No "free Robux", no trading accounts, no links to other servers or games, no begging for items. No fake giveaways. Nobody here can give you Robux.
> 5. **Play fair.** No cheating tools, exploit sharing or account selling. Report bugs in #bug-reports instead.
> You must be **13 or older** to use Discord. If you are younger, please leave and come back when you are 13.
> Staff decisions are final in the moment; you can appeal politely in #help-and-tips by tagging @Moderator (no DMs).
> Something wrong? Use the "Report" option or tag @Moderator in the channel.
> This server is a fan community for [GAME_NAME]. It is not run by or endorsed by Roblox.

## 5. Moderation plan
- **Hours:** at launch a mod window of 2 x 1 h/day; outside it AutoMod holds the line. Pause pings when unstaffed. Slow mode on everywhere.
- **AutoMod rules** (Server Settings > AutoMod): block links (allow list: the game page host and the owner's social profiles); block keyword list (free robux, robux generator, gift card, discord.gg/, nitro gift, plus slurs list from Discord's preset); mention-spam limit 5; send flagged content to #automod-alerts; time out repeat triggers 10 min.
- **Escalation ladder:** (1) delete + friendly reminder in channel; (2) 10-min timeout; (3) 24-h timeout; (4) kick; (5) ban (owner approves). Immediate ban + report to Discord Trust and Safety for grooming, sexual content involving minors, threats, doxxing. Log every action in #mod-log with reason.
- **Minor safety (hard rules for staff):** no private DMs with members, ever; moderation happens in public channels or the ticket form; never ask a member's age or any personal detail (rule 3); if someone says they are under 13 the standard action is a kind reminder of Discord's minimum age then removal; two staff review any report about adult-to-minor contact; keep staff adults only.
- **Bots:** only well-known verified moderation bots from a short allow-list the owner picks; no bot that collects member data; no leveling/XP bots (engagement farming, push-to-grind) at launch.
- **Agent role:** agents draft FAQ answers and weekly "top questions" digests from exported text the owner pastes; they never read or post in the live server and never reply to members.
- **Weekly:** review #automod-alerts, top 5 repeated questions to FAQ.md, bug themes to the engineering team.

## 6. Announcement automation (webhooks an agent can drive)
Design: the agent **drafts**, the owner **approves**, a script **posts**. A webhook post is publishing (MARKETING_FRAME 1.7), so the agent never runs `--send`.
1. Agent writes `marketing/kits/community/announcements/<yyyy-mm-dd>_<slug>.json` (template: `_template.json`) with `"approved": false`.
2. Owner reads it, sets `"approved": true`, and runs: `node marketing/kits/community/announce.mjs <file> --send` in a terminal where the env variable named in the file (e.g. `DISCORD_WEBHOOK_ANNOUNCEMENTS`) is set. Without `--send` it only prints a preview (dry run).
3. The script refuses unapproved files, never prints the URL, sets `allowed_mentions` to none (no accidental @everyone), splits nothing silently (fails over 2,000 chars), waits once on HTTP 429 `Retry-After`, and does not retry a 404 (R3 F11: invalid requests count against the IP).
4. One webhook per channel: `DISCORD_WEBHOOK_ANNOUNCEMENTS`, `DISCORD_WEBHOOK_PATCHNOTES`, `DISCORD_WEBHOOK_EVENTS`. Store them only in the owner's environment variables, never in project files or chat.
5. Content rules for posts: facts only from GAME_FRAME/the game's patch notes; no pressure ("limited", "last chance"); no "buy"; mention Robux cost honestly if an item is paid; codes only if CODES.md gate is cleared.
6. Cadence: patch notes per update; events calendar weekly (Friday); announcements at most 2 per week. Roblox Community notify-all is separate (1 per 7 days, owner posts by hand; no API found, R3 F5).

## 7. What the owner must click once
1. Create a Discord server named "[GAME_NAME] Community" (no "Roblox" in the name); upload an icon from our own art.
2. Server Settings: enable Community; create the channels in section 2 (roughly 15 minutes), set slow modes, set verification Medium, explicit-media filter all, turn on Safety Setup raid and DM-spam protection.
3. Turn on Onboarding with section 3's questions; paste the section 4 rules.
4. Set up AutoMod (section 5).
5. Recruit 2 adult moderators the owner personally knows; give them Moderator.
6. For each of the three announcement channels: Channel Settings > Integrations > Webhooks > New Webhook; name "[GAME_NAME] News"; copy URL into an environment variable (setx on Windows); never paste the URL into a file or chat.
7. Create a permanent invite (no expiry, no max uses) and add it to the game page Social Links, the Roblox Community and the social bios. Do not put it in the game.
8. Follow Discord's current teen-safety defaults; re-check them quarterly (rules drift, R4 risk register).
Total: about 60-90 minutes one time, then 30 minutes/week for moderation and approving announcement files.

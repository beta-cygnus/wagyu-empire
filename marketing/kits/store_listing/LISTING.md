# Wagyu Empire - Roblox listing kit (draft for the owner; nothing here is published)

Status: draft v1, 2026-12-13. Everything below is ready to paste into Creator Hub. Platform limits quoted from `research/R1_roblox_discovery.md` (Creator Hub docs dated 2026-12-11) unless marked "memory": field limits marked "memory" (name 50 characters, badge name 50, badge description 1,000, pass name and description) are from my recollection of the Creator Hub forms and must be checked on the live form. Companion files: `ART_BRIEFS.md` (icon and thumbnail briefs), `mockups/*.svg`, `AB_TEST_PLAN.md`, `LOCALIZATION.md`, `description_en.txt` (the plain-text paste file).

Rules this kit follows (MARKETING_FRAME section 1): no Roblox logo or avatars, no "free Robux", no giveaways, no codes, no emoji or brackets in the name, no hashtags, no links or handles in game text, nothing that the game design does not contain, no urgency or "buy" language for a young audience.

## 0. Owner checks that are still pending (do these before anything is typed into the form)

1. **Name availability.** Search Roblox for the chosen title (exact and close variants) and confirm the exact title ranks first and does not collide with an existing game. Not done by me: web hygiene forbids putting the working title in a query.
2. **Trademark check.** "Wagyu" is a generic product term. "Wagyu Empire" is not cleared: run a trademark search (for example USPTO, EUIPO and J-PlatPat for the Japanese market) for "Wagyu Empire" and the four alternates in section 1 before the first public post. Never use protected regional names (Kobe, Matsusaka, Omi) anywhere.
3. **Never rename after launch** (R2 section 3.2, STRATEGY section 2). Decide once.
4. Re-read the live Creator Hub forms for the character limits and the maturity questionnaire wording; both change.

## 1. Title options (limit 50 characters, memory)

R5 F8: top new simulators use plain verb-led or noun-led names; Roblox shortens names with brackets, parentheses or emoji. R5 F6: nobody searches "wagyu" on Roblox in a measurable way, so discovery comes from Recommended and from genre words (tycoon, ranch, simulator). R1 F10: search is hybrid lexical plus semantic on title, description and creator; there is no published ranking rule, so treat the rationale below as inference (low to medium confidence).

| # | Title | Chars | Search and positioning rationale |
|---|---|---|---|
| 1 | **Wagyu Empire** | 13 | The brand. Unique, so the exact-name search ("Wagyu Empire") ranks first and every video can say one name (STRATEGY section 2 decision). "Empire" signals business-sim depth and prestige; "Wagyu" is the distinctive theme in an empty niche. Genre words go in the first 160 characters of the description and in Promotional Text. Weakness: no genre word in the name itself. |
| 2 | Wagyu Ranch Tycoon | 18 | Carries "ranch" and "tycoon", the two words players actually type for this genre (R5 F6). Strong for generic search. Weakness: reads like a template tycoon (R5 F10 AI-clone saturation, curators call copies a hard sell), and "Tycoon" implies a light game while our depth is the differentiator. |
| 3 | Wagyu Empire Tycoon | 19 | Brand plus genre word with no punctuation. Best compromise if the owner wants a genre word in the name. Weakness: the name is longer in every caption and the video rule "one exact name" then means saying "Wagyu Empire Tycoon" everywhere. |
| 4 | Run a Wagyu Ranch! | 18 | Copies the verb-led formula of the current top new simulators ("Run a Restaurant!", "Build a Bakery"; R5 F8). Easy to read in a feed. Weakness: generic, hard to protect as a brand, the exclamation mark is stylistic noise, and "Wagyu" alone does not communicate premium. |
| 5 | Raise Wagyu: Ranch Sim | 22 | Describes the action and the genre in plain words, good for semantic search. Weakness: the colon and the "Sim" tag are exactly the "[tag]" style that Roblox is moving away from (R5 F8); the cheapest of the five as a brand. |

**Recommendation: 1, "Wagyu Empire"** (matches STRATEGY section 2). Put "ranch tycoon and business sim" in the first sentence of the description and in Promotional Text. Fall back to option 3 only if the owner's own name search shows the bare brand is unfindable (for example if many similarly named games already exist). Owner must complete the availability and trademark checks in section 0 first.

## 2. Experience description (limit 1,000 characters; the first 160 act as the hook; no hashtags)

Source: `description_en.txt` (911 characters, first line 154 characters; verified with a character count). It leaves about 85 characters if you append one update-log line. Written for players first (loop, feeling) and for search second (ranch tycoon, business sim, wagyu, A5, breeding, restaurant contracts, butchery, simulator words appear naturally once each).

```
Wagyu Empire is a ranch tycoon and business sim. Raise calves into prize wagyu, chase the legendary A5 grade and grow a run-down ranch into a beef empire.

You inherit two pens and a little money in the hills of Mizuho Province. Care for each cow by hand, choose its feed, then watch the grade reveal as marbling, colour, firmness and fat tick in before the stamp comes down.

WHAT YOU DO
- Raise cattle from calf to finished, sell at auction
- Build a butchery and turn animals into cuts
- Fill restaurant contracts, grow your reputation
- Breed bloodlines, find mutations, fill the collection
- Hire staff, research upgrades, open a shop
- Hand on the ranch (Legacy) and start again, stronger

Quality beats quantity: one well-raised cow can out-earn a crowded pen, and every number is shown so you see why it graded that way.

Phone, tablet, desktop or gamepad. Visit other ranches in the shared market town.
```

Honesty check against GAME_FRAME: two pens and a little money (section 1); hand care, feeds, grade reveal with four sub-scores (sections 2, 4, 11); butchery, contracts, breeding with mutations, collection, staff, research, shop, Legacy (sections 3, 12); "quality over quantity" and "every number is legible" (section 2 pillars); mobile, desktop, gamepad, shared market town (section 1). Do not add a feature to this text until it is in the shipped build.

Promotional Text (R5 F8, separate beta field; secondary info only; keep under about 60 characters, memory): "A5 chase: raise one perfect cow" at launch; later the event or update name.

## 3. Genre, devices and maturity questionnaire guidance

* **Genre:** Simulation > Tycoon (R1 F10: there is no "business" or "farming" genre; genre drives genre Charts). If a more specific sub-genre such as Incremental appears in the live list and fits better, prefer the one that matches the first five minutes the player actually sees.
* **Devices:** phone, tablet, computer, console (tick console only if gamepad play has been tested; GAME_FRAME section 1 says gamepad is supported). Max players 8 (server size).
* **Maturity (content) questionnaire.** Answer from the build as shipped, never from this list (the questionnaire wording is not in my sources; this is guidance from the design, check each question live). Expected honest answers from GAME_FRAME:
  * Violence / blood / gore / weapons: none. Cattle are "sent to auction" or "sent to the butchery" off-screen, the butchery deals in crates and cuts, no slaughter depiction (section 1).
  * Fear, crude humour, sexual or romantic content, drugs, alcohol, tobacco, strong language: none.
  * Gambling: none. There is no paid randomness (section 10); calf offers and breeding show genes, stars, ranges and odds before commitment. If any chance-based reward exists in the final build, answer the paid-random question truthfully and keep yen packs hidden when `PolicyService` reports `ArePaidRandomItemsRestricted`.
  * Social features: players can visit each other's ranches in a shared town. Free-text visible to other players: none (cow names come from a curated list with a re-roll button, section 10). Platform chat is Roblox's own. Trading between players: none in the design.
  * Real-world references: wagyu, A5, BMS are generic terms. All regions, bloodlines and restaurants are fictional. No real brand names.
  * Target rating: Minimal or Mild. R1 F4 requires Minimal, Mild or Moderate for the Kids/Select gate, so a truthful low rating is also strategically useful.
* **Owner reach checklist** (R1 F4, from STRATEGY): ID verification, 2-step verification, the content rating, the Plus or per-game fee route, then the Highly Engaged Player bar (verify the live number in Creator Hub the day of launch).

## 4. Social links (R1 F5: up to 3, visible only to age-verified 16+; in-game text may only say "Links on our game's page")

I could not confirm which link types Roblox offers (memory: Facebook, X, YouTube, Twitch, Discord, Roblox Group, Guilded, possibly others). Our active channels are Instagram and TikTok; if neither type is offered, use whichever of YouTube or a Roblox Group exists, and note that Instagram and TikTok traffic then flows through share links (R1 F5), not the social-links button. The owner supplies every URL; agents never create or post anything.

| Slot | Link title (short; check the live limit) | Text if a description field exists |
|---|---|---|
| 1 | Wagyu Empire on TikTok | Short clips of the ranch and the grade reveal. Animated stories are labelled as such. |
| 2 | Wagyu Empire on Instagram | Ranch glow-ups and wagyu facts, with player ranches shown only with permission. |
| 3 | Wagyu Empire Group (or YouTube) | Update notes and event dates. |

Share links (one per channel and per series, R1 section 3.1; owner creates them under Creator Dashboard > Creations > Share Links): `ig_bio`, `ig_reel`, `tt_bio`, `tt_pinned`, `yt_desc`, `launch_day`. Each gets its own Link Visits row in Analytics Home.

## 5. Update-log template (paste into the Updates / event description; also the source for Promotional Text)

Keep each entry short, factual, kid-readable, with no purchase wording and no promises about future features. Register every update as an Experience Event (R1 F7, F9).

```
UPDATE <n> - <short name>   (<date>)
NEW:      <what a player can now do, one line each, max 3>
CHANGED:  <balance or quality-of-life changes with the number, e.g. "Calf offers now show genes before you pick">
FIXED:    <player-visible bugs, one line each>
NEXT:     <one honest sentence, or omit>
Event:    <event name>, <start> to <end>  (register as an Experience Event)
```

Example (fictional numbers, for format only):
```
UPDATE 3 - Contract Season   (2027-01-24)
NEW:      Two new restaurant buyers. Contract board shows required grade and kg.
CHANGED:  Cold storage holds more kg per level.
FIXED:    Grade reveal sometimes skipped the BMS plate on small screens.
```

## 6. Badges (26 proposed)

Roblox allows 5 free badge creations per 24 hours, then 100 Robux each (R1 section 5), so create them over five days at no cost; award order below is the creation order (early-game first, so badges can ship progressively). Name limit 50, description limit 1,000 (memory). Every trigger maps to a real stat key or event in GAME_FRAME sections 3, 7, 8 and 12; thresholds marked "tune" depend on config the economy team owns. Badges must reflect play, never purchases, and must not be awarded for rating or favouriting (R1 section 4).

| # | Badge name | Description | Trigger (GAME_FRAME) |
|---|---|---|---|
| 1 | Welcome to the Ranch | You inherited a run-down ranch and two pens. The first day is the hardest. | first load, stat `logins` >= 1 |
| 2 | First Calf | You bought your first calf and the herd began. | `cows.bought` >= 1 |
| 3 | Gentle Hands | You looked after your cattle by hand: feeding, brushing and calming. | `care.actions` >= 50 (tune) |
| 4 | First Reveal | Your first finished animal went through the grade reveal. | `cows.finished` >= 1 |
| 5 | First Sale | You sold an animal at auction and opened the books. | `cows.sold` >= 1 |
| 6 | Tutorial Graduate | You finished the starting quest chain and learned the ranch. | tutorial chain complete (`Quests.Completed`) |
| 7 | Master Builder | You built or upgraded buildings across the ranch. | `facilities.built` >= 5 (tune) |
| 8 | Butchery Open | Your butchery is open: animals now become crates of cuts. | facility `butchery` level 1 (`sys.processing`) |
| 9 | Cut Above | You processed your first animal into cuts. | `cows.processed` >= 1 |
| 10 | First Contract | You filled a restaurant contract to order. | `contracts.completed` >= 1 |
| 11 | Reliable Supplier | You completed ten restaurant contracts. | `contracts.completed` >= 10 (tune) |
| 12 | First Hire | Your first staff member joined the ranch. | `staff.hired` >= 1 |
| 13 | Genetics Lab | You opened the Genetics Lab and began breeding. | `genetics_lab` built (`sys.breeding`) |
| 14 | Homebred | A calf was born on your ranch from your own bloodline. | `cows.born` >= 1 |
| 15 | Lucky Mutation | A breeding produced a mutation. | `breeding.mutations` >= 1 |
| 16 | Five-Star Pedigree | You owned a 5-star animal, the rarest rating. | `best.stars` = 5 |
| 17 | Bloodline Collector | You discovered five different breeds for your collection. | `collection.breeds` >= 5 (tune to config) |
| 18 | Rising Marbling | You raised an animal with a marbling score of BMS 8 or better. | `best.bms` >= 8 |
| 19 | First A4 | Your first A4 grade, the step before the legend. | `cows.graded.A4` >= 1 |
| 20 | The A5 | You raised your first A5. The stamp came down in gold. | `cows.graded.A5` >= 1 |
| 21 | Perfect Twelve | You raised an animal at BMS 12, the top of the marbling scale. | `best.bms` >= 12 |
| 22 | Million-Yen Cow | One animal sold for one million yen or more. | `best.sale` >= 1,000,000 |
| 23 | Lab Coat | You completed your first research project. | `research.completed` >= 1 |
| 24 | Local Name | Your reputation reached the Regional tier. | `rep.tier` >= 3 |
| 25 | A National Name | Your reputation reached the National tier and unlocked the Legacy path. | `rep.tier` >= 4 (`sys.prestige`) |
| 26 | Open for Business | Your farm shop opened and customers started to arrive. | `farm_shop` built (`sys.retail`) |
| 27 | Seven Days Running | You came back to the ranch seven days in a row. | `daily.streak` >= 7 |
| 28 | Handing On | You completed your first Legacy and passed the ranch on. | `prestige.count` >= 1 |

(28 listed; ship any 20 or more. If only 20, drop 7, 11, 17 and 27 first. Badge icons: reuse the icon palette, one simple blocky glyph per badge on a washi circle, grade colours for tiers; never the Roblox logo.)

## 7. Game passes and developer products (GAME_FRAME section 10; names 50 chars, memory)

Principles: the game is fully playable without any of them; each text says exactly what it does, with the numbers from the design; no urgency, no "best value", no suggestion that spending is expected, no purchase prompts in the tutorial; nothing random is sold. Price: **left to the owner**. Pass ids stay 0 (not for sale) until the owner creates them (GAME_FRAME section 10). Any figure in brackets below is a placeholder to fill from the final config, not a promise.

### Game passes (one-time, permanent)

| Id | Name | Description (shown on the pass page) |
|---|---|---|
| `vip` | VIP Rancher | Your cattle sell for 15% more at auction and wholesale. Adds a gold name on your ranch sign and a small daily bonus. Everything else in the game is the same for everyone. |
| `offline_plus` | Longer Rest | While you are away your ranch keeps working for up to 12 hours instead of 2, and offline progress is 25 percentage points more efficient. Nothing changes while you are playing. |
| `auto_care` | Stable Hand | Basic automatic care from your very first minute: feeding and routine care happen on their own. Hands-on care still gives the best grades. |
| `big_ranch` | Bigger Ranch | Adds 4 extra pens to your ranch. More room to raise cattle; it does not change how fast an animal grows or its grade. |
| `lucky_genes` | Gene Spark | Raises the chance of a mutation when you breed. The offspring ranges and mutation odds are always shown before you confirm, and a higher chance is not a guarantee. |

### Developer products (repeatable)

| Product | Name | Description |
|---|---|---|
| Yen pack, small | Pocket Money | Gives yen equal to [15] minutes of your current income. The amount is shown before you buy and scales with your ranch, so it is fair at every stage. |
| Yen pack, medium | Day's Takings | Gives yen equal to [1 hour] of your current income (shown before you buy). |
| Yen pack, large | Season's Takings | Gives yen equal to [4 hours] of your current income (shown before you buy). |
| Time skip, short | Fast-Forward 30 Minutes | Fast-forwards your ranch by 30 minutes of progress. Animals grow and income arrives as if you had played that time. It does not change a grade. |
| Time skip, long | Fast-Forward 2 Hours | Fast-forwards your ranch by 2 hours of progress. Same rules as the short skip. |
| Boost bundle | Care Boost Bundle | [Fill from final config: names and durations of the included boosts, for example growth and marbling]. Timed boosts; the list and times are shown before you buy. |
| Starter pack (one time) | Starter Pack | A one-time pack for new ranchers. [Fill from final config: exact contents listed here.] Everything inside is shown before you buy; nothing is random. |

Checks before listing: hide yen packs when `PolicyService` reports `ArePaidRandomItemsRestricted` (section 10); descriptions must always match the shipped numbers; never name a product "free", "Robux", or "limited time" unless a real timer exists; review at 13 and under for exhortation language (MARKETING_FRAME section 1, rule 4).

## 8. Paste order for the owner

1. Section 0 checks. 2. Create the experience with the chosen title, `description_en.txt`, genre, devices, maturity answers. 3. Upload icon and thumbnails from the real build (`ART_BRIEFS.md`, `AB_TEST_PLAN.md`). 4. Social links and share links. 5. Badges (5 per day). 6. Passes and products (after the economy has been tuned). 7. Switch on auto-translation and have the per-language checks in `LOCALIZATION.md` done. 8. First update-log entry plus an Experience Event.

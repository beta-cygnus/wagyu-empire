# Known issues (delivery of 2026-12-13)

Sources: `STATUS.md`, `design/reports/reconcile-D.result.txt` and `reconcile-E.result.txt` (team open issues),
`design/requests/STUDIO.md`, `design/inbox/_unrouted.md`. Team names (G1, G12b, ...) are the owning teams.

## You may notice these in the first 15 minutes

- Tutorial callout placement: on the real engine (round C build) the step-1 callout sat on the nav rail and
  covered a button. G12b rewrote the placement (`src/client/UI/Screens/Tutorial.luau`, CalloutLayout); reported
  fixed, not yet re-checked on the real engine. When every position would cover something, the bubble hides and
  only the ring and arrow guide you (by design).
- HUD top-left pill under Roblox's top-bar buttons, the "Unknown" reputation pill without a label, a missing-glyph
  box before tutorial step titles, cut nav labels ("Achievem...", "Leaderboa..."): G9b/G6b, reported fixed in
  round C; the 22:10 Studio screenshot of the HUD showed these fixed on desktop size only.
- Symbols not yet confirmed on the real engine: ★ ♀ ♂ ≈ ≥ (Herd, CowDetail, Breeding, Collection; G10), and the
  em dash, ellipsis, bullet, middle dot, multiply sign and guillemet in Screens C text (G12a). They may show as boxes.
- Icons: the research quest 'Peer Review' (`QuestDefs.luau:364`) uses the same syringe icon as the vet (G1 note).
- Data exists but the UI does not show it yet: the calf shop sale-value line (waits for G3's
  `derived.market.offerQuotes`; G10); the butchery quote per animal (G4 added it, G11 screens to display it).
- Store: a time skip that hit its daily cap may read "Purchased" until the Store screen reads `dailyCapped`
  (G8 to G12a, round D; not confirmed fixed).
- No preview of the net yen a time skip will earn before you buy it (G8, not built).
- Pacing: tutorial step `tut.more_pens` now needs a second animal to finish (Pens level 2 needs 2 finished cattle);
  quest text updated by G6b. Quest and daily yen rewards were cut to a quarter and capped at 15 minutes of income.
- Earlier e2e run: tutorial step `tut.first_care` completed by itself (`E1_FirstSession`, STATUS 22:15).

## Not verified on the real engine yet

- Multiplayer (8-player server, visiting ranches): suite planned (SM), no result recorded.
- Phone and tablet layouts: only checked headlessly in dp numbers (G12b, G10 Herd filter dropdown); re-check request
  in `_unrouted.md`.
- Real mouse clicks through the screens: no real-click pass has run.
- The symbol set (Theme.Glyph sheet requested by G9a, G10 in `_unrouted.md`).
- The unit suite on the real VM (ST), the tour and flow suites (SC, SF): written, never run.
- Utf8 edge case: Luau `utf8.len` may accept code points the engine refuses (G7, not probed).
- Time-skip join hitch (catch-up) not measured in Studio (G8).

## Economy and balance

- The balance lane has not reported on round D/E changes yet; every number below is a team estimate.
- 1-star calf price is about 38% of its auction value (target 25-35%); 5-star well-raised value about 3.68M yen,
  below the GAME_FRAME target of about 6M (G1).
- Collection milestones now pay at most 10 minutes of income each; first Legacy should land at 5-6 h, not
  re-measured (G2).
- `tools/balance/probe_value.luau` prices butchery cuts without the pedigree multiplier, so its butchery ratios
  are wrong (G3 to BH); BH's "butchery destroys high-star value" finding is probably from older code (G4).
- Facilities, staff and research gain/payback figures are a rough income model, not a simulation (G5).
- New prices (calf rows 1,000 to 380,000; base price per kg 5.6) wait for BH to re-measure (`_unrouted.md`).

## Saves and data

Real-DataStore suite (run 20261213-221945) found four defects; all four are reported fixed, not yet re-checked on
the real engine:
- A save that lost its meta table loaded as a fresh ranch and was then overwritten (K, `Migrations.isRanch`).
- An envelope with no data field was misread (G7, `SessionLock.luau`).
- A save newer than the game was refused too late (G7 changed `maxDataVersion`), but `Main.server.luau` still calls
  `DataService.init()` without it, so a corrupted large `v` is refused (G8, open).
- The engine refuses strings that are not valid UTF-8; the mock now matches (G7).
- Open edge case: if our own locked save is wiped externally mid-session, saving stops (no write) rather than
  restoring (G7, by choice).

## Tests and tools

- Product specs at 22:30: 1081 passed, 1 failed (`Monetization.spec.luau:414`, time skip). Round E's market fix
  should pass it, and G3 reports it makes `Herd.spec.luau:856` fail ("automated care keeps working through a time
  skip": the calf is now auctioned during the skip). Round E was not re-verified in the sources I read.
- Red-team suites: 437 of 443 on round C code; teams say 4-5 of the 6 failures are mistakes in the tests. The RT
  maintainer lane has not reported.
- End-to-end: `E2_EveryScreen` did not finish within 35 minutes; it must switch to FilterPicker on phones (G10).
- Analyzer false positives: wildcard events, HINT-UNSET/COMMAND-UNDEFINED when given only some paths,
  `RT_Saves.spec.luau:333` "Reputation*", HINT-UNREFERENCED hint ids; check-contracts gave different results on
  back-to-back runs during edits (K).

## Deferred until after this delivery

- Marketing videos: 21 of 22 storyboards rendered (story_004 failed), under review; nothing published.
- Balance tuning from the balance lane, new red-team attacks, analyzer work, e2e lane.
- Multiplayer, phone/tablet and real-click checks on the real engine.
- Re-publish of the private place for phone testing (needs owner approval).
- Release checklist and public release.

# Requests addressed to G6b

Routed mechanically from design/requests/*.md. One line per request: NEW or seen (already routed in an earlier round) | who asks | which file | what they need.

- NEW | from G10 | src/client/UI/Screens/Tutorial.luau | HintIds you asked for are set exactly: CalfShop.Buy, CowDetail.Care, CowDetail.Feed, CowDetail.Grade, Herd.List, Breeding.Start, Breeding.Pairs, Collection.List (full list in design/specs/G10_ScreensA.md §7). CowDetail.* targets exist only while CowDetail is open (open it with { cowId }).
- NEW | from G5 | src/shared/Config/QuestDefs.luau | Pens start unbuilt (level 0; the 2 starting pens are Balance.BASE_PEN_CAPACITY): reword the facility.pens >= 2 quest to "Build the Pens and expand them to level 2"
- seen | from K | your Systems/*.luau | ctx.now does not advance during sim:fastForward (time skip): advance every timer by dt in step, never by comparing ctx.now with a stored timestamp, or time skips will not progress it.
- seen | from K | your specs | Helpers.newGame defaults to strict = true (any error in init/step/onEvent/contribute/derive throws in tests); production Sim.new() isolates such errors per hook.

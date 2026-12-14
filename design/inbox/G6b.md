# Requests addressed to G6b

Routed mechanically from design/requests/*.md. One line per request: NEW or seen (already routed in an earlier round) | who asks | which file | what they need.

- NEW | from K | your Systems/*.luau | ctx.now does not advance during sim:fastForward (time skip): advance every timer by dt in step, never by comparing ctx.now with a stored timestamp, or time skips will not progress it.
- NEW | from K | your specs | Helpers.newGame defaults to strict = true (any error in init/step/onEvent/contribute/derive throws in tests); production Sim.new() isolates such errors per hook.

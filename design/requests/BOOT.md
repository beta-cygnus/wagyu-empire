# Boot check requests (MI, tools/rbxmock/tests/smoke-boot.luau)

Run 2026-12-13 on the integrated mock (class database strict "warn", platform + visual services), phases
boot / join / play 30 s / leave / rejoin / shutdown, with and without --require-all (162 modules):
`RESULT errors=0 unknown=0 unimplemented=0 marshal=0 warnings=0`. Both players' saves (`u_101`, `u_102`)
reach the DataStore at shutdown. No game defect to route from the boot check this round; the parse error
M3b reported in `src/client/App/ScreenManager.luau:510` is fixed. New lines go below, one per defect:
`-> <Team> | <file:line> | BOOT: <what is wrong, evidence, suggested fix>`.

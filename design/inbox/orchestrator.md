# Requests addressed to orchestrator

Routed mechanically from design/requests/*.md. One line per request: NEW or seen (already routed in an earlier round) | who asks | which file | what they need.

- seen | from G13a | default.project.json | Set `Workspace.StreamingEnabled = false` (static world is ~2,100 parts; G13b R7). Plot and Town models are already `ModelStreamingMode = Persistent` as a fallback.
- seen | from G13b | default.project.json | `Workspace.StreamingEnabled = false` (same request as G13a): focus shots and other ranches need the plot models present on every client
- seen | from G9b | tests/specs/{AppLogic,SettingsDefs}.spec.luau | record ownership as G9b (pure-module specs for the client shell and SettingsDefs).

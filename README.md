# Dux Herdr Fleet

Multi-machine agent fleet monitor and inline triage controller for
[Dux Shell](https://duxlabs.dev), built natively for
[Herdr Desktop App (`herdr-app`)](https://herdr.dev) and `herdr-core` (`hc`).

Starting with version 2.0, the plugin retires all legacy `herdr` 0.9.x TUI
code (periodic SSH polling per host, `kitty` remote-control overlay automation,
Wayland virtual-keyboard key injection, and fuzzy notification matching) and
targets `herdr-core` (`hc`) + `herdr-app` exclusively. Users still running the
deprecated `herdr` TUI can pin the
[`v1.3.3`](https://github.com/arqueon/dux-herdr-fleet/releases/tag/v1.3.3)
release.

![Dux Herdr Fleet popout and per-state status overview](assets/screenshot.png)

## Why v2 targets `herdr-core` and `herdr-app`

`herdr-core` already maintains persistent multiplexed connections across local
and remote machines, while `herdr-app` exposes structured layout inspection and
instant pane navigation over a local Unix socket (`~/.config/herdr-app/herdr-app.sock`):

- **Event-driven streaming with zero idle polling.** A single background
  collector keeps `hc events --json` open across the desktop session, updates
  terminal state in memory as OSC 7501 transitions arrive, caches machine and
  server metadata, and watches `herdr-app` state files via `stat()` without
  spawning subprocesses while idle or when `herdr-app` is closed.
- **Compositor-independent Wayland window focus.** Switching to an agent combines
  `herdr-app do agent.focus` (~4 ms) with Dux Shell's native
  `Quickshell.Wayland.ToplevelManager` and `CompositorService.activateToplevel()`,
  raising `herdr-app` and suppressing duplicate desktop alerts on every Wayland
  compositor supported by Dux Shell.
- **Exact parity with Herdr's `Agents` sidebar.** Priority ordering, seen/unseen
  turn tracking, pinned rows, title cleaning, `space · detail` disambiguation,
  and nested sub-agent trees follow Herdr Desktop App's own `Agents` model.

## Features

- **Herdr ram icon and per-state bar counters.** Displays a TinySVG-compatible
  Herdr ram glyph (`DSVGIcon`) tinted by top fleet urgency alongside per-state
  counters (`blocked · done · working · idle`), with modes for *Active states
  only*, *Total agents*, or *Herdr logo only* in horizontal and vertical bars.
- **Herdr `Agents` priority order and `Spaces` view.**
  - *Priority view (default):* `Pinned` → `Needs you` (`blocked` and `error`,
    with OSC 7501 `permission`, `question`, and `auth` badges) → `Done` (unseen
    completed turns; already-viewed turns settle into `Idle` matching Herdr App)
    → `Working` (live OSC 7501 status messages and `0–100%` progress bars) →
    `Idle`, ordered within each tier by most recent state transition.
  - *Spaces view:* one-click header toggle grouping agents by Herdr workspace
    with clickable space headers and remote host tags.
- **Nested sub-agent trees.** Child sub-agents (`├─` / `└─`) nest under their
  parent terminal with collapsible counts and urgency promotion; clicking a pane
  sub-agent focuses its pane, while headless sub-agents open in `terminal.peek`.
- **Inline terminal triage (`hc read`, `hc send`, `hc interrupt`).** Right-click
  any agent row (or click its terminal icon) to inspect the live terminal screen
  tail, reply to a prompt (`hc send --force` when blocked), interrupt a running
  turn, pin/unpin (`terminal.pin`), peek (`terminal.peek`), or terminate a
  terminal with two-click confirmation.
- **Quick agent launcher (`+`).** Start a new space, a new tab, or a headless
  `hc run --bg` job on any reachable machine using detected coding agents
  (`Claude Code`, `Antigravity`, `Codex`, `Hermes`, `Shell`) with target folder
  and initial prompt.
- **Headless and finished drawers.** Collapsible sections for background
  `hc run --bg` terminals (with one-click promotion to a visible pane via
  `terminal.keep`) and recent exited runs (`exit_code` status and `hc rm`
  cleanup).
- **Focus-aware desktop alerts and Control Center tile.** Optional clickable
  `dms notify` alerts (`Open` and `Peek` actions) fire on `blocked`/`error` (or
  `done`) transitions only while `herdr-app` does not hold Wayland window focus.
  Also provides a Control Center tile with expandable priority summary.

## Requirements

- Dux Shell `>= 2.0.0`
- `herdr-core` (`hc`) `>= 0.1.19` on `PATH` (or `~/.local/bin/hc`)
- `herdr-app` (Herdr Desktop App) on `PATH`
- `python3` (standard library only)

## Install

Install **Dux Herdr Fleet** (`duxHerdrFleet`) from *Dux Settings → Plugins →
Browse*, or via CLI:

```sh
dms plugins install duxHerdrFleet
```

For a manual installation:

```sh
git clone https://github.com/arqueon/dux-herdr-fleet.git \
  ~/.config/dms/plugins/duxHerdrFleet
dms ipc call plugin-scan scan
dms ipc call plugins enable duxHerdrFleet
```

Then add **Dux Herdr Fleet** to any bar from *Dux Settings → Bar → Add Widget*.

## Usage and IPC

- **Left-click bar pill:** toggle the fleet popout.
- **Middle-click bar pill:** open or focus the `herdr-app` window.
- **Right-click bar pill:** force an immediate fleet snapshot refresh.
- **Left-click agent row:** focus that agent's space, tab, and pane in `herdr-app`.
- **Right-click agent row (or click terminal button):** open inline terminal
  preview and quick reply controls.

Available IPC commands (useful for compositor key bindings):

```sh
dms ipc call duxHerdrFleet toggle        # Toggle popout
dms ipc call duxHerdrFleet open          # Open popout
dms ipc call duxHerdrFleet close         # Close popout
dms ipc call duxHerdrFleet focusUrgent   # Focus top blocked / unseen-done agent
dms ipc call duxHerdrFleet focusWindow   # Activate the herdr-app Wayland window
dms ipc call duxHerdrFleet refresh       # Trigger immediate snapshot refresh
dms ipc call duxHerdrFleet status        # Print JSON fleet totals
```

## Development

```sh
python3 -m py_compile collect-fleet focus-target
jq empty plugin.json translations/es.json
dms ipc call plugin-scan reload duxHerdrFleet
```

Because the QML engine caches `qmldir` singletons (`HerdrFleetController.qml`)
across `plugin-scan reload`, reload or restart the shell service after changing
IPC method signatures:

```sh
systemctl --user reload dms.service
```

## Licensing

Plugin code is MIT licensed (see [LICENSE](LICENSE)); originally forked from
[`Mor-dev/herdr-agent-monitor`](https://github.com/Mor-dev/herdr-agent-monitor)
and redesigned in v2.0 around `herdr-core` (`hc`) and `herdr-app`.
`assets/herdr-ram.svg` is adapted from [`herdrdev/herdr`](https://github.com/herdrdev/herdr)
under the Apache-2.0 license.

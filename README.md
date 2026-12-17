# Dux Herdr Fleet (`duxHerdrFleet`) — v2.0

Real-time multi-machine agent fleet monitor and quick triage controller for **[Dux Modular Shell (DMS)](https://danklinux.com)**, rebuilt from the ground up for **[Herdr Desktop App (`herdr-app`)](https://herdr.dev)** and **`herdr-core` (`hc`)**.

![Dux Herdr Fleet v2.0 popout](assets/screenshot.png)

---

## 🚨 What's New in v2.0 — Full Transition to `herdr-core` (`hc`) & Herdr Desktop App

> **Breaking architectural change:** Starting with **v2.0.0**, Dux Herdr Fleet drops all legacy **`herdr` TUI** code and targets **`herdr-core` (`hc`) + Herdr Desktop App (`herdr-app`)** exclusively.
> *(If you still rely on the deprecated `herdr` 0.9.x TUI multiplexer, pin the [`v1.3.3`](https://github.com/arqueon/dux-herdr-fleet/tree/878aaface5300154c2827e527302cadf14f44eb6) commit.)*

### Why v2.0 leaves the TUI behind

In `v1.x`, most of the plugin existed to work around limitations of the old `herdr` TUI: spawning periodic SSH snapshots per machine, caching stale remote state, driving the TUI's `Go to` overlay via `kitty` remote control or a Wayland `zwp_virtual_keyboard_v1`, and fuzzy-matching notification text.

With **`herdr-core` (`hc`)** and **`herdr-app`**, all of that technical debt disappears:

- **Zero polling fan-out — true real-time streaming:** `herdr-core` already maintains persistent multiplexed connections to every remote machine (`hc machine ls`). Dux Herdr Fleet subscribes to `hc events --json` once across your entire desktop session and reacts in milliseconds whenever any local or remote agent changes state.
- **Native cross-machine window focus (no `kitty`, no virtual keyboard):** `herdr-app do agent.focus` switches spaces, tabs, and remote machines natively in ~4 ms, then focuses the `herdr-app` window in **Niri**, **Hyprland**, or **Sway**.
- **Exact Herdr `Agents` ordering & visual model:** Mirrors the priority sections, seen/unseen turn tracking, pinning, title cleaning, and nested sub-agent trees of Herdr Desktop App's own `Agents` sidebar.
- **Inline terminal triage right from the bar:** Preview a terminal screen (`hc read`), answer a blocked prompt (`hc send`), interrupt a runaway turn (`hc interrupt`), pin/unpin (`terminal.pin`), peek (`terminal.peek`), or launch a new space/tab/background agent without leaving your current workspace.

---

## ✨ Key Features

- **Herdr Logo & Per-State Bar Counters**:
  - Displays the official **Herdr ram icon** tinted dynamically by fleet urgency (`Needs you` → `Working` → `Done` → `Idle`).
  - Instead of a noisy lumped total, shows crisp **per-state counters** (`blocked · done · working · idle`, with geometric Herdr indicators: solid urgency dots and a hollow ring for `idle`), or switch to *Active states only*, *Total agents*, or *Herdr logo only*.
- **Exact Herdr `Agents` Priority Order (with Space View Toggle)**:
  - **Priority view (default):** `Pinned` → **Needs you** (`blocked` & `error`, with OSC 7501 `permission` / `question` / `auth` badges) → **Done** (unseen finished turns waiting for review; already-viewed turns automatically settle into `Idle` just like Herdr App) → **Working** (with live OSC 7501 `msg` and `0–100%` progress bars) → **Idle**, sorted within each tier by most recent state transition.
  - **Spaces view:** One-click header switch to group agents by Herdr `Space` (with clickable space headers and remote host tags).
  - **Nested Sub-Agent Trees (`├─` / `└─`):** Child sub-agents nest cleanly under their parent with collapsible counts and automatic parent urgency promotion. Clicking a pane sub-agent focuses it; clicking a headless sub-agent opens `terminal.peek` over your active tab.
- **Inline Terminal Triage (`hc read` + `hc send` + `hc interrupt`)**:
  - Click the terminal button (or right-click any agent row) to expand an inline live terminal tail (`hc read`), send a quick reply or answer a blocked dialog (`hc send --force`), interrupt the current turn (`hc interrupt`), toggle `Pin` (synced across Herdr App via `herdr.pinned`), `Peek`, or `Kill` (with two-click safety confirmation).
- **Quick Agent Launcher (`+`)**:
  - Start a **New space**, **New tab**, or **Background `hc` job** on any connected machine (`local` or remote `hc` hosts), picking from your detected coding agents (`Claude Code`, `Antigravity`, `Codex`, `Hermes`, `Shell`) with folder and initial prompt.
- **Headless Background & Finished Drawers**:
  - Dedicated collapsible drawers for headless `hc run --bg` jobs (with one-click **Open pane** via `terminal.keep`) and recent finished/failed `hc` runs (`exit_code` highlighting + one-click `hc rm` cleanup).
- **Focus-Aware Clickable Desktop Alerts**:
  - Emits native `dms notify` alerts with **Open** and **Peek** actions directly from `hc events` transitions — **only while `herdr-app` is unfocused**, routing clicks to the exact terminal address (`machine/tN`) with zero text heuristics.
- **Control Center Integration**:
  - Exposes a live Control Center tile and expandable priority list (`ccDetailContent`) alongside the DankBar widget.

---

## 📦 Requirements

- **Dux Modular Shell (DMS)** `>= 2.0.0`
- **`herdr-core` (`hc`)** `>= 0.1.19` in `PATH` (or `~/.local/bin/hc`)
- **`herdr-app`** (Herdr Desktop App) for window/space/pane focus and peek overlays (`hc` monitoring and inline `read`/`send`/`interrupt` also work while the `herdr-app` window is closed!)
- **`python3`** (standard library only)
- Optional compositor window focus: **Niri**, **Hyprland**, or **Sway**

---

## 🚀 Installation

### From the Dux Plugin Registry

Install **Dux Herdr Fleet** (`duxHerdrFleet`) from **DMS Settings → Plugins**, or via CLI:

```bash
dms plugins install duxHerdrFleet
```

### Manual Installation

```bash
git clone https://github.com/arqueon/dux-herdr-fleet.git ~/.config/dms/plugins/duxHerdrFleet
dms ipc call plugin-scan scan
dms ipc call plugins enable duxHerdrFleet
```

To reload after updating:

```bash
dms ipc call plugin-scan reload duxHerdrFleet
```

---

## ⌨️ Mouse & IPC Controls

- **Left-click bar pill:** Toggle the fleet popout
- **Middle-click bar pill:** Open or focus the `herdr-app` window
- **Right-click bar pill:** Force immediate fleet refresh
- **Left-click agent row:** Jump directly to that agent's space, tab, and pane in `herdr-app`
- **Right-click agent row (or click terminal icon):** Expand inline terminal preview & quick reply drawer

### IPC Commands (for compositor keybinds)

```bash
dms ipc call duxHerdrFleet toggle        # Toggle popout (e.g. Mod+Alt+H)
dms ipc call duxHerdrFleet open          # Open popout
dms ipc call duxHerdrFleet close         # Close popout
dms ipc call duxHerdrFleet focusUrgent   # Jump straight to the top blocked / unseen done agent
dms ipc call duxHerdrFleet refresh       # Refresh snapshot immediately
dms ipc call duxHerdrFleet status        # Print JSON fleet counts
```

---

## 🙏 Credits & License

Originally inspired by [`Mor-dev/herdr-agent-monitor`](https://github.com/Mor-dev/herdr-agent-monitor); redesigned in **v2.0** exclusively around `herdr-core` (`hc`) and Herdr Desktop App. Herdr ram icon adapted from [`herdrdev/herdr`](https://github.com/herdrdev/herdr) (Apache-2.0).

Released under the [MIT License](LICENSE).

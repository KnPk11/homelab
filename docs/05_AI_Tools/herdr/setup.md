# Herdr Core (`hc`) Setup & Administration Guide

> [!NOTE]
> #Herdr #HerdrCore #AI #AgenticAi #CLI #Terminal #Multiplexer #Rust

## 1. Description

**Herdr Core** (`herdr-core` / `hc`) is the lightweight background terminal runtime that powers persistent AI coding agent sessions on `ai-tools`. Sessions created from the native Windows Herdr desktop app over SSH live inside `herdr-core` on the host, so they survive SSH disconnects, network drops, and client restarts.

From any other computer or phone (e.g. Android via Termius), SSH into the host and use the `hc` CLI to list, inspect, attach to, and clean up those exact same terminals—no native app is required on the secondary device.

## 2. Architecture & Key Capabilities

* **Persistent Daemon (`herdr-core`):** Keeps live terminals, shells, and AI agent processes running in the background after clients detach or disconnect.
* **Cross-Device Attach (`hc`):** Any SSH client can attach to the same live terminals created by the Windows Herdr app (`hc` picker or `hc attach <id>`).
* **Agent State Awareness:** Tracks terminal and agent states (`running`, `working`, `idle`) and supports multi-agent orchestration via Unix socket (`hc run`, `hc send`, `hc wait`, `hc read`).
* **Single-Terminal Mobile Ergonomics:** Attaching to one terminal at a time over SSH works cleanly on narrow portrait smartphone screens without cramped split grids.

## 3. Commands Reference

| Operation | Command | Description |
| :--- | :--- | :--- |
| **Interactive Attach** | `hc` | Pick a live terminal and attach |
| **List Live Terminals** | `hc ls` | Show currently running terminals (`--table` forces table layout) |
| **List All (incl. Finished)** | `hc ls --all` | Show live terminals alongside finished history records |
| **Inspect Terminal** | `hc get <id>` | Display command, working directory, PID, and labels for a terminal |
| **Attach Directly** | `hc attach <id>` | Attach to a specific terminal (press `Ctrl+\` to detach) |
| **Observe Read-Only** | `hc attach --observe <id>` | Watch a terminal without sending input or resizing it |
| **Read Output** | `hc read <id> --lines 200` | Print screen content plus scrollback lines without attaching |
| **Run Background Task** | `hc run --bg <cmd>` | Launch a command or agent in a new persistent terminal |
| **Stop Live Terminal** | `hc kill <id>` | Terminate a running terminal's program |
| **Remove Finished Record** | `hc rm <id>` | Delete a finished terminal entry from `hc ls --all` |
| **Server Status** | `hc server status` | Check whether `herdr-core` is running |
| **Stop Server** | `hc server stop` | Park kept terminals and stop `herdr-core` |
| **Update Runtime** | `hc update` | Update `herdr-core` to the latest release |

## 4. Resuming, Detaching & Tidying Up

1. **Check Active Terminals**

   ```bash
   # List only live terminals
   hc ls --table

   # Include finished history entries (e.g. shells closed with signal 1)
   hc ls --all --table
   ```

2. **Attach & Detach**

   ```bash
   hc attach t17
   ```

   Press `Ctrl+\` to detach without stopping the running agent or shell.

3. **Clean Up Old Records**

   Finished terminals (for example `signal 1` / SIGHUP after a closed shell) are not running processes—they are retained history entries. Remove finished entries with `hc rm <id>`, or stop an unwanted live terminal with `hc kill <id>`.

   ```bash
   hc rm t1
   hc kill t16
   ```

4. **Capture Terminal Output**

   ```bash
   hc read t17 --lines 500 > ~/agent-session.log
   ```

## 5. Mobile Access via Termius (Phone / Tablet)

`hc` works cleanly over SSH from mobile terminal apps such as **Termius**:

1. **SSH Connection:** Connect to the host (`ai-tools`, `lab-vm`, etc.) via Termius as normal.
2. **Attach:** Run `hc` to pick a live terminal interactively, or run `hc ls` followed by `hc attach <id>`.
3. **Detach:** Press `Ctrl+\` when finished so the session remains alive on the host.
4. **Font Setup:** In Termius (**Settings → Terminal → Font**), select a Nerd Font (e.g. *Fira Code* or *JetBrains Mono*) so status symbols render cleanly.

## 6. Installation & Runtime Paths

`herdr-core` (and its `hc` symlink) is deployed automatically when connecting with the native Windows Herdr app over SSH, or can be updated in place with `hc update`.

* **Binaries:** `~/.local/bin/herdr-core` and symlink `~/.local/bin/hc`
* **Socket:** `/run/user/0/herdr-core/default.sock` (for `root`; `/run/user/<uid>/herdr-core/default.sock` otherwise)
* **State Directory:** `~/.local/state/herdr-core/default`

> [!NOTE]
> **Legacy Standalone `herdr` CLI**
>
> The older standalone `/usr/local/bin/herdr` TUI binary used a separate daemon and socket (`~/.config/herdr/herdr.sock`) that did not share sessions with `herdr-core`. It has been removed from `ai-tools` in favour of `hc` / `herdr-core`.

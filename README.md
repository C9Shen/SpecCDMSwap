# Spec & CDM Swapper (`SpecCDMSwap`)

A lightweight World of Warcraft addon for **WoW Forever** (Interface `16001`) that adds quick-swap buttons for your **Primary** and **Secondary** talent specializations and automatically switches your **Cooldown Manager (CDM)** layout profile to match.

## Features

- **One-Click Spec Swapping**: Floating bar with **Primary** and **Secondary** spec buttons (plus an optional config gear button) that highlights your active spec.
- **Automatic CDM Profile Switching**: Assign a specific Cooldown Manager layout to your Primary and Secondary specs. Optionally applies the matching CDM layout even when you swap specs outside the addon (e.g., via the talent UI or macros).
- **Reload UI Prompt**: Optional confirmation popup when a CDM profile switch occurs so you can reload your UI before entering combat.
- **Customizable Bar & Labels**:
  - Rename the Primary and Secondary button labels (e.g., `Holy` / `Ret`).
  - Switch between horizontal (side-by-side) and vertical (stacked) button layouts.
  - Adjust bar scale, lock/unlock dragging, or hide the config button.
  - Choose between mouse-anchored or game-default tooltips.
- **Per-Character Settings**: Saved per character via `SpecCDMSwapDB`.

## Installation

1. Download or clone this repository.
2. Copy the `SpecCDMSwap` folder into your World of Warcraft `Interface\AddOns\` directory so the path looks like:
   ```text
   Interface\AddOns\SpecCDMSwap\SpecCDMSwap.toc
   Interface\AddOns\SpecCDMSwap\SpecCDMSwap.lua
   ```
3. Restart the game or run `/reload` if already logged in.

## Slash Commands

Use `/scs` or `/speccdm`:

| Command | Action |
| :--- | :--- |
| `/scs` | Open the options panel |
| `/scs 1` or `/scs primary` | Swap to Primary spec |
| `/scs 2` or `/scs secondary` | Swap to Secondary spec |
| `/scs name1 <label>` | Set the Primary button label (blank resets to `Primary`) |
| `/scs name2 <label>` | Set the Secondary button label (blank resets to `Secondary`) |
| `/scs lock` | Toggle locking the bar position |
| `/scs show` / `/scs hide` | Show or hide the bar |
| `/scs reset` | Reset the bar position to default |
| `/scs cdm` | Toggle the Blizzard Cooldown Viewer settings window |

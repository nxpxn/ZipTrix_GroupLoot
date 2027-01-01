# ZipTrix GroupLoot (Warcraft Forever)

> **Test Build (`v0.1.0-beta.1`):** Early public test build for **Warcraft Forever (1.60.1 / Interface `16001`)**. Expect rapid iteration as features are tested in dungeons and raids.

## Overview
**ZipTrix_GroupLoot** is a World of Warcraft addon designed specifically for **Warcraft Forever (1.60.1 / Interface `16001`)**, inspired by **GargulAutoRoll**. It automates Blizzard Group Loot popups and Gargul raid chat roll calls using class-safe custom profiles, live **GearQuestForever** spec wishlists, collapsible dungeon/raid sections, dungeon search filtering, and native multi-skinner support.

---

## Installation Instructions

### Option 1: Easy Install (For Regular Users)
1. Click the **Code** button (green button near the top right of this page) and select **Download ZIP**.
2. Extract the downloaded ZIP file.
3. Rename the extracted folder from `ZipTrix_GroupLoot-main` to **`ZipTrix_GroupLoot`**.
4. Move this folder into your Warcraft Forever AddOns directory:
   `...\World of Warcraft\_forever_\Interface\AddOns\`
5. Launch Warcraft Forever, ensure **`ZipTrix_GroupLoot`** is enabled, and type `/auto` (or `/zip`) to open.

### Option 2: Clone (For Advanced Users)
Open your terminal or command prompt inside your AddOns folder (`...\World of Warcraft\_forever_\Interface\AddOns\`) and run:
```bash
git clone https://github.com/nxpxn/ZipTrix_GroupLoot.git
```

---

## Key Features
- **Dual Auto-Roll Engines:**
  - **Blizzard Group Loot (`START_LOOT_ROLL`):** Automatically rolls **Need**, **Greed**, or **Pass** on items matching your active profile.
  - **Gargul Raid Chat (`CHAT_MSG_RAID*`):** Automatically executes `/roll 1-100` (MS) or `/roll 1-99` (OS) on Gargul roll calls, with duplicate-call debouncing and auto-switch to **PASS** once won.
- **Group Loot QoL Toggles:**
  - **Auto-Greed (Unlisted):** Optional toggle to automatically roll **Greed** on Group Loot popups for items not listed in your active profile (profile rules always take priority).
  - **Auto-Confirm BoP:** Optional toggle to automatically accept *"this item will bind to you..."* confirmation dialogs for both Group Loot rolls and BoP looting.
- **Collapsible Sections & Dungeon Search:**
  - Click any raid, dungeon, or `Custom / Other` section header (with right-aligned **`-`** / **`+`** icons and item counts) to collapse or expand sections; collapsed states persist per character.
  - Filter by item name, dungeon/raid name (e.g., type `spire` for **Blackrock Spire**, `custom` for **Custom / Other**, or abbreviations like `mc`, `bwl`, `ubrs`, `strat`), Item ID, Shift-click, or Drag & Drop.
- **Class-Safe Profiles & GearQuestForever Wishlists:**
  - Shared profile library (`ZipTrixGroupLootGlobalDB`) with per-character active profile selection, class-safety roll guards, and shareable `ZTGL1` Import/Export strings.
  - Import any of the **33 Warcraft Forever Class/Spec wishlists** from live **GearQuestForever** (or packaged presets) with a one-click **`Update`** button that preserves your `PASS` rules.
- **Floating LootLedger & Persistent 90-Day Log (`Modules/LootLedger.lua`):**
  - Draggable, scrollable floating roll tracker for Blizzard Group Loot and Gargul Raid Chat rolls, highlighting winners (`<<`) with class-colored player names, clickable item rows, theme-matched hairline dividers, header lock icon, borderless option-bar footer controls, and `/reload` history persistence.
  - Dedicated **`Log`** window (`/auto log`) storing up to **90 days / 500 entries** of Dungeon & Open World Group Loot history with live search (item/winner/dungeon), timestamps, pagination, and zero interference with Gargul.
  - Configurable **Winners Only** filter, **Show Passes** toggle, **Auto-Hide When Idle (45s)**, **Quiet Auto-Roll Chat** mode, main-window **`Ledger`** button, and `/auto ledger test` preview.
- **Universal Skinning Support:**
  - Automatically adapts to **EllesmereUI**, **ElvUI**, **DarkMode**, or **Blizzard Default** (selectable in Options or via `/auto skin`), plus a public `ZipTrixGroupLoot.SkinAPI` hook.

---

## Slash Commands

Aliases: `/auto`, `/zta`, `/al`, `/za`, `/zip`, `/ztgl`

| Command | Action |
|---|---|
| `/auto` | Show / hide the main window |
| `/auto enable` \| `disable` | Toggle master auto-rolling |
| `/auto grouploot` \| `gargul` | Toggle Blizzard Group Loot or Gargul Chat mode |
| `/auto autogreed` \| `bop` | Toggle Auto-Greed (unlisted items) or Auto-Confirm BoP popups |
| `/auto ms` \| `os` \| `pass [link\|ID]` | Add or update an item rule |
| `/auto remove [link\|ID]` | Remove an item rule from the active profile |
| `/auto rules` | Print sorted active profile rules in chat |
| `/auto profile [name]` | Open Profile Manager or switch directly to a profile |
| `/auto presets` (or `/auto gq`) | Browse & import GearQuestForever Class/Spec wishlists |
| `/auto update` \| `update all` | Sync linked profile(s) with live GearQuestForever |
| `/auto import` \| `export` | Open the Import / Export dialog |
| `/auto skin <auto\|darkmode\|ellesmere\|elvui\|blizzard>` | Choose skinning provider |
| `/auto minimap` | Toggle minimap icon |
| `/auto ledger [log\|winners\|pass\|lock\|clear\|autohide\|quiet\|test]` | Open or configure the Floating LootLedger window |
| `/auto log` | Open the persistent 90-day GroupLoot Log viewer |
| `/auto options` | Open AddOn Settings panel |
| `/auto test` | Print database, mode, and skinning diagnostics |

---

## Configuration
Access settings from the main window's **Options** button, `/auto options`, or **Options → AddOns → ZipTrix GroupLoot** to configure roll modes, Auto-Greed, Auto-Confirm BoP, Auto-Pass on win, Class Safety guards, Auto-Import DB mode, and interface skinning.

See [UPDATES.md](UPDATES.md) for test build notes, current status, and planned updates.

# ZipTrix_GroupLoot Updates & Roadmap

This document tracks test build releases, current Warcraft Forever (`1.60.1` / `16001`) status, and planned future updates for **ZipTrix_GroupLoot**.

---

## Current Build Status — `v0.1.0-beta.1` (Test Build)

**Release Date:** 2026-12-28
**Target Client:** Warcraft Forever (`1.60.1` / Interface `16001`)

### What's Included in `v0.1.0-beta.1`
- **Dual Auto-Roll Engine (`Modules/RollEngine.lua`):**
  - Automated Blizzard Group Loot (`START_LOOT_ROLL`) rolling for `MS/Need`, `OS/Greed`, and `PASS` rules with configurable roll delay and Class Safety guards.
  - Automated Gargul Raid Chat (`CHAT_MSG_RAID*`) `/roll 1-100` (MS) and `/roll 1-99` (OS) responses with duplicate-call debouncing and automatic switch to `PASS` upon winning/looting an item.
  - **Auto-Greed (Unlisted):** Optional Group Loot fallback that automatically Greeds unlisted items while honoring all explicit profile rules.
  - **Auto-Confirm BoP:** Automatically accepts *"this item will bind to you..."* popups for both `CONFIRM_LOOT_ROLL` (auto & manual Group Loot rolls) and `LOOT_BIND_CONFIRM` (direct BoP looting).
- **Main UI & Navigation (`Modules/Interface.lua`, `Modules/Search.lua`):**
  - Collapsible and expandable dungeon, raid, and `Custom / Other` section headers with right-aligned **`-`** / **`+`** icons, item counts, scroll preservation, and per-character saved collapse state.
  - Dungeon/raid/section search filtering (e.g., `spire` → *Blackrock Spire*, `custom` → *Custom / Other*, plus common aliases like `mc`, `bwl`, `ubrs`, `lbrs`, `brd`, `strat`, `scholo`, `dm`) alongside item name, Item ID, Shift-click, and Drag & Drop support.
  - Live owned-item badges (Equipped, Bags, Bank, and raid token rewards).
- **Profiles, Wishlists & Data (`Core/Database.lua`, `Core/Presets.lua`, `Data/Importers.lua`, `Modules/GearQuestSync.lua`):**
  - Shared profile library (`ZipTrixGroupLootGlobalDB`) with per-character active profiles, class tags, and `ZTGL1` Import/Export serializer.
  - Auto-import indexing from **ForeverDungeonJournal**, built-in Classic Raids, **AtlasLoot**, and **Gargul_ItemData**, plus a lightweight **Manual-Only** mode.
  - 33 Warcraft Forever Class/Spec wishlists with live **GearQuestForever** import & one-click `Update` sync.
- **Universal Skinning (`Modules/Skinning.lua`):**
  - Native support for **EllesmereUI**, **ElvUI**, **DarkMode**, **Blizzard Default**, and third-party skinners via `ZipTrixGroupLoot.SkinAPI`.

---

## Testing Focus (`v0.1.x` Beta)
- [ ] Verify **Auto-Greed (Unlisted)** and **Auto-Confirm BoP** across 5-man dungeons and raids (including simultaneous multi-drop boss loot rolls).
- [ ] Verify `LOOT_BIND_CONFIRM` handling across solo looting, Group Loot, and chest/container BoP drops.
- [ ] Confirm collapsible section layout & dungeon search responsiveness on large 100+ item GearQuestForever profiles.
- [ ] Validate skinning alignment across **EllesmereUI**, **DarkMode**, **ElvUI**, and **Blizzard Default**.

---

## Planned Updates

### Short Term (`v0.2.x`)
- [ ] **Collapse All / Expand All Controls:** Quick button or header shift-click to collapse or expand every dungeon/raid section at once.
- [ ] **Auto-Greed Quality Filter:** Optional quality cap for Auto-Greed Unlisted (e.g., Uncommon/Rare only vs. including Epics) and optional **Auto-Pass Unlisted** alternative.
- [ ] **Configurable Roll Delay Slider:** Expose `rollDelay` directly in the Options panel.
- [ ] **Boss Name Filtering:** Allow searching by boss name (e.g., `ragnaros`, `rend`) in addition to dungeon and item names.

### Road to `v1.0.0`
- [ ] **Per-Section Bulk Actions:** Quickly set all items in a specific dungeon/raid section to `MS`, `OS`, or `PASS`.
- [ ] **Roll History Log:** Compact session log of recent automated Need/Greed/Pass actions for easy raid verification.
- [ ] **Warcraft Forever Content Sync:** Keep built-in priority order, boss shorteners, and token reward mappings updated alongside new Forever raids and dungeons.

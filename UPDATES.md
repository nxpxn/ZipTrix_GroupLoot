# ZipTrix_GroupLoot Updates & Roadmap

This document tracks test build releases, current Warcraft Forever (`1.60.1` / `16001`) status, and planned future updates for **ZipTrix_GroupLoot**.

---

## Current Build Status — `v0.1.0-beta.1` (Test Build)

**Last Updated:** 2027-01-01
**Target Client:** Warcraft Forever (`1.60.1` / Interface `16001`)

### Latest Additions (2026-12-31 – 2027-01-01)
- **LootLedger Skinning, 3-Band Layout & Visual Polish (`Modules/LootLedger.lua`, `Modules/Skinning.lua`, `Modules/Dialogs.lua`, `Assets/lock-locked.tga`, `Assets/lock-unlocked.tga`):**
  - Integrated **LootLedger** into the addon's Universal Skinning Hub (`EllesmereUI > ElvUI > DarkMode > Blizzard Default`), including live accent updates via `EllesmereUI` `S.OnLooksChanged` and slim 4px house scrollbar styling for legacy `UIPanelScrollBarTemplate` sliders under EllesmereUI.
  - Upgraded LootLedger from `ScrollingMessageFrame` to a real `UIPanelScrollFrameTemplate` with pooled clickable item rows (`S.SquareIcon`), native tooltips/Shift-click linking, and real texture hairline dividers matched to each active skin (accent hairline for EllesmereUI, border color for ElvUI, muted grey for DarkMode, `Options_HorizontalDivider` atlas for Blizzard Default).
  - Adopted EllesmereUI's non-overlapping 3-band layout (`25px` header bar → dedicated scroll body → `28px` footer bar via `S.Shell` `bottomBar`), eliminating all button/close/scrollbar overlaps across all four skins.
  - Styled header with a single-color yellow **`LootLedger`** title and a dedicated **Lock / Unlock icon** to the left of the Close (`X`) button (white unlocked padlock when unlocked, yellow locked padlock when locked; removed `[Locked]` title text).
  - Replaced boxed footer buttons with borderless, transparent EllesmereUI option-bar style text buttons (**`Win`**, **`Pass`**, **`Log`**, **`Clr`**) — white when available, yellow with a 2px underline when active, and muted grey when filtered out.
- **Persistent 90-Day GroupLoot Log (`Core/Database.lua`, `Modules/LootLedger.lua`, `Modules/Commands.lua`):**
  - Added a **`Log`** button (left of **`Clr`**) and `/auto log` / `/auto ledger log` commands opening a lazily-built, paginated (25 items/page), searchable **LootLedger Log** window.
  - Persists Dungeon & Open World Blizzard Group Loot rolls in `ZipTrixGroupLootDB.ledgerLog` (completely separate from live session `Clr` and without interfering with Gargul raid rolling), using compact storage with automatic 90-day / 500-entry pruning for minimal RAM usage.
  - Includes timestamp + dungeon/zone tags, item/winner/zone live search, `Win` / `Pass` filters, pagination (`< Prev` / `Next >`), and a confirmation-protected `Clr Log` action.
- **Warcraft Forever Loot Parser Fix (`Modules/LootLedger.lua`):**
  - Fixed numeric `|HlootHistory:%d|h[Loot]|h` IDs (e.g., `11157344` / `383427330`) being misparsed as winner names or roll values by stripping `|HlootHistory:...` wrappers from both compiled GlobalStrings and incoming `CHAT_MSG_LOOT` lines, extracting player names and rolls semantically, and sanitizing legacy corrupted entries on login.

### Previous Additions (2026-12-29 – 2026-12-30)
- **Floating LootLedger (`Modules/LootLedger.lua`, `Modules/Interface.lua`, `Modules/Dialogs.lua`, `Modules/Commands.lua`, `Modules/RollEngine.lua`, `Core/Database.lua`):**
  - Added a draggable, resizable, scrollable floating **LootLedger** window tracking both Blizzard Group Loot rolls (`Need`, `Greed`, `Disenchant`, `Pass`, and winners marked with `<<`) and Gargul Raid Chat rolls (`/roll 1-100` MS, `/roll 1-99` OS, and Awards) with class-colored player names.
  - Persists recent roll history across `/reload` in `ZipTrixGroupLootDB.ledger.history`.
  - Added a **`Ledger`** toggle button in the main window header plus dedicated LootLedger settings in the Options panel: **Enable Floating LootLedger**, **Winners Only Filter**, **Show Pass Rolls**, **Auto-Hide Floating Window When Idle (45s)**, **Silence Auto-Roll Chat Lines When LootLedger Is Active**, **Toggle LootLedger**, and **Test Ledger** preview.
  - Added `/auto ledger [winners|pass|lock|clear|autohide|quiet|test]` slash commands.
  - Integrated `ShouldSilenceAutoRollChat()` into `Modules/RollEngine.lua` so automated Group Loot and Gargul roll chat prints can stay quiet while LootLedger is active.

### Core Features in `v0.1.0-beta.1`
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
- [x] **Roll History Log (Floating LootLedger):** Scrollable session log of Group Loot & Gargul rolls and winners with `/reload` persistence, filters, and idle auto-hide.
- [ ] **Per-Section Bulk Actions:** Quickly set all items in a specific dungeon/raid section to `MS`, `OS`, or `PASS`.
- [ ] **Warcraft Forever Content Sync:** Keep built-in priority order, boss shorteners, and token reward mappings updated alongside new Forever raids and dungeons.

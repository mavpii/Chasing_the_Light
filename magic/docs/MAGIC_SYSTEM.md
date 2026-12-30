# Magic System — Reference

> Covers the catalogue as it stands: descriptions in TDG's style with help links,
> the leveled-attack macro, Bend Nature's rework, and the Empathy / Purge / Firefly
> spells. Enthrall, Bend Air and Flash were removed and are documented nowhere but
> here.

---

## Architecture

**Integrating it is one line.** An add-on's `_main.cfg` includes
`{./magic/_init.cfg}` at top level and is done: which context loads the engine,
which ships the test scenarios, and the `[modification]` definition all live
inside the system. Nothing under `magic/` refers to anything outside `magic/`.

```
magic/_init.cfg                     dispatcher — decides what loads where
  ├─ #ifdef Chasing_the_Light  → {./_load.cfg}
  ├─ #ifdef MULTIPLAYER        → {./_load.cfg} + scenarios/96,97,98
  ├─ #ifdef CTL_MAGIC_MOD      → {./_load.cfg} (if nothing else did) + mod/mod.cfg
  └─ [modification] ctl_magic_system + its [options]

magic/_load.cfg                     the engine itself
  ├─ [binary_path] .../magic            (art + sounds)
  ├─ [lua] require 'core/mouse.lua'     shared mouse-handler registry
  ├─ {./core/conditionals.cfg}          FILTER / IS_ALLY / THEN / NOT …
  ├─ {./core/animations.cfg}            ANIMATE_UNIT / FRAME / OVERLAY_FRAME …
  ├─ {./core/utils.cfg}                 EFFECT / SOUND / DELAY / REMOVE_OBJECT …
  ├─ {./core/macros.cfg}                WML macros for scenarios
  ├─ {./spells/TRSS.cfg}                the three click-to-target macros (adjacent / ranged / rose)
  ├─ {./spells/spells.cfg}              every spell's events + the global event blocks
  ├─ [+units] {./units}                 unit types the spells need
  ├─ [lua] require 'core/core.lua'
  │        ├─ require 'state.lua'      (Layer 1: WML ↔ Lua)
  │        ├─ require 'ops.lua'        (Layer 2: pure functions)
  │        ├─ require 'targeting.lua'  (click-to-target casting, spell event hooks)
  │        ├─ require 'dialog.lua'     (Layer 3: UI)
  │        └─ require 'catalogue.lua'  (lookup and costs, reads table.lua)
  ├─ [lua] require 'spells/effects.lua'
  │        └─ require 'sacrifice.lua'  (Soulbound, wraps [harm_unit])
  └─ #define MAGIC_SYSTEM__GLOBAL_EVENTS
```

The campaign keeps one line of its own — `{MAGIC_SYSTEM__GLOBAL_EVENTS}` inside
its `[campaign]` block — because only that tag can add events to a campaign's
scenarios. Everything else is the include above.

The three macro files under `core/` used to live in the campaign's `utils/`.
They were **moved**, not copied, so there is exactly one definition of each: the
campaign gets them from this include, which runs before anything else in
`_main.cfg`.

**state.lua** — only file that touches WML variables. `CasterState.load(id)` reads all variables into a plain Lua table; `CasterState.save(data)` writes it back. `get` / `set` touch a single field. Every field is one line of the `FIELDS` table: its variable suffix and its kind (`TEXT`, `LIST`, `FLAG`, `DISABLED`, `number`, `TURNS`). This is the sync boundary: WML variables auto-sync between multiplayer clients, Lua tables do not.

**ops.lua** — pure functions operating on the Lua data table returned by `load`. No WML reads or writes, no unit lookups. Every function mutates the table in place; the caller saves it when done.

**dialog.lua** — builds the WML dialog structure, wires interactivity in a preshow callback, and orchestrates `evaluate_single` / `invoke_command` for multiplayer safety.

**targeting.lua** — `[target_spell]`: marks the hexes a spell may be cast on, waits for the click, then fires the spell or refunds it. It also fires every spell event started from Lua, with the `_pre` / `_post` hooks.

**catalogue.lua** — the only reader of `table.lua`. Finds a spell or a subskill by id and holds everything about costs: `lacking` (what the caster is short of), `pay`, `give_back`. The dialog, the AI, the command casts and the refunds all go through it, so a price is written in one place.

**effects.lua** — Lua shared by the spell events in `spells.cfg`: `strike` (one blow at many targets, with deaths and kill XP), `scorch` (Braziers), `fall_if_stranded`, `seal` and the timed effects.

**core.lua** — thin entry point. Defines all `wml_actions` and synced commands, the double-click handler, and `open_for_unit`.

---

## Multiplayer model

| What | Where runs | Sync mechanism |
|---|---|---|
| GUI (dialog) | Local client only | `wesnoth.sync.evaluate_single` |
| Costs (XP/HP/Gold/ATK) | All clients | `wesnoth.sync.invoke_command("spellcasting_cost", { id, spell_id })`, the price is read from the catalogue on every client |
| Casts-per-turn counter | All clients | The same command counts the cast, a free one too |
| Click on a target hex | All clients | `wesnoth.sync.invoke_command("on_click_spell_event", { x, y })`, sent only by the client that owns the caster's side |
| Spell selection picker | Local client only | `gui.show_dialog` inside `evaluate_single`; choice via shared Lua table |
| Commit selection + re-apply abilities | All clients | `wesnoth.sync.invoke_command("magic_commit", {id, equipped, wait})` |
| Cast a chosen spell | All clients | `do_command{ custom_command=magic_set_caster; fire_event=<spell id> }` after `evaluate_single` |
| All other caster state | All clients | WML variables (auto-synced) |

**Committing a selection.** The selection/picker dialog only *collects* the player's choice into
a shared Lua table (`choice`); it does **not** write any game state. On Confirm, the button
handler calls `wesnoth.sync.invoke_command("magic_commit", { id = caster.id, equipped = ..., wait = ... })`
from **inside** the button click — this is the one place in `gui.show_dialog` it's safe to call
`invoke_command`, since the dialog is always opened from an unsynced context (right-click menu,
double-click, or RESELECT deferred to a mouse move). `magic_commit` runs on every client: it sets
`current_caster`, takes `equipped`/`wait` as **command parameters**, not WML variables, passes the
list to `CasterOps.select`, fires `refresh_skills`, then `magic_sync_flush` ([disallow_undo]) so the
change reaches other clients immediately instead of waiting on the undo stack.

An **empty** spell list is ignored, so a glitch upstream can never wipe a caster's
groups/equipped.

**Why parameters, not a WML variable hand-off.** An earlier design tried
a `do_command` with `[set_variable] current_caster=<id>` and a `[fire_event]`, reading
`current_caster`/`equipped` back from WML variables inside the fired event.
This silently delivered an **empty** equipped list: `[set_variable]` is not in `[do_command]`'s
`allowed_tags` (engine-side: `src/game_events/action_wml.cpp`, the `do_command` WML handler only
honors `attack`, `move`, `recruit`, `recall`, `disband`, `fire_event`, `custom_command` — anything
else is logged as `"unsupported tag"` and dropped). The variable write never happened, so the
fired event read stale/empty data. Passing the data as **custom_command parameters** (what
`wesnoth.sync.invoke_command` does under the hood — see `intf_invoke_synced_command` in
`game_lua_kernel.cpp`) sidesteps this entirely, since `custom_command` *is* an allowed tag.
The cast path (`dialog.lua`'s cast-mode button handler) hit the exact same trap for
`current_caster` specifically — fixed the same way, by wrapping the `magic_set_caster` call as a
`[custom_command]` child alongside `[fire_event]` instead of a bare `[set_variable]`.

**Rule:** never write game-affecting state inside `evaluate_single` without going through
`invoke_command`. WML variable writes inside `evaluate_single` are local-only. And never put a
bare `[set_variable]` inside `[do_command]` — it is not an allowed tag and is silently dropped;
use `[custom_command]` (or `invoke_command`) to carry data into a synced action instead.

---

## Caster state fields

All stored as WML variables under the prefix `caster_<unit_id>.*`.

| Field | WML variable suffix | Type | Notes |
|---|---|---|---|
| `id` | *(key)* | string | Unit ID |
| `title_select` | `.u_title_select` | string | Dialog title in selection mode |
| `title_cast` | `.u_title_cast` | string | Dialog title in cast mode |
| `description` | `.u_description` | string | Shown in dialog header |
| `unlocked` | `.spell_unlocked` | comma-list | Spells the caster can equip |
| `equipped` | `.spell_equipped` | comma-list | Currently active spells (one per group) |
| `groups[i]` | `.spell_group_1` … `.spell_group_10` | comma-list | Spell pool per slot |
| `spellcasting_disabled` | `.utils_spellcasting_allowed` | `"disabled"` / nil | Hides right-click menu |
| `advancement_disabled` | `.utils_advancement_allowed` | `"disabled"` / nil | Hides advance button |
| `targeting` | `.targeting` | `true` / nil | Set while a target hex is being chosen: no menu, no dialog |
| `groups_backup[i]` | `.spell_group_backup_1` … | comma-list | The original pools, kept while a free mode replaces them |
| `wait_to_select` | `.wait_to_select_spells` | `true` / nil | Forces selection mode on next open |
| `reselect_free` | `.reselect_free` | `true` / nil | Upgrade: shows "Change Spells" button |
| `max_casts` | `.max_casts` | number (≥1) | Upgrade: casts allowed per turn |
| `casts_this_turn` | `.casts_this_turn` | number | Counter reset each turn start |
| `spell_last_cast` | `.spell_last_cast` | `id:turn` list | The AI's memory of recent casts, keeps it from repeating one spell |
| `free_assign` | `.free_assign` | `true` / nil | Upgrade: pick any spell into any slot |
| `free_unlocked` | `.free_unlocked` | `true` / nil | Upgrade: free-pick — same UI as free_assign, restricted to unlocked spells |
| `free_slots` | `.free_slots` | number / nil | Explicit free-assign slot count; nil = derive from groups |
| `free_casting` | `.free_casting` | `true` / nil | Spells cost nothing (dialog, AI, command casts) |
| `levels_normally` | `.levels_normally` | `true` / nil | Caster advances like a normal unit |
| `unlock_subskills` | `.unlock_subskills` | `true` / nil | Equipping a multi-skill unlocks all of its subskills at once |

The `caster_registry` WML variable holds a comma-list of all registered unit IDs. It lets `caster_set_menu` iterate only active casters instead of scanning the full unit list.

---

## WML tags (wml_actions)

### `[assign_caster]`
Registers a unit as a caster and builds its initial state.

```cfg
[assign_caster]
    [filter]
        id=Haralin
    [/filter]
    title_select  = "Select Haralin's Spells"
    title_cast    = "Cast Haralin's Spells"
    description   = "..."          # optional, auto-generated if omitted
    spell_group_1 = "fireball,firebolt"
    spell_group_2 = "heal,greater_heal"
    unlocked_spells = "fireball,heal"
    equipped_spells = "fireball,heal"
    spellcasting_allowed = yes      # optional, default yes
[/assign_caster]
```

### `[modify_caster]`
Updates fields on an existing caster (or calls `assign_caster` if the unit has no state yet). Only fields present in the tag are changed.

### `[remove_caster]`
Removes all WML state and the right-click menu for a unit.

### `[unlock_spell]`
Makes one or more spells available to equip. Comma-separated.

```cfg
[unlock_spell]
    [filter] id=Haralin [/filter]
    spell_id = icebolt,icewall
[/unlock_spell]
```

### `[lock_spell]`
Removes a spell from the unlocked pool and unequips it if active.

### `[equip_spell]` / `[unequip_spell]`
Directly set the equipped spell for a group slot. `equip_spell` replaces whatever was equipped in the same group.

### `[find_equipped_spell]`
Writes `true`/`false` to WML variable `equipped_spell_found`.

```cfg
[find_equipped_spell]
    [filter] id=Haralin [/filter]
    spell_id = fireball
[/find_equipped_spell]
[if]
    [variable] name=equipped_spell_found op=equals value=true [/variable]
    ...
[/if]
```

### `[find_unlocked_spell]`
Same but checks the unlocked pool (not just equipped). Also writes to `equipped_spell_found` for backwards compatibility with `spells.cfg`.

### `[caster_status]`
Enable or disable spellcasting (shows/hides the right-click menu item).

```cfg
[caster_status]
    [filter] id=Haralin [/filter]
    spellcasting_allowed = no   # or yes
[/caster_status]
```

### `[caster_advance]`
Show or hide the advancement button in the cast dialog.

```cfg
[caster_advance]
    [filter] id=Haralin [/filter]
    advancement_allowed = yes
[/caster_advance]
```

### `[caster_reselect]` *(upgrade)*
Enables the "Change Spells" button inside the cast dialog. When clicked the dialog closes and immediately reopens in selection mode. Does nothing unless `reselect_allowed=yes`.

```cfg
[caster_reselect]
    [filter] id=Haralin [/filter]
    reselect_allowed = yes   # or no to remove
[/caster_reselect]
```

### `[caster_max_casts]` *(upgrade)*
Sets how many spells the caster may cast per turn. Default is 1. When `max_casts > 1`, a "X/N casts remaining" counter appears at the bottom of the cast dialog.

```cfg
[caster_max_casts]
    [filter] id=Haralin [/filter]
    max_casts = 2
[/caster_max_casts]
```

The counter is tracked via the synced command `spellcasting_cost` and reset to 0 at `turn refresh` / `start`.

### `[caster_restore_casts]`
Gives back casts already spent this turn. With no `count`, fully restores (back to 0 spent). With `count`, restores only that many — floored at 0 spent, so it can never grant casts beyond what was actually used. For a spell that did nothing use `[caster_refund]`, which gives back the price as well. Useful in scenario scripts that script a "failed attempt" but want the caster to retry the same turn.

```cfg
[caster_restore_casts]
    [filter] id=Haralin [/filter]
    count = 1   # optional; omit for a full restore
[/caster_restore_casts]
```

### `[caster_refund]`
Takes a cast back when it turned out to do nothing (cancelled, no valid target, no
free hex): the catalogue price of `spell_id` and one cast of this turn. The price is
never written by hand, so it cannot drift away from `table.lua`.

A **free-casting** caster never paid, so it gets only the cast back. HP never rise
above the maximum. Moves are not a catalogue cost: a spell that spends them returns
them itself.

```cfg
[caster_refund]
    [filter] id=Haralin [/filter]
    spell_id = skill_swap
[/caster_refund]
```

### `[caster_free_assign]` *(upgrade)*
Enables or disables free-assign mode. When enabled, the **selection dialog** no
longer offers a fixed per-group menu; instead every slot becomes a clickable
cell. Clicking a slot's image/name opens a **picker grid** of every spell in the
catalogue. Hovering a spell shows its description and cost; clicking one closes
the picker and drops that spell into the slot. On confirm, each slot's pick is
unlocked, equipped, and turned into its own one-spell group, so cast mode and
`refresh_skills` keep working unchanged.

```cfg
[caster_free_assign]
    [filter] id=Haralin [/filter]
    free_assign_allowed = yes   # or no to remove
[/caster_free_assign]
```

Slot count equals the caster's current number of `spell_group_N` entries.

### `[caster_free_slots]` *(upgrade)*
Fixes how many slots the free-assign / free-pick picker offers, instead of
deriving the count from the caster's `spell_group_N` entries. Meant for casters
built from nothing — the magic **modification** creates casters with no spells at
all and takes the slot count from a game setting.

```cfg
[caster_free_slots]
    [filter] id=Haralin [/filter]
    slots = 4   # 0 = go back to deriving it from the caster's groups
[/caster_free_slots]
```

### `[caster_free_casting]` *(upgrade)*
Spells cost this caster nothing: XP/HP/gold/attack are neither required nor
spent. Honoured everywhere a cost is charged — the cast dialog (no "No XP" /
"No Gold" blocks), the adaptive AI, and `[cast_spell]` / `[cast_targeted_spell]`.
The costs printed on the buttons still show; they are simply not charged.

```cfg
[caster_free_casting]
    [filter] id=Haralin [/filter]
    free_casting_allowed = yes
[/caster_free_casting]
```

### `[caster_leveling]`
Casters are normally frozen one XP below their advancement threshold (XP is
spell fuel, not levels — see the `pre advance` handler in `utils.cfg`). This lets
one advance like any other unit.

```cfg
[caster_leveling]
    [filter] id=Haralin [/filter]
    leveling_allowed = yes
[/caster_leveling]
```

### `[caster_free_unlocked]` *(upgrade — free-pick)*
Enables or disables **free-pick** mode. This is the free-assign UI (one clickable
slot per group, opening a picker grid), but the picker is **restricted to the
caster's unlocked spells** instead of the full catalogue. The player can freely
place any *unlocked* spell into any slot.

```cfg
[caster_free_unlocked]
    [filter] id=Haralin [/filter]
    free_unlocked_allowed = yes   # or no to remove
[/caster_free_unlocked]
```

If both `free_assign` and `free_unlocked` are set, `free_assign` wins (full
catalogue), since it is the strict superset. Commit flows through
`magic_commit` exactly like free-assign, so cast mode and `refresh_skills` are
unchanged.

### `[refresh_skills]`
Re-fires the `refresh_skills` WML event which causes `spells.cfg` to add/remove unit abilities matching the current equipped list. Called automatically after equip/unequip changes.

```cfg
[refresh_skills]
    id=Haralin
[/refresh_skills]
```

### `[refresh_caster_animations]`
Removes and re-adds the unit ability object that carries combat animations. Call after a unit changes its sprite (polymorph, advancement).

### `[caster_set_menu]`
Rebuilds right-click menu items for all registered casters on the current side. Called automatically on turn start and after state changes.

### `[select_caster_skills]`
Opens the spell selection dialog for the matching unit(s). Forces selection mode regardless of `wait_to_select`.

### `[show_caster_skills]`
Opens the spell dialog in cast mode (or selection mode if `wait_to_select` is set).

### `[cast_spell]` *(command-driven cast)*
Casts a **normal** (self/automatic) spell from WML, without opening the dialog —
for cutscenes, AI, or scripted events. Sets `current_caster`, deducts the spell's
catalogue cost, and fires the spell's event.

```cfg
[cast_spell]
    [filter] id=Haralin [/filter]   # the caster
    spell_id = skill_shield
    free            = no   # optional: yes = no cost
    require_unlocked = no  # optional: yes = skip unless caster has it unlocked
    require_equipped = no  # optional: yes = skip unless equipped
    count_cast      = no   # optional: yes = also spend one of the per-turn casts
[/cast_spell]
```

The spell's effect must be defined as `[event name=<spell_id>]` (as in `spells.cfg`).
For a targeted spell, `[cast_spell]` would start the interactive click-to-target flow;
use `[cast_targeted_spell]` instead to target a hex directly.

### `[cast_targeted_spell]` *(command-driven targeted cast)*
Fires a targeted spell's `"<spell_id>_cast"` effect **directly on a chosen hex**,
skipping the interactive targeting. Sets `current_caster`, `unit_to_modify_x/y`
(caster) and `unit_to_cast_on_x/y` (target), then fires
`<spell_id>_cast` with its `_pre`/`_post` hooks (below).

```cfg
[cast_targeted_spell]
    [filter] id=Haralin [/filter]       # the caster
    spell_id = skill_summon_mud         # cast_event defaults to skill_summon_mud_cast
    target_x,target_y = 12,9            # OR a [target] unit filter (below)
    # [target] id=SomeEnemy [/target]
    cast_event = ...   # optional override of the fired event name
    free = no          # same optional flags as [cast_spell]
[/cast_targeted_spell]
```

Every targeted spell keeps its whole effect in the `_cast` event. A **rose** spell
(`skill_bend_*`) fires it once per hex when the player clicks, here it is fired for the
one hex you name, with `_pre` and `_post` around it.

### `[target_spell]` *(click-to-target)*
Marks the hexes `current_caster` may cast the spell on and waits for a click. The
macros of `TRSS.cfg` write it for you (see *Targeted spells* below).

```cfg
[target_spell]
    spell_id = skill_zenith
    shape    = ranged                 # adjacent | ranged | rose
    radius   = 4
    image    = misc/buff.png          # the mark on every hex that can be clicked
    side     = ally                   # ranged: ally | enemy | any
    self     = no                     # ranged: may the caster pick itself
    [filter] ... [/filter]            # ranged: extra unit filter
    # unit_type = Firefly             # adjacent: only hexes this unit can enter
[/target_spell]
```

While the choice is open the caster has no moves and no attacks, its `targeting` flag is
set and the turn cannot be ended. A click on a marked hex fires `<spell_id>_cast`, any
other click fires `[caster_refund]`. Then the moves, attacks and the flag go back to what
they were. The flag is also cleared at the start of the side's turn.

### `[caster_ai]`
Adds the casting candidate action to an AI side. See *Adaptive AI casting*.

```cfg
[caster_ai]
    side  = 3
    score = 95000
    # spell = skill_disattack   range = 6   mode = nearest | weakest
    # spell = skill_shield      self = yes
    # free  = yes
[/caster_ai]
```

---

## Spell event hooks: `_pre` / `_post`

Every spell event the system fires is bracketed by two optional hook events:

| Fired | Event |
|---|---|
| before the spell | `<event>_pre` |
| the spell itself | `<event>` |
| after the spell | `<event>_post` |

They are ordinary game events — define one only when you need it, an event with no
handler costs nothing. Use them to hang setup/cleanup on a spell (store state,
animate, clean up variables) without editing the spell's own body in `spells.cfg`.

```cfg
[event]
    name=skill_swap_cast_pre
    first_time_only=no
    # runs just before swap's effect, with current_caster / unit_to_cast_on_x|y set
[/event]
```

This applies to every cast path — the cast dialog, a click on a target hex, and the
`[cast_spell]` / `[cast_targeted_spell]` tags — so `<spell_id>_pre` / `<spell_id>_post`
wrap a normal spell, and `<spell_id>_cast_pre` / `<spell_id>_cast_post` wrap a targeted
effect. Casts fired from Lua go through `Targeting.fire_spell()` and
`Targeting.fire_at()` in `targeting.lua`. The dialog sends all three as `[fire_event]`
children of one `[do_command]`, so the order is identical on every client.

Two details worth knowing:

- A targeted spell fired from the dialog gets `<spell_id>_pre` / `<spell_id>_post` around the
  event that **starts targeting**, not around the effect — the effect's own hooks are the
  `_cast_pre` / `_cast_post` pair fired when the player clicks a hex.
- **Rose** spells (`skill_bend_*`) fire their `_cast` event once per hex in the chosen
  direction; their `_cast_pre` / `_cast_post` bracket the whole chain, firing once each.

---

## WML macros

| Macro | Delegates to | Notes |
|---|---|---|
| `{RESELECT_SKILLS (id=X)}` | `[select_caster_skills]` | Force spell selection |
| `{RESELECT_SKILLS_AFTER_OBJECTIVES (id=X) () ()}` | mouse/select events | Open selection after objectives screen |
| `{REFRESH_CASTER_ANIMATIONS (id=X)}` | `[refresh_caster_animations]` | After polymorph etc. |
| `{UNLOCK_SPELL (id=X) spell_id}` | `[unlock_spell]` | |
| `{LOCK_SPELL (id=X) spell_id}` | `[lock_spell]` | |
| `{CASTER_STATUS (id=X) yes/no}` | `[caster_status]` | |
| `{CASTER_ADVANCE (id=X) yes/no}` | `[caster_advance]` | |
| `{EQUIP_SPELL (id=X) spell_id}` | `[equip_spell]` | |
| `{UNEQUIP_SPELL (id=X) spell_id}` | `[unequip_spell]` | |
| `{CHECK_EQUIPPED_SPELL (id=X) spell_id}` | `[find_equipped_spell]` | Sets `equipped_spell_found` |
| `{CHECK_UNLOCKED_SPELL (id=X) spell_id}` | `[find_unlocked_spell]` | Sets `equipped_spell_found` |
| `{REMOVE_CASTER (id=X)}` | `[remove_caster]` | |
| `{CASTER_RESELECT (id=X) yes/no}` | `[caster_reselect]` | Upgrade: free reselect |
| `{CASTER_MAX_CASTS (id=X) N}` | `[caster_max_casts]` | Upgrade: multi-cast |
| `{CASTER_RESTORE_CASTS (id=X)}` | `[caster_restore_casts]` | Fully restore casts spent this turn |
| `{CASTER_RESTORE_CASTS_COUNT (id=X) N}` | `[caster_restore_casts]` | Restore N casts spent this turn |
| `{CASTER_FREE_ASSIGN (id=X) yes/no}` | `[caster_free_assign]` | Upgrade: any spell in any slot |
| `{CASTER_FREE_UNLOCKED (id=X) yes/no}` | `[caster_free_unlocked]` | Upgrade: free-pick — any unlocked spell in any slot |
| `{CASTER_FREE_SLOTS (id=X) N}` | `[caster_free_slots]` | Upgrade: fixed number of free-assign slots |
| `{CASTER_FREE_CASTING (id=X) yes/no}` | `[caster_free_casting]` | Upgrade: spells cost nothing |
| `{CASTER_LEVELING (id=X) yes/no}` | `[caster_leveling]` | Let the caster advance like a normal unit |
| `{CAST_SPELL (id=X) spell_id}` | `[cast_spell]` | Command-cast a normal spell (with cost) |
| `{CAST_SPELL_FREE (id=X) spell_id}` | `[cast_spell]` | Command-cast a normal spell (no cost) |
| `{CAST_TARGETED_SPELL (id=X) spell_id X Y}` | `[cast_targeted_spell]` | Command-cast a targeted spell on hex X,Y (with cost) |
| `{CAST_TARGETED_SPELL_FREE (id=X) spell_id X Y}` | `[cast_targeted_spell]` | Command-cast a targeted spell on hex X,Y (no cost) |
| `{CASTER_AI side score}` | `[caster_ai]` | Adaptive AI: caster auto-picks the best of its own equipped spells |
| `{CASTER_AI_SPELL side spell range mode score}` | `[caster_ai]` | Adaptive AI: cast a specific targeted spell at the best enemy in range |
| `{CASTER_AI_SPELL_SELF side spell score}` | `[caster_ai]` | Adaptive AI: self-cast a specific spell (shield, stasis, …) |

---

## Adaptive AI casting

`magic/ai/ai.lua` lets an **AI side use its casters' spells** as part of its normal
decision loop (not scripted turn events). `[caster_ai]` registers a Lua
`[candidate_action]` whose `eval`/`exec` call into `ai.lua` with the tag's own
attributes as arguments. The cast goes through the same
`[cast_spell]` / `[cast_targeted_spell]` tags. There are two ways to wire it up.

### Autonomous — the caster chooses (recommended)

One macro for the whole side. Each AI caster looks at **its own equipped spells**
(`data.equipped`) and picks the most useful one for the current board:

```cfg
{CASTER_AI 3 95000}   # side 3, candidate-action score ~95000
```

Which spell it picks is decided by the editable catalogue **`magic/ai/ai_profiles.lua`**
— one line per castable spell. **Add a line to enable a spell for the AI, delete a
line to disable it.** Each entry declares a `kind` (and a few numbers); the engine
in `ai.lua` knows how to value and target each kind:

```lua
return {
    skill_disattack = { kind="damage",    range=6, power=27, base=20 }, -- zap an enemy
    skill_smite     = { kind="aoe_self",  radius=1, power=30, base=15 }, -- hit adjacent foes
    skill_disheal   = { kind="heal_target", range=7, base=15 },         -- heal a wounded ally
    skill_shield    = { kind="buff_self", threat=3, weight=12, base=20 },-- guard when threatened
    skill_summon    = { kind="summon", cast="skill_summon_mud", threat=4 },
    ...
}
```

Kinds: `damage`, `execute`, `aoe_self` (radius around caster,
`ally_penalty` for friendly splash), `heal_target`, `heal_self_aura`, `buff_self`,
`buff_team`, `debuff_aura` (`vs_casters=true` for counterspell), `summon`. Each
turn the AI scores every profiled, **affordable** spell the caster has equipped and
casts the single highest-utility one — so it zaps in range, heals a hurt ally,
shields when cornered, smites a cluster, etc. The shipped catalogue covers **every
castable spell and every subskill** — damage (disattack), summons (all five), bend
(all three), polymorph (all four forms), smite, nature's revenge, blizzard,
cataclysm, disheal, massheal, panacea, shield, levitate, flight, stasis,
counterspell, time dilation, swap, ward, purge. Equipping the **parent**
(Summon/Bend/Polymorph) auto-expands to its subskills, and the AI picks the
strongest one it can afford.

`execute` exists for Purge: damage is `share` of the hitpoints the target has
already lost, and `races` (a set of race ids) keeps the AI from spending a cast on
something the spell cannot touch.

A few carry caveats (bend's lava damage lives in the interactive handler; stasis
petrifies the caster; panacea kills the healed ally next turn) — noted in
`ai_profiles.lua`. `skill_firefly` can't be auto-cast (a unit to fly first and a jump
to time).

### Explicit — you pick the spell + rule

Lower-level: register one candidate action per spell with a fixed targeting rule
and score (useful for forcing a specific behaviour):

```cfg
{CASTER_AI_SPELL 3 skill_disattack 6 nearest 95000}  # targeted: nearest|weakest in range
{CASTER_AI_SPELL_SELF 3 skill_shield 95000}          # self-cast
```

### Common behaviour

AI casts are **charged by default** (xp/hp/gold/attack, from `table.lua`), and the
AI never picks a spell the caster cannot afford. Casts always count against
`max_casts` — so a caster fires at most `max_casts` spells per turn and the
candidate action can never loop (the per-turn counter is incremented independently
of cost). Pass `free=yes` to `[caster_ai]` to cast for free.
The selection is stateless (run in both eval and exec), so multiple casting CAs on
one side never clobber each other. Register once per side, in or after `prestart`.

Limitations: targeting heuristics are per-profile (or `nearest`/`weakest` in the
explicit form); AoE placement and the rose `bend_*` push/damage aren't modelled.
A targeted spell's **range is supplied by the profile/macro**, since the radius
lives in `spells.cfg`, not `table.lua`.

---

## Spell definition format (`table.lua`)

Each spell in `skill_set` is a table:

```lua
{
    id          = "fireball",           -- unique string, matches event name in spells.cfg
    label       = _"Fireball",          -- shown in buttons and menu
    image       = "spells/fireball.png",
    description = _"Burns enemies in a large area.",

    -- Optional costs (all nil = no cost, free to cast):
    xp_cost   = 20,    -- deducted from unit.experience
    hp_cost   = 5,     -- deducted from unit.hitpoints
    gold_cost = 3,     -- deducted from side gold
    atk_cost  = 1,     -- deducted from unit.attacks_left

    -- Optional subskills (shown as small buttons under the main spell in cast mode):
    subskills = {
        { id="fireball_small", label=_"Small", image="...", xp_cost=10, description="..." },
    },
}
```

`locked` is a sentinel entry (id `"skill_locked"`) shown for spells not yet unlocked. The file
returns `{ locked, skill_set }` and only `catalogue.lua` reads it, everything else asks the
catalogue.

### Descriptions that depend on the caster

A spell whose effect changes with the caster's level or unlocked subskills can
replace the plain `description` with either of these optional fields (resolved by
`describe()` in `dialog.lua`, so every place a description is shown — both picker
views, free-assign slots, selection mode and cast mode — agrees):

```lua
{
    -- One text per level. The caster gets the highest level listed that it has
    -- reached, so [2] keeps showing at level 3 and up; below the lowest listed
    -- level the lowest entry is used, so the text is never blank.
    description_by_level = {
        [1] = _"Ranged 9x2 impact, magical.",
        [2] = _"Ranged 12x3 impact, magical.",
    },

    -- Extra lines, appended only once the caster has UNLOCKED the spell/subskill
    -- the entry is keyed by. Ordered by the spell's `subskills` list.
    description_extra = {
        skill_summon_fire = _"Fire spirits are available.",
    },

    -- Optional: joins the entries above into ONE line instead of one per line
    -- (see Polymorph, which lists its unlocked forms this way).
    description_extra_separator = ", ",
}
```

### Spells that change with the caster's level

`label_by_level` and `image_by_level` work exactly like `description_by_level`
and are resolved by the same picker, so **one catalogue entry can be two spells**.
Levitate is the example: at level 3 its name becomes *Flight*, its icon changes,
and the description gains the `+2 MP` line, while `spells.cfg` adds the movement
bonus in a level-gated `[object]` inside `EVENT_LEVITATE`.

```lua
[7] = {
    id = "skill_levitate",
    label_by_level = { [1] = label(_"Levitate"),      [3] = label(_"Flight") },
    image_by_level = { [1] = "icons/levitate.png",    [3] = "icons/sandals.png" },
    description_by_level = { [1] = …, [3] = … },
    xp_cost = 8,
}
```

The cost does not change with the level, deliberately: a leveled attack does not
get more expensive either.

Every place a name or icon is drawn goes through `spell_label()` / `spell_image()`
— cast rows, both picker views, free-assign slots and the group dropdowns — so a
spell that lacks these tables simply falls back to `label` / `image`.

Both are optional and combine: `description_by_level` (or plain `description`)
provides the first line, `description_extra` adds lines under it. Keep the numbers
in sync with the spell's `[event name=refresh_skills]` block in `spells.cfg` — that
block is what actually grants the attack.

If the caster has **not reached the lowest level listed**, `describe()` still shows
the lowest text but appends a grey *"Grants nothing until level N."* — those spells
genuinely grant no attack below their first tier, and the row would otherwise
promise one. With `{SPELL_LEVELED_ATTACK}` (below) that case no longer arises for
the shipped spells; the warning stays for anything added later with a gap.

### How descriptions are written

The catalogue follows TDG's `skill_set.lua` style, and `table.lua`'s header
comment states the rules. Four of them matter when editing:

1. **The heading comes from a helper** — `header_attack()`, `header_spell()`,
   `header_passive()`, `header_radius()`. The markup lives in one place, and
   translators get the bare word instead of a copy of the markup 50 times.
2. **Emphasis inside a `<span>` is written as attributes** (`style='italic'
   weight='bold'`), never as nested `<i>`/`<b>`. Descriptions are drawn by a
   **`rich_label`**, which applies a span's attributes to the span's own text and
   does not recurse into tags nested inside it — a `<ref>` inside a `<span>` is
   silently dropped.
3. **Game terms link into the help browser** with `<ref dst='...'>`:
   * weapon specials → `weaponspecial_<untranslated name>` (`weaponspecial_slows`);
   * abilities → `ability_<id>` (`ability_skirmisher`), the form mainline's own
     `help.cfg` uses;
   * unit types → `unit_<type id>` (`unit_Elemental Rock`);
   * **races and other help *sections* need the `..` prefix** — `..race_undead`,
     not `race_undead`, which resolves to a topic that does not exist and opens a
     blank page;
   * zones of control have no topic of their own: mainline points them at
     `movement`, so this does too.
4. **`$caster`** in a description is replaced with the name of the caster the
   dialog is open for (Polymorph: *"Replaces $caster's attacks…"*), so one string
   serves every caster instead of naming one of them.

Lines are wrapped by hand with `\n` plus indent — a `rich_label` with `width=0`
does not wrap, so **a line longer than the dialog is cut off**. Keep each line
under ~90 visible characters (markup does not count).

Descriptions reach three widgets, and only one of them renders links: the
per-spell rows use a `rich_label`, while the picker's hover tooltips and its list
view go through Pango, where `strip_refs()` flattens each link to its own words.

---

## How to add a new caster

1. Add an `[assign_caster]` block in the scenario `[event name=prestart]`:

```cfg
[assign_caster]
    [filter] id=MyHero [/filter]
    spell_group_1 = "heal,greater_heal"
    spell_group_2 = "shield,greater_shield"
    unlocked_spells = "heal,shield"
    equipped_spells = "heal,shield"
[/assign_caster]
```

2. Define the spell events in `spells.cfg` (or a scenario-local file) triggered by `refresh_skills`:

```cfg
[event]
    name=refresh_skills
    first_time_only=no
    {CHECK_EQUIPPED_SPELL (id=$current_caster) heal}
    [if]
        [variable] name=equipped_spell_found op=equals value=true [/variable]
        [then]
            [object]
                duration=forever
                silent=yes
                [filter] id=$current_caster [/filter]
                [effect] apply_to=ability [ability]...[/ability] [/effect]
            [/object]
        [/then]
    [/if]
[/event]
```

3. Define the cast event (fired when the player clicks the spell button):

```cfg
[event]
    name=heal
    first_time_only=no
    [lua] code= << ... >> [/lua]
[/event]
```

---

## How to add a new spell

1. Add its definition to `table.lua` inside `skill_set = { ... }`.
2. Add it to the relevant caster's `spell_group_N` in `[assign_caster]`.
3. Add a `[event name=refresh_skills]` block in `spells.cfg` to apply its ability when equipped.
4. Add a `[event name=<spell_id>]` block for the cast effect. For a targeted spell use one
   of the macros below and put the effect into `<spell_id>_cast`.
5. Register the spell's `#define EVENT_…` in `MAGIC_SYSTEM__SPELLS_EVENTS`, and its
   `[object]` id (if it grants one) in `EVENT_REMOVE_SKILLS`.
6. Give the AI a line in `magic/ai/ai_profiles.lua` if it should ever cast it.

### Targeted spells

One macro from `TRSS.cfg` is the whole `<spell_id>` event:

| Macro | What can be clicked |
|---|---|
| `{CTL_ADJACENT_SPELL SPELL_ID RADIUS}` | an empty hex within `RADIUS`. Optional `UNIT_TYPE=`: only hexes a unit of this type can enter |
| `{CTL_RANGED_SPELL SPELL_ID RADIUS SIDE IMAGE}` | a unit within `RADIUS`, `SIDE` is `ally`, `enemy` or `any`. Optional `SELF=yes` and `(TARGET=<unit filter>)` |
| `{CTL_ROSE_SPELL SPELL_ID RADIUS}` | a hex on one of the six straight lines, `_cast` is fired on every hex up to it |

```cfg
{CTL_RANGED_SPELL skill_disheal 7 ally misc/buff.png SELF=yes}
[event]
    name=skill_disheal_cast
    first_time_only=no
    # $current_caster, $unit_to_modify_x|,$unit_to_modify_y| — the caster
    # $unit_to_cast_on_x|,$unit_to_cast_on_y|               — the chosen hex
[/event]
```

If the effect finds nothing to do, it calls `[caster_refund] spell_id=<spell_id>`.

### Damage to many units at once

`Effects.strike(attacker, targets, { damage=, type=, experience=, animator=, after_hit= })`
from `spells/effects.lua` shows all the numbers together, plays all the deaths together,
fires `last breath` and `die` for each of the fallen and adds the kill XP when
`experience` is true. Smite, Decay, Soulflight and the Braziers use it.

### Effects that last a while

The unit carries a variable, one line of `TIMED` in `spells/effects.lua` says when the
effect ends and how to take it off:

| Variable | Spell | Ends |
|---|---|---|
| `ctl_invincible_side`, `ctl_sacrifice_side`, `ctl_mark_side`, `ctl_seal_side` | Invincible, Sacrifice, Mark, Seal | when the side stored in it starts its turn |
| `ctl_possess_side`, `ctl_provoked` | Possess, Provoke | when the unit's own side ends its turn |

`victory` ends all of them, on the map and in the recall list.

### Attacks that scale with the caster's level

Do not hand-write the level ladder — use the macro:

```cfg
#define EVENT_LIGHTNING
    {SPELL_LEVELED_ATTACK skill_lightning lightning (_"lightning") attacks/lightning.png ranged fire 3 4 5 4 9 4 14 4 (
        {WEAPON_SPECIAL_MAGICAL}
        [dummy]
            id,name,description=chain,_"chain","If this attack kills an enemy, you may attack again."
        [/dummy]
    )}
#enddef
```

Arguments: `SPELL_ID NAME DESCRIPTION ICON RANGE TYPE MID HIGH LOW_DMG LOW_NUM
MID_DMG MID_NUM HIGH_DMG HIGH_NUM SPECIALS`. Three tiers, two thresholds —
`level < MID`, `level < HIGH`, `level >= HIGH`; a two-tier spell passes the same
numbers for MID and HIGH (Magic Missile: `2 2 7 3 10 3 10 3`).

The tiers cover **every** level on purpose. Before the macro each spell wrote its
own `[if] level == 3 … [elseif] level >= 4` chain and simply did nothing below its
first tier: a level-1 caster could equip Chain Lightning, spend the slot, and get
no attack at all, while the dialog described a 9x4 bolt.

Keep the numbers in step with the spell's `description_by_level` in `table.lua`.

---

## Spells whose machinery is worth knowing

Most spells are an `[object]` or a `[harm_unit]` and need no explanation. These
do something the engine does not hand you.

### Empathy (`skill_empathy`) — 2 XP per ally healed

The engine heals a side's units and fires **no event** for it, but it does so
between `side turn` and `turn refresh` (`src/play_controller.cpp`: `side_turn` →
`calculate_healing()` → `turn_refresh`). Those two events are the hook: the first
records every ally the caster is about to heal, the second counts who actually
gained hitpoints and pays 2 XP each.

The first half does more than list neighbours because the engine does not
attribute healing to a healer: healing terrain, regeneration and every adjacent
healer are folded together by taking the **maximum** (`src/actions/heal.cpp`,
`heal_amount` → `update_healing`). An ally therefore only counts as *healed by
this caster* when the caster's own `heals` value beats all of them — otherwise a
wounded unit on a village would pay out with the caster standing anywhere else.

The snapshot lives in the WML variable `empathy_snapshot`, not a Lua local: the
turn-start autosave falls between the two events.

### Purge (`skill_dispel`) — adjacent, wound-fuelled

`CTL_RANGED_SPELL` with **radius 1**, so only neighbouring enemies can be picked.
Damage is half of what the target has already lost, undead and monsters alike;
the living give the spell nothing to work on and the cast is refunded
(`[caster_refund]`) instead of being spent. It can
never open a fight — only extend one.

### Firefly (`skill_firefly`) — a light the caster can trade itself for

The light is an ordinary unit of the type `Firefly` (`magic/units/Firefly.cfg`):
`smallfly`, 8 MP, 1 HP and no attacks. Unlike the other summoned units it has all its
moves on the turn it appears. `variables.ctl_firefly_by` on the light holds the id of its
caster, and the caster wears an empty object named after the spell, which is what
makes the dialog show **Cancel** instead of the price. A light without
`ctl_firefly_by` belongs to a scenario, and no handler touches it.

The hexes are offered by `CTL_ADJACENT_SPELL` with `UNIT_TYPE=Firefly`, which leaves only
those that a unit of this type can enter, so no cast is wasted on a cave wall.

* **Cancel** — the caster vanishes, the light flares and the caster stands on its hex,
  with the moves and attacks it had. `unit:teleport` fires no `moveto`, so the event
  is fired by hand and everything a scenario hangs on a hex works on arrival. Where
  the caster cannot stand (a chasm, deep water) the light only goes out.
* **The light dies** — `die` takes the object off the caster, who may cast again.
* **The caster dies** or puts another spell into the slot — the light goes out.
* **`side turn`** repairs a pair that a scenario tore apart, **`victory`**, priority
  1000, removes the lights before an ending moves the player's units.
* **`sighted`**, priority 1000 — what the light sees counts as seen by its caster. The
  handler fires the event again with the caster as `second_unit`, so the line goes to
  the caster and a `first_time_only` event is spent before the light's own turn comes.

Scenario events that run when a player's unit steps on a hex and then speaks, opens a
door or picks something up carry `{NO_FIREFLY}` in their `[filter]`. It stands for
`[not] type=Firefly [/not]`, so a light never speaks and never uses the event up.

The ball is a set of frames: `firefly-[1~32]` for standing, `firefly-fly-[1~4]` for
the flight with three `firefly-trail` images on layer 15 behind it, `firefly-rise`
for the arrival, `firefly-flare` for the jump and `firefly-death` for the end.

### Dazzle (`skill_dazzle`) — blinded until its own turn is over

A hit puts the object `skill_dazzle_blinded` on the target: `remove_attacks` (not
`attacks_left=0`, which would still let the unit strike back), `zoc=no` and the
custom status `blinded`. The duration is `"turn end"`, **not** `"turn"`: a modifier
with `duration="turn"` is stripped in `unit::new_turn()`, at the *start* of its
owner's turn, so an enemy would shake the blindness off before ever acting.

### Glyph (`skill_glyph`) — a trap that is an image, not a unit

Targeted with `CTL_ADJACENT_SPELL` (radius 1, only empty hexes light up), exactly like Summon — but nothing is placed on the map except an
`[item]` image, `scenery/summoning-circle<1-6>.png`, the number rolled with
`wesnoth.random` so two glyphs rarely look alike. A unit can therefore walk onto
the hex; there is nothing standing there to block it.

Each glyph is remembered in the `glyph_traps` array as `x`, `y` **and its image**:
`remove_item` matches on the image path, so the exact one that was placed has to be
stored, not re-derived.

The `enter_hex` handler is what makes it a trap rather than a floor decoration —
`moveto` would only fire if the unit *finished* its move on the glyph, letting
anyone walk straight over it. It fires `[cancel_action]` first (the unit stops on
the glyph, as mainline's own traps do), then removes the item and harms the unit.
The harm filters on `$unit.id`, not on the hex: `enter_hex` fires around the step,
so filtering by location risks looking for a unit that is not there yet.

`victory` clears every glyph still on the map, since `[item]`s are saved scenario
state and would otherwise ride into the next scenario.

The whole cast animation happens on the target hex, not on the caster: the rune ring
(Stasis's `mysticaltoad-magic` frames, in their own colour rather than Stasis's
`~CS(-255,-255,-255)` stone-grey, scaled to `75,75` so it covers exactly one hex)
runs there as a **halo** for 420 ms, then the glyph image takes its place. Halo paths
animate (`[1~6]:70`); item *images* do not, which is why the ring is a halo and the
glyph left behind is a single frame. The caster only plays its ordinary `healing`
animation, the same one Disheal uses.

### Bend Nature (`skill_bend_*`) — one duration, no terraforming

Rose targeting: six directions, up to four hexes, and the `_cast` event fires once
per hex from the caster out to the one clicked. All three elements last **2 turns**
and then the hex returns to exactly the terrain it had.

It used to differ per element (0/1/2 turns) and the "revert" ran a table of
terrain substitutions instead of restoring anything — water became ford became
dirt, mountains became hills — so every cast permanently reshaped the map with
nothing in the description saying so. Both are gone, along with Bend Air.

Each bent hex is remembered in `bend_revert_<turn>` together with its terrain, `<turn>`
being the turn it returns on. The `new turn` handler works off the array of that turn,
`victory` clears the ones still waiting.

### Polymorph (`skill_polymorph_*`) — the caster is replaced, not modified

The cast stores the caster in `pre_polymorphed_caster_<id>`, kills it, and builds a
fresh unit of the form's type with the same id, HP, XP, facing and `attacks_left`.
`caster_<id>.polymorphed` holds **the form's spell id** — it is both the "casting is
blocked" flag the dialog reads and the id the `victory` handler needs in order to
cancel the right form, so it must never be set to a placeholder.

**The forms carry their identity in the unit type, not in the cast event.**
`magic/units/Polymorph_Forms.cfg` derives four `[base_unit]` types from mainline,
each with the one thing that form is for:

| Form | XP | Type | Ability | Role |
|---|---|---|---|---|
| Swamp Lizard | 8 | `Swamp Lizard Poly` | `poison` on the bite (+ inherited swamp lurk) | cheap debuffer, hides in swamp |
| Cave Bear | 12 | `Cave Bear Poly` | `consume` — 30% of max HP per kill | burst recovery |
| Yeti | 20 | `Yeti Poly` | `regenerates` | the wall: 142 HP and +8/turn anywhere |
| Orcish Warlord | 32 | `Orcish Warlord Poly` | `charge` on the greatsword | 30×3 burst, double damage taken |

Derived types matter for more than tidiness: the ability shows up on the unit's own
help page, so `<ref dst='unit_Cave Bear Poly'>` in `table.lua` documents the form
truthfully. This used to be two `[object]`s applied inside the cast event — one of
them filtered on `Frost Stoat`, a form CtL never had, so it was dead code, and the
bear's `consume` was invisible in the help browser because the link pointed at the
stock `unit_Cave Bear` page.

`consume` itself is a `[dummy]` special; the `last breath` handler in
`EVENT_POLYMORPH` is what actually heals, and it filters out undead and elementals.

**Moves after transforming.** The form gets `form.max_moves − (spent before the
cast) − penalties`, so a bigger body does not refund the movement already used.
Two penalties zero it outright:

* `zoc_penalty` — the caster ended its move at 0 MP next to an enemy (stopped by a
  zone of control), or has already attacked;
* `village_penalty` — the caster captured a village this turn *and* still has 0 MP.

Without the second one, "capture a village, then polymorph" hands out the whole
difference between the two bodies' movement for free, because capturing sets moves
to 0 and the formula reads that as "spent everything". The capture event stamps
`caster_<id>.captured_village_turn` with the current turn; comparing turns rather
than clearing a flag means no `new turn` bookkeeping, and pairing it with the 0-MP
test makes an undone capture harmless — the undo gives the movement back, so the
penalty no longer applies even though the stamp is still there.

**No advancing as a beast.** A `pre advance` handler freezes any polymorphed caster
at `max_experience − 1`. The beast is thrown away on cancel and the stored human is
restored, so an AMLA taken in animal form would be lost — and worse, the AMLA resets
`experience` to 0, and that zero is what gets copied back onto the caster. TDG marks
its beast with `disable_stronger_amlas=yes`, but that variable only silences a TDG
message; nothing in CtL reads it, so the block is what got ported, not the flag.

### Firebolt (`skill_firebolt`) — the hit goes one hex further

The weapon special `penetrates` has no effect of its own, it only marks the attack.
`attacker hits` and `defender hits` both run `FIREBOLT_PENETRATE`, which steps one
hex past the target along the line of the shot and hurts whoever stands there, enemy
or own, through `[harm_unit]`, with the weapon's own damage and type.

`[harm_unit]` is called with `experience=no` because its own XP code levels the
harmer up on the spot, in the middle of the fight. The kill XP is added by hand, for
enemies only, and the engine advances the caster once the fight is over.

The bolt is drawn by the attack animation. On a hit its `offset` runs to 2.0, which
is the centre of the hex behind the target.

### Seal (`skill_seal`) — stone with an owner

The target gets the custom status `sealed` next to `petrified`, and
`variables.ctl_seal_side` holds the side whose `side turn` breaks the seal. Only
units with that variable are released, so whatever a scenario petrified on its own
stays stone. `core.lua` checks `sealed` in `open_for_unit` and in the right-click
menu, so a sealed caster cannot cast, and `casters_for` in `ai.lua` skips everyone in
stone.

Leaders can be sealed like anyone else. Only a unit with the engine's `unpetrifiable`
status cannot be picked.

A boss answers the spell instead of simply being immune to it. Give the unit
`variables.ctl_seal_reply` and write a `ctl_seal_reply` event with the unit as the
primary one and the caster as the second. The first Seal then fires that event and
does nothing else, the unit gets `unpetrifiable`, and the XP stays spent. The event
draws its own ring with `CTL_SEAL_RING`. `Effects.seal(unit, side)` from
`spells/effects.lua` turns any unit to stone until that side's next turn, which is how Caror sends the spell back.

`victory` frees everyone who is not an enemy of side 1, on the map and in the recall
list, no matter who cast the seal. An enemy only loses the marks and stays stone, so a
finale can leave its boss petrified.

Nothing plays on the caster. The ring is an item halo on the target's hex, removed
before the unit turns to stone, and the sound is fired on its own.

### Memory (`skill_memory`) — a ghost built from the ally's own parts

The ghost is a new unit of the ally's type that receives the ally's traits,
advancements and objects again. Objects whose id starts with `skill_` are left out,
so the ghost of a caster has no spells. Everything that makes it a ghost sits in one
object, `skill_memory_ghost`, and the custom status `memory` marks the unit.
`[not] status=memory [/not]` keeps ghosts away from pickups.

The ghost is drawn in sepia and fades towards the feet. Blue belongs to the Spectre,
so the two are never mistaken for each other.

It never dies, it only fades:

* **After a fight** — `attack end`, priority −10. If its opponent is dying, the ghost
  waits for `die`, because a death event may use it as `second_unit`. If a
  `last breath` handler saves the opponent, there is no `die` and the ghost leaves
  right there.
* **When it is killed** — `last breath`, priority 1000. The unit is gone before any
  scenario handler could take it for one of the player's own losses.
* **At the start of its side's next turn**, all ghosts at once.
* **On `victory`** — from the map and from the recall list, because several endings
  move the player's units there first.

### Soulflight (`skill_soulflight`) — one flight, not five hits

`CTL_ROSE_SPELL` fires `_cast` once for every hex up to the clicked one. Here
`_cast_pre` raises the flag `ctl_soulflight_ready`, the first `_cast` lowers it and
does the whole flight, and the rest find it lowered. The click therefore only picks
the direction. The spirit always flies 5 hexes, or up to the edge of the map.

The spirit is an extra particle in the caster's own animation, one animation per
length of the path (`skill_soulflight_1` to `skill_soulflight_5`), so no unit is ever
created. The beam is a row of item images from `halo/soulflight/`, all removed before
the event ends.

Damage and healing are applied in one animator run, so all the numbers rise together.
Everyone who falls shares one death animation, and each still gets its own
`last breath` and `die`. Units in stone and `invulnerable` enemies are passed over.
With no hex in the chosen direction the cast is refunded.

Kill XP is added by hand after the last `die`: `kill_experience` per level of the
fallen, half of it for level 0. Then `advance` runs once. All of this is `Effects.strike`.

### Light Spirits (`skill_light_spirits`) — a new unit on the hex of the old one

A passive `[dummy]` ability, `ctl_light_spirits`, marks the caster. The work is done
by a `die` handler with priority −20, after the scenario's own handlers. It puts a
`Spirit Light` on the hex of the dying unit with `placement=map overwrite=yes`. The
engine then finds the old unit gone and erases nothing.

The spirit is a new unit with a new id. It keeps the name, the side and the `loyal`
trait, and it can neither move nor attack on the turn it rises. Leaders, casters and
units with the `unplagueable` status (undead, elementals, ghosts, the spirits
themselves) do not rise. In co-op the partner's soldiers rise as well.

### Zenith (`skill_zenith`) — two objects on one unit

`skill_zenith` holds the effects: `hitpoints`, `movement` and a `[damage]` ability
with `multiply=2`. `variables.ctl_zenith_by` holds the state key of the caster, and
that is how the next cast finds the previous unit, on the map or in the recall list.
When the blessing leaves, HP and moves are halved and rounded up.

`skill_zenith_shine` holds the golden silhouette. The silhouette and the unit are one
picture in every frame of every animation, so nothing can lag behind or vanish in a
strike. The unit's own picture is the base of the path and the larger golden shape is
laid around it. The engine recolours only the base for the side, and a unit drawn by
`~BLIT` would stay magenta. The shape is laid opaque and the last `~MASK` brings its
transparency back, because a half-transparent picture darkens on an empty canvas. The
copies come from the unit type and from every `new_animation` effect the unit carries,
the spell attacks of a caster included, and score 20 higher than the originals.

`post advance` builds the object again, because a new level has other pictures.
`magic_system_add_animations` does it for a blessed caster, because the spells have
just brought new animations. A separate particle, `zenith_frame`, is used only while
the silhouette rises and fades.

### Spectre (`skill_spectre`) — two units, one caster

The spirit is a unit of the mainline type `Spectre` with the id `<id>_ctl_spectre`,
the status `spectre` and the object `skill_spectre`. The body keeps the original id,
gets the status `hollow` and the object `skill_spectre_body`, and has no attacks,
abilities, moves or zone of control.

`sanitize_id` in `state.lua` cuts the suffix off, so both read and write one
`caster_<id>`. The spirit is the one that casts: `find_equipped_spell` says no for a
hollow unit, and `open_for_unit` hands the body's clicks to the spirit. The object is
named after the spell, which is what makes the dialog show **Cancel** instead of the
price.

The spirit wears the caster's own picture in blue, with a glow around it and a loose
shadow under it. Its bob is written as `y` inside the `[frame]`. On the
`[standing_anim]` tag itself the engine runs such a value once and then freezes it.

* **Cancel** — the spirit fades, the body wakes with the XP it earned and the same
  share of moves and attacks it had left.
* **The spirit dies** — `last breath,die`, priority 1000. It fades before any scenario
  handler could take it for a loss, and the body wakes with 0 moves.
* **The body dies** — the spirit fades first, then the body dies as usual, so the
  scenario's own defeat handler sees the caster it knows.
* **`side turn`** repairs a pair that a scenario tore apart, **`victory`** joins every
  pair, on the map and in the recall list.

Scenario code that filters on the caster's id finds the body, not the spirit. A
cutscene that moves the caster should bring the spirit back first:
`{FIRE_EVENT skill_spectre_cancel}` with `current_caster` set to the spirit's id.

---

## Upgrade: Free Reselect

Unlocked per-caster via `[caster_reselect] reselect_allowed=yes`.

When active, a "Change Spells" button appears at the bottom of the **cast dialog** (above Cancel). Clicking it closes the dialog and immediately reopens it in **selection mode**, letting the player change their equipped spells mid-scenario. After confirming (or postponing), the cast dialog can be reopened normally.

This is purely a UI flow change — no game-state is modified beyond what the normal selection dialog already does.

---

## Upgrade: Multi-Cast

Unlocked per-caster via `[caster_max_casts] max_casts=N`.

When `max_casts > 1`, the bottom of the **cast dialog** shows a colored counter: `X/N casts remaining`. Spell buttons are blocked only when `casts_this_turn >= max_casts`. The counter resets to 0 at `turn refresh` / `start`.

The counter is incremented via the `spellcasting_cost` synced command, so it is properly reflected in savegames and replays on all clients.

Setting `max_casts=1` (or calling `[caster_max_casts] max_casts=1`) restores default behavior and hides the counter.

---

## Upgrade: Free Assign

Unlocked per-caster via `[caster_free_assign] free_assign_allowed=yes`.

When active, the **selection dialog** replaces the per-group menu buttons with one
clickable slot per group. Clicking a slot (its image or its name) opens a **spell
picker**: a grid of every spell in the catalogue, each cell showing the spell's
image and name. Hovering a cell shows a tooltip with the spell's description and
cost; clicking a cell closes the picker and assigns that spell to the slot.

The picker is a nested, purely-local dialog (no game state changes) opened from
within the selection dialog's `evaluate_single` block; the chosen id is stored in
the slot through a Lua table. Only **Confirm** commits the result: the per-slot spell
ids travel as parameters of `magic_commit` (see *Committing a selection* under
Multiplayer model). Because the caster is in free-assign mode, `CasterOps.select`
rebuilds the caster's groups (one spell each), unlocks every
chosen spell, and rewrites the equipped list, then fires `refresh_skills`. Because
the result still flows through `groups` / `equipped` / `unlocked`, **cast mode and
`spells.cfg` need no changes**. "Choose Later" only sets the `wait_to_select_spells`
flag.

Slot count is normally the caster's number of `spell_group_N` entries, but if those
are missing (a caster whose state was reset), it falls back to
`max(max_casts, #equipped, 3)` empty slots so free-assign always works and can
rebuild a caster from nothing. Empty slots are tracked with `false` (never `nil`) so
the slot array length stays correct.

Confirm stays disabled until every slot holds a spell. Slot count equals the
caster's number of `spell_group_N` entries. Setting `free_assign_allowed=no`
restores the default per-group menu selection UI.

To prevent duplicates, the picker disables any spell already chosen in another
slot (the slot's own current spell stays selectable). The disabled set is rebuilt
from the other slots' choices each time the picker opens.

---

## Upgrade: Free Pick (unlocked-only)

Unlocked per-caster via `[caster_free_unlocked] free_unlocked_allowed=yes`.

Free-pick reuses the entire free-assign UI and commit path — one clickable slot
per group, a picker grid, confirm-disabled-until-full, no-duplicate handling, and
`CasterOps.select` on commit. The **only** difference is the picker's contents: instead
of `Catalogue.all()`, the grid is filtered to the
caster's `unlocked_set` via `open_picker`'s `allowed_set` argument.

To keep state consistent, any slot that opens pre-filled with a now-locked spell is
cleared to empty (`false`), so a locked spell can never be confirmed through
free-pick. If a caster has both `free_assign` and `free_unlocked`, `free_assign`
takes precedence (the full catalogue), since it is the strict superset.

This is the lightest-weight way to give a caster "free choice, but only from what
they've earned": no new dialog, no new commit logic, just a filtered picker.

## The magic system as a modification

The same system ships as a **multiplayer/singleplayer modification** bundled with
the add-on: `[modification] id=ctl_magic_system`, listed as *"Magic System
(Chasing the Light)"* in the Modifications list of any MP game or SP campaign.
Enable it and any unit you control can be turned into a caster whose spells you
pick freely from the whole catalogue.

**How a player uses it.** Right-click one of your units → **Awaken Magic**. The
unit becomes a caster and the spell picker opens: one slot per configured spell
slot, each slot opening the full 36-spell grid. Confirm, and from then on it is
an ordinary caster — double-click it (or right-click → *Cast Spells*) to cast.
The item is hidden for units that are casters already, which is what keeps it off
the campaign's own casters when the modification runs alongside Chasing the Light
(the check reads the `caster_registry` variable, not a marker of its own).

**Options** (all read through `Options.get` in `mod/options.lua`, each with a fallback
default so a missing variable can never break the mod):

| Option id | Meaning |
|---|---|
| `ctl_magic_mod_slots` | Spell slots per caster (1–8, default 3) — the "N spells" of the free pick |
| `ctl_magic_mod_casts` | Spells cast per turn (`max_casts`) |
| `ctl_magic_mod_who` | `any` (default) or `leaders` — who may be awakened |
| `ctl_magic_mod_limit` | Casters per side — `1`…`10` or `unlimited`; a dead caster frees its place |
| `ctl_magic_mod_costs` | `free` (no XP/gold/HP/attack charged) or `normal` |
| `ctl_magic_mod_xp` | XP granted on awakening, normal-cost games only |
| `ctl_magic_mod_change` | "Change Spells" button in the cast window, or final choices |
| `ctl_magic_mod_advance` | What experience is for — `default` (spell fuel only, frozen at max XP − 1), `amla` (fuel plus the repeatable bonuses), `levels` (advance like any unit) |
| `ctl_magic_mod_ai` | Computer-controlled sides' leaders become casters and use `ai.lua` |
| `ctl_magic_mod_live` | Shows the settings gear in the cast window, so the options below can be changed mid-game |

**Changing settings during play.** With `ctl_magic_mod_live` on, the cast window
grows a ⚙ button next to "Change Spells", shown only to the player whose turn it
is. It edits the options that still mean something mid-game — casts per turn,
casting cost, what experience is for, whether spells can be changed, whether the
AI gets casters — and confirms through the synced command `magic_mod_settings`,
so every client writes the same values and `apply_live_settings()` pushes them
onto the casters that already exist.

The option list lives in `mod/options.lua` (`Options.live`), with the kind, the limits,
the default and the label of each option. The gear's window in `dialog.lua` and
`settings()` in `mod.lua` read the same list.

Always require a module by its **full path**. `wesnoth.require` caches by the string it is
given, so two spellings of one path produce two separate module tables.

**How it is built.** Nothing about the magic system is duplicated — the mod is
glue only:

* an awakened unit is an ordinary `[assign_caster]` with `free_assign=yes`, N
  **empty** groups, and `free_slots=N` (so the picker's slot count is right even
  before a single spell exists);
* the settings map straight onto existing per-caster fields — `max_casts`,
  `reselect_free`, `free_casting`, `levels_normally`;
* `unlock_subskills` is set on every mod caster, so equipping Summon / Bend /
  Polymorph / Astral Arms hands over all of its subskills at once — there is no
  campaign progression here to earn them from, and without it those spells would
  show nothing but "Locked" buttons in the cast window;
* the caster's dialog text switches from "choose N spells" to "here is how to
  cast" once a selection exists — `[magic_mod_refresh_description]`, hooked on
  `refresh_skills`, which fires right after a commit;
* the picker is opened with `[select_caster_skills]`, which defers it to an
  unsynced moment — the menu-item command that awakens the unit is **synced**
  (it writes caster state on every client) and a dialog cannot open from there;
* AI sides get a fixed loadout drawn from `AI_LOADOUT` in `mod.lua` (a
  deterministic rotation, never `random`, so every client builds the same one)
  plus the same `[caster_ai]` that `{CASTER_AI}` writes. Arming
  happens on `start`, not `prestart`: a scenario places its own units in its
  prestart handler, and handlers run in registration order;
* a unit with no id gets one (`ctl_caster_<underlying id>`) before any state is
  written. Caster state is keyed by id, and the WML side builds variable *names*
  out of it (`pre_polymorphed_caster_<id>`), so an id is not optional — and in
  multiplayer most units arrive without one.

**Loading.** `_main.cfg` guards everything with the mod's `define=CTL_MAGIC_MOD`.
The *system* is loaded only when nothing else already did it — the campaign block
loads it for Chasing the Light, the `MULTIPLAYER` block for every multiplayer
game — while the *modification's glue* (`magic/mod/mod.cfg`) is always added. The
`[modification]` tag then contributes `MAGIC_MOD__EVENTS` to every scenario, plus
`MAGIC_SYSTEM__GLOBAL_EVENTS` unless the campaign is running (which adds those
itself, the same way `[campaign]` adds them to each of its scenarios).

**Alongside the campaign.** Enabling the modification while playing Chasing the
Light is supported and additive: the campaign's scripted casters keep their own
spells, descriptions and progression (the mod only ever touches casters it built,
identified by `free_slots`), and every *other* unit gains the "Awaken Magic"
option. Note that the per-side caster limit counts the campaign's casters too,
and that "Computer players get casters" arms enemy leaders — turn it off for a
normal campaign run.

`98_MP_Magic_Test` force-enables the modification (`force_modification` in its
`[multiplayer]` tag) and no longer expands `MAGIC_SYSTEM__GLOBAL_EVENTS` itself —
the modification supplies them. `97_AI_Caster_Battle` still expands them on its
own and is therefore listed under `disallow_scenario`.

---

## Art and audio

Everything the magic system draws or plays lives in `magic/images/` and
`magic/sounds/`, found through the second `[binary_path]` that `magic/_init.cfg`
registers (`data/add-ons/Chasing_the_Light/magic`). Binary paths are additive and
asset references are **root-less**, so `icons/shield.png`,
`halo/blizzard/0001.png` or `{SOUND skill-shield.wav}` resolve to the magic copy
without any file naming the folder — no path in the campaign had to change.

Two consequences worth knowing:

* **Campaign files legitimately read out of `magic/`.** Scenarios 07 and 11 play
  `skill-illusion.wav` / `skill-polymorph.wav` / `skill-shield.wav` and
  `utils/macros.cfg` uses the last one for an AMLA. On the art side: the portal units
  (`units/Spirits/Portal_*.cfg`) share the elemental sprites and the blizzard /
  air-lightning halos, scenarios 07/08/11 share the swap circle and
  `halo/shield.png`, `utils/macros.cfg` uses the spell icons for its AMLAs,
  `lua/cotgi.lua` the `misc/` chess icons, and `units/Faisim/Faisim_Princess.cfg`
  the astral sword icon. All of them keep working because the magic system is
  loaded in every context those files exist in (campaign and multiplayer alike).
* **Absolute paths are the exception that does need editing.** A reference
  written as `data/add-ons/Chasing_the_Light/images/...` bypasses the binary path
  entirely. `achievements.cfg` had one (the rock-elemental achievement icon) and
  now points at `.../Chasing_the_Light/magic/images/...`. Keep new absolute
  references out of magic art, or remember to spell out the `magic/` segment.

No animation folder is split: where the magic system draws part of a sequence,
the whole folder moved with it (`halo/air-lightning`, `halo/blackportal`,
`halo/portal_swap/ucircle-frames` — the campaign's portals and scenario 07 read
their remaining frames straight out of `magic/images/`). Only
`halo/portal_swap/particle-anims`, which no spell touches, stayed behind. The
familiar sprites (`units/wesfolk/familiar/`, `portraits/wesfolk/familiar.webp`)
stay in the campaign's `images/` by request, even though Phylactery uses them.

---

## File map

```
magic/
  _init.cfg     dispatcher + [modification]; the one line a host add-on includes
  _load.cfg     the engine: binary path, includes, unit types, global events
  core/         core.lua, state.lua, ops.lua, targeting.lua, dialog.lua, mouse.lua,
                macros.cfg, utils.cfg, conditionals.cfg, animations.cfg
  spells/       spells.cfg, TRSS.cfg, specials.cfg, table.lua, catalogue.lua,
                effects.lua, sacrifice.lua
  ai/           ai.lua, ai_profiles.lua
  mod/          mod.cfg, mod.lua, options.lua  (the modification)
  scenarios/    96_Spell_Test, 97_AI_Battle, 98_MP_Test
  maps/         their maps
  tools/        lint.sh
  units/        unit types the spells need
  images/       art used only by the magic system
  sounds/
  docs/
```

| File | Role |
|---|---|
| `magic/_init.cfg` | Dispatcher: decides which context loads the engine, ships the test scenarios, and holds the `[modification]` with its `[options]`. The only file a host add-on includes |
| `magic/_load.cfg` | The engine. Adds the magic binary path, includes the macro files, TRSS, spells and unit types, loads `core/core.lua` and `spells/effects.lua`, defines the global events (turn reset, anti-leveling, etc.) |
| `magic/core/macros.cfg` | WML macros for use in scenario files |
| `magic/core/utils.cfg` | `EFFECT`, `SOUND`, `DELAY`, `REMOVE_OBJECT`, `GIVE_OBJECT_TO`, `ADD_MODIFICATION`, `FIRE_EVENT`, `KILL`, `SCREEN_FADER`, `VARIABLES_SPLIT` — moved out of the campaign's `utils/macros.cfg` |
| `magic/core/conditionals.cfg` | `FILTER`, `IS_ALLY`, `THEN`/`ELSE`, `NOT`/`AND`/`OR`, the `FILTER_*` family |
| `magic/core/animations.cfg` | `ANIMATE_UNIT`, `FRAME`, `OVERLAY_FRAME`, `SOUND_FRAME` … |
| `magic/core/mouse.lua` | The shared mouse-handler registry (`register_mouse_handler`). Loaded first, so anything else that registers — chess included — still works |
| `magic/tools/lint.sh` | Static checks: duplicate catalogue keys, spell ids used by scenarios but absent from the catalogue, missing icons, over-long description lines, WML tag balance, unregistered spell events |
| `magic/scenarios/96_Spell_Test.cfg` | `wesnoth -u 96_Spell_Test` — casts every catalogue spell once, normally and targeted, and fails the scenario on any error |
| `magic/scenarios/97_AI_Battle.cfg` | 7v7 AI casters, loadouts rolled at random from `ai_profiles.lua` |
| `magic/scenarios/98_MP_Test.cfg` | Multiplayer/feature sandbox |
| `magic/core/core.lua` | All `wml_actions` and synced commands, double-click handler |
| `magic/core/targeting.lua` | `[target_spell]`, the click handler, the `_pre` / `_post` hooks |
| `magic/core/state.lua` | WML ↔ Lua data bridge (`load` / `save` / `get` / `set` / `delete`) and the caster registry |
| `magic/core/ops.lua` | Pure functions on caster data tables |
| `magic/core/dialog.lua` | Dialog layout, preshow wiring, evaluate_single orchestration |
| `magic/spells/spells.cfg` | `refresh_skills` event handlers that apply/remove unit abilities; individual spell cast events |
| `magic/spells/TRSS.cfg` | `CTL_ADJACENT_SPELL`, `CTL_RANGED_SPELL`, `CTL_ROSE_SPELL` |
| `magic/spells/table.lua` | All spell definitions |
| `magic/spells/catalogue.lua` | Lookup by id, subskills, checking, paying and giving back costs |
| `magic/spells/effects.lua` | Lua shared by the spell events: `strike`, `scorch`, `seal`, timed effects |
| `magic/spells/sacrifice.lua` | Soulbound: passes damage on to the nearest ally, wraps `[harm_unit]` |
| `magic/ai/ai.lua` | Adaptive AI casting engine: candidate-action eval/exec, per-kind valuation |
| `magic/ai/ai_profiles.lua` | Editable catalogue of how the AI uses each spell (add/remove a line) |
| `magic/mod/mod.cfg` | Modification: loads `mod.lua`, defines `MAGIC_MOD__EVENTS` |
| `magic/mod/mod.lua` | Modification: awaken action, menu item, AI arming |
| `magic/mod/options.lua` | The modification's options: kind, limits, default, label |
| `magic/units/` | Elemental Air/Fire/Rock/Water (Summon), Brazier (Holy Ward), Phylactery, `Spirit_Light.cfg` (Light Spirits, also used by the campaign), `Firefly.cfg` (Firefly), and `Polymorph_Forms.cfg` — the four Polymorph forms as `[base_unit]` derivatives of mainline types. Mudcrawler comes straight from mainline |
| `magic/images/` | **Every** image the magic system uses (784 files), the familiar sprites excepted — see below. Includes `halo/blindflash/`, the Heir to the Throne alchemist's smoke frames, which only scenario 14 plays, since core has no smoke halo |
| `magic/sounds/` | The 15 add-on sounds the spells and the air elemental play |

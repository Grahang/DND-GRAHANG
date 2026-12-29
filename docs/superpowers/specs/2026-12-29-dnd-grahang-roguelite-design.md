# DND Grahang - Roguelite Campaign Adaptation

## Intent

Adapt the D&D multiplayer VTT into a floor-based roguelite campaign.
AI-DM has full control over floor layout, encounters, loot, shops, consequences,
and diegetic narrative reactions.

## Run Loop

One run starts from Floor 1 or the campaign hub.

1. Player party enters a generated floor.
2. AI-DM prepares encounters, rooms, hazards, NPCs, and loot.
3. Party explores and resolves combat or social encounters.
4. Party chooses an optional shop or reward event.
5. Party advances to the next floor.
6. Before meaningful transitions, server creates a checkpoint.
7. Wipe resets temporary run state to Floor 1 or hub.

## Persistent Progress

The following persist after wipe:

- unlocked lore;
- NPC memories;
- quest flags;
- faction shifts;
- meta-currency payout;
- selected hub/meta upgrades.

## Temporary Run Progress

The following reset after wipe:

- floor number;
- generated map;
- active floor NPCs;
- temporary inventory;
- temporary buffs/debuffs;
- floor-specific loot;
- temporary party position;
- encounter state.

## Wipe Consequence

A wipe creates a diegetic rewind or recovery scene.

The AI-DM may alter:

- subsequent dialogue;
- NPC reactions;
- encounter variants;
- available hints;
- shop options;
- lore interpretation.

The consequence must be recorded as campaign memory, not as an arbitrary
free-text AI mutation.

## AI-DM Authority

AI-DM fully controls:

- floor theme;
- encounter composition;
- loot choices;
- shop stock;
- trap and hazard choices;
- consequence and dialogue.

The server still enforces:

- allowed floor identifiers;
- loot ID allowlist;
- inventory limits;
- currency limits;
- room and player access;
- checkpoint/revision ordering;
- run reset boundaries.

AI cannot write arbitrary database fields or invent items outside the whitelist.

## State Model

The campaign has persistent state:

- lore flags;
- NPC memory;
- faction shifts;
- account/player meta currency;
- hub unlocks;

The run has temporary state:

- run ID;
- current floor;
- floor seed;
- floor status;
- encounter status;
- temporary inventory;
- temporary buffs;
- temporary party state.

The distinction prevents a wipe from deleting campaign history.

## Gimmicks

Gimmicks are implemented as server-validated data records.

Examples:

- floor modifier;
- cursed relic;
- room hazard;
- timed encounter;
- shop contract;
- faction pressure;
- elite enemy affix;
- floor-wide rule.

Each gimmick has:

- ID;
- activation condition;
- effect payload;
- allowed target;
- expiry condition;
- audit event.

## Reward Model

Each run yields two currency categories:

- temporary floor currency;
- meta-currency payout.

Meta-currency payout is partial and predictable.
Temporary currency disappears at run reset.
Permanent hub upgrades are purchasable only outside active floor state.

MVP payout: grant one party-shared meta-currency for each completed floor.
The payout is written atomically, once per floor, using an idempotency key.

## Wipe Authority

AI-DM may detect a wipe condition and propose it.
The host must confirm the proposed wipe before the server executes run reset.
The wipe preserves campaign memory and adds the earned meta-currency payout.

## Checkpoints

Create checkpoints:

- before a floor;
- after clearing a floor;
- before a shop;
- before a boss;
- after hub purchase;
- on wipe recovery.

Restore is used for:

- host recovery;
- AI-DM failure;
- manual campaign rollback.

Wipe reset is not a normal checkpoint restore.
It executes a dedicated run-reset action that preserves campaign memory.

## MVP Roguelite Slice

Fase pertama:

- persistent campaign memory;
- run state;
- floor 1, 2, and boss floor templates;
- one shop action;
- temporary inventory;
- meta-currency payout;
- diegetic wipe scene;
- one permanent hub upgrade;
- server whitelist for floor/gimmick/reward IDs.

## Data Required

- runs;
- run_floors;
- lore_flags;
- npc_memories;
- faction_shifts;
- player_meta_currency;
- hub_upgrades;
- item_definitions;
- gimmick_definitions;
- shop_offers;
- run_events.

## Anti-goals

- AI inventing arbitrary database fields.
- Wipe deleting lore or quest flags.
- Temporary buffs persisting by mistake.
- Free-text AI being the only source of run state.
- Client-only floor progression.
- One shared wallet with no ownership/account boundary.

## Verification

- Wipe resets floor and temporary inventory.
- Wipe preserves lore, NPC memory, faction shifts, and partial meta-currency.
- Host can restore a floor checkpoint.
- AI cannot create unknown loot or gimmick IDs.
- Shop purchases update only server-authorized inventory and currency.
- Reconnect restores current run and floor.
- 1-7 players see the same run status.

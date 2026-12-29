# DND Grahang - Roguelite Implementation Plan

## Sequence

1. Add campaign memory and run state tables.
2. Add floor templates and gimmick definitions.
3. Add run creation and wipe reset RPC.
4. Add floor advance, clear, and boss flag RPC.
5. Add loot/shop allowlists and inventory mutations.
6. Add meta-currency and hub upgrade purchase RPC.
7. Add AI-DM run context and constrained action allowlist.
8. Add run status UI, floor tracker, shop, meta upgrade, and wipe scene.
9. Test wipe, reconnect, checkpoint, and 1-7 player consistency.

## Database Entities

- campaigns gains persistent memory JSON.
- runs stores active/ended run, floor, seed, status, and temporary state.
- run_floors stores floor number, template ID, state, and clear status.
- lore_flags stores persistent campaign discoveries.
- npc_memories stores persistent AI-DM character behavior.
- faction_shifts stores durable faction state.
- meta_currencies stores campaign/player balance.
- hub_upgrades stores unlock definitions and purchased state.
- run_inventory stores temporary run items.
- item_definitions stores allowed loot.
- gimmick_definitions stores server-valid floor modifiers.
- shop_offers stores active AI-generated whitelisted offers.
- run_events stores roguelite state transitions.

## Server Boundaries

- All run reset logic is server-side.
- All floor advance and clear logic is server-side.
- AI-DM receives a constrained floor/item/gimmick catalog.
- AI-DM cannot set balance or arbitrary JSON directly.
- Hub purchases require permanent campaign state and run reset state.
- Wipe preserves campaign memory and payout.

## MVP Floor Loop

- 3 floors.
- Floor 1: room encounter.
- Floor 2: gimmick encounter.
- Floor 3: boss.
- One shop between Floor 1 and 2.
- One permanent hub upgrade.
- One temporary inventory slot set.
- One wipe/recovery scene.

## Status

MVP run state is implemented and browser-tested:

- run start;
- floor clear;
- 1 party shard per completed floor;
- wipe proposal;
- host-confirmed wipe;
- reset to Floor 1;
- persistent party currency.
- AI-generated allowed floor catalog;
- server validation for template, gimmick, enemy, loot, and shop IDs.
- temporary reward/shop loot and 1-shard shop purchase;
- permanent 2-shard hub upgrade.

## MVP Decisions

- Payout is 1 party-shared meta-currency per completed floor.
- Payout is atomic and idempotent.
- Wipe requires host confirmation after AI-DM proposes it.
- Campaign memory, lore, NPC memory, faction shifts, and party meta-currency
  are persistent and campaign/party-owned.

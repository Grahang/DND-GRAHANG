# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Product Purpose

Grahang is a multiplayer D&D 5.5e campaign tabletop for 1-7 players.
An AI-Dungeon Master handles narration, encounters, floor progression,
loot, roguelite consequences, dice resolution, and campaign state.

## Users

- Primary users: a 1-7 player campaign party and a host who manages the room.
- Players join with a room code and control their character, token, action, and dice.
- The host controls room actions, roguelite recovery, checkpoints, reveal state, and AI-DM interruptions.

## Positioning

The product combines a realtime tactical VTT board with a full campaign loop:
character sheets, AI narration, dice, floor progression, roguelite reset, meta-currency,
shop, loot, NPC/encounter state, and checkpoint recovery.

## Operating Context

- Used in desktop and mobile browsers during live roleplaying sessions.
- Core work happens on a tactical board with player cards, party tools, and AI-DM log.
- One shared server-side campaign state is viewed by every member.
- A room can be interrupted by reconnect, AI-DM delay, wipe, or checkpoint restore.

## Capabilities and Constraints

- React + Vite + TypeScript frontend.
- Supabase Auth, Postgres, Realtime, Storage, and Edge Functions.
- Gemini powers the AI-Dungeon Master Edge Function.
- One active roguelite run per campaign.
- Party-shared meta-currency; host-confirmed wipe.
- 12x8 tactical grid MVP.
- Build remains server-authorized for character, dice, floor, loot, shop, and rollback mutations.
- MVP UI language is Indonesian.

## Brand Commitments

- D&D 5.5e terminology remains explicit: HP, AC, Advantage, Disadvantage, initiative,
  checks, saves, combat, dice, short/long run concepts only where implemented.
- The interface must feel like a playable fantasy campaign, not an analytics dashboard.
- Existing feature names and campaign data are preserved.
- No fabricated campaign claims or fictional proof data.

## Evidence on Hand

- Working guest authentication and room join flow.
- Realtime roster, token movement, character sheets, dice, HP, AI-DM narration,
  checkpoints, roguelite floor progression, and server loot/shop state.
- Supabase migrations under `supabase/migrations/`.
- Existing React UI under `src/`.

## Product Principles

- One shared server state is the source of truth.
- Combat and campaign controls stay visible and quick.
- AI-DM runs the world but cannot bypass server allowlists.
- Temporary run state resets cleanly; campaign memory persists.
- Mobile sessions are as first-class as desktop sessions.

## Accessibility & Inclusion

- Minimum 44px touch targets for primary actions.
- Text, icons, and state colors must remain distinguishable.
- Keyboard focus and reduced-motion behavior are required.

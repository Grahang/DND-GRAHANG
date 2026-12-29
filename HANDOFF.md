# Grahang Campaign Handoff

## Purpose

This document is for another AI agent continuing the Grahang project.
It defines the project, current state, locked decisions, known work, and required
verification. Read this file before editing code or SQL.

## Project Goal

Build a multiplayer D&D 5.5e campaign website for 1-7 players.

The room host creates the campaign room. Players join through an 8-character room
code. An AI-DM controls the story and roguelite floor loop. Supabase is the
authoritative realtime state source.

The intended player loop is:

1. Player joins a room.
2. Player selects or creates a character.
3. AI-DM generates a floor using server-approved definitions.
4. Party moves tokens and resolves dice and combat.
5. Party clears the floor and receives party meta-currency.
6. Party enters the next floor or shop.
7. Wipe proposes a reset.
8. Host confirms the wipe.
9. Temporary run state resets to Floor 1.
10. Lore, NPC memories, faction shifts, and partial meta-currency remain.

## Technology

- Frontend: React 19, Vite, and TypeScript.
- Backend: Supabase Auth, Postgres, Realtime, and Edge Functions.
- AI: Gemini Edge Function.
- Package manager: npm.
- Icons: Lucide React.
- UI direction: Parchment War Table.
- Project directory:
  `D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app`

## Source of Truth

The app source is in `campaign-app/src`.

Important files:

- `campaign-app/src/App.tsx`
- `campaign-app/src/App.css`
- `campaign-app/src/index.css`
- `campaign-app/src/lib/supabase.ts`
- `campaign-app/PRODUCT.md`
- `campaign-app/DESIGN.md`
- `campaign-app/.env`
- `campaign-app/supabase/README.md`

Do not expose or commit:

- Supabase service role key.
- Supabase secret key.
- Gemini API key.
- Database password.
- Production access token.

Browser environment variables may contain only the Supabase URL and publishable key.
Gemini API key belongs only in Supabase Edge Function Secrets.

## Locked Decisions

- Guest login uses Supabase Anonymous Auth.
- Login is name plus room code; no email/password login.
- Maximum 7 active players.
- Supabase Realtime and Postgres are authoritative.
- AI-DM has full run authority within server validation.
- Gemini model is `gemini-3.5-flash-lite`.
- AI-DM output must use the structured action schema.
- AI-DM cannot create unknown floor, gimmick, enemy, loot, or shop IDs.
- Meta-currency is party-shared.
- Clearing each floor grants exactly 1 party shard.
- Wipe requires AI proposal plus host confirmation.
- Wipe resets temporary run state to Floor 1.
- Wipe preserves campaign memory and earned meta-currency.
- UI language is Indonesian.
- D&D terms remain explicit: HP, AC, Advantage, Disadvantage, initiative, checks,
  saves, combat, and dice.
- MVP rules cover checks, saves, combat, dice, HP, AC, and initiative.
- UI world is Parchment War Table.
- Mobile minimum touch target is 44px.

## Existing Implemented Features

### Authentication and Rooms

- Anonymous guest login.
- Create campaign room.
- Join with 8-character room code.
- Host membership role.
- Room member presence.
- Realtime roster.
- Realtime token movement.
- Maximum 7-player room limit.

### Character System

- One character record per player per room.
- Character name, class, level, species.
- HP, maximum HP, temporary HP.
- AC, initiative, speed, passive perception.
- Character sheet modal.
- Character updates broadcast by Realtime.
- Player owns and can edit only own character.

### Dice and Combat

- Dice pool: d4, d6, d8, d10, d12, d20, d100.
- Maximum 12 dice.
- Dice modifier.
- Advantage and Disadvantage with exactly one d20.
- Server-generated roll.
- Nat 20 and Nat 1 handling.
- HP increment/decrement RPC.
- Round event log.
- Dice tumble animation and visible result.

### AI-DM

- Supabase Edge Function: `ai-dm-turn`.
- Gemini action generation.
- Narration, story, dice, and floor action types.
- Server allowlist validation for floor IDs and catalog IDs.
- AI-DM event inserted into campaign log.
- Timeout and 400/JSON error handling.
- Host pause/resume and cancel turn controls via `ai_dm_room_state`.
- Turn state: idle, active, cancelling, cancelled, active request ID.
- Cancelled turns cannot apply late dice, floor, or narration mutations.

### Roguelite Run

- Active run per campaign.
- Current floor number.
- Floor template.
- Seed and temporary inventory.
- Temporary buffs.
- Party meta-currency.
- Server floor clearing.
- 1 shard per cleared floor.
- Wipe proposal.
- Host-confirmed wipe.
- Reset to Floor 1.
- Realtime run and currency state.

### Floor Catalog

- `floor_1`: Gudang Pelabuhan.
- `floor_2`: Lorong Guncang.
- `floor_boss`: Ruang Ranjau.
- Gimmicks: Flood Tide, Alarm Chain, Smuggler Mark.
- Enemies: dock ruffian, archer, construct, boss.
- Loot and shop IDs.
- AI-DM floor state stored in `run_floor_state`.

### Loot and Hub

- Free reward loot collection.
- 1-shard shop purchase.
- Temporary inventory.
- One 2-shard hub upgrade definition.
- Host-only hub purchase RPC.
- Temporary inventory cleared on wipe.

### Checkpoints

- Manual, round, and encounter checkpoint kinds.
- Host-only snapshot creation and restore.
- Snapshot stores room state and character sheets.
- Restore adds rollback event.

### UI

- Parchment War Table visual direction.
- Dark ink/parchment/brass palette.
- Lucide icons.
- Tactical board.
- Character strip.
- Dice tray.
- AI-DM action input.
- Round log.
- Character sheet modal.
- Mobile bottom navigation skeleton.

## Supabase Migrations

Run migrations in filename order:

1. `202612290001_grahang_foundation.sql`
2. `202612290002_auth_room_policies.sql`
3. `202612290003_guest_room_join_permission.sql`
4. `202612290004_realtime_members_and_tokens.sql`
5. `202612290005_room_characters.sql`
6. `202612290006_rules_dice_hp.sql`
7. `202612290007_checkpoints_rollbacks.sql`
8. `202612290008_roguelite_run_state.sql`
9. `202612290009_ai_floor_catalog.sql`
10. `202612290010_shop_loot_hub.sql`
11. `202612290011_ai_dm_pause_cancel.sql`
12. `202612290012_npc_roster.sql`

Migration folder:
`campaign-app/supabase/migrations`

Before new database changes:

1. Read existing migration files.
2. Preserve RLS.
3. Use an imperative migration only when there is no existing declarative schema.
4. Run migration once.
5. Run read-only SQL verification.
6. Run Supabase security advisors if CLI supports the project version.

Never expose `service_role` or secret keys in public client code.

## Edge Function

Local source:
`campaign-app/supabase/functions/ai-dm-turn/index.ts`

Production function name:
`ai-dm-turn`

Required Edge Function secret:

- `GEMINI_API_KEY`

Optional fallback secrets (used when Gemini fails or quota is exhausted):

- `OPENROUTER_API_KEY`
- `OPENROUTER_MODEL` (default `openrouter/free`)

Deploy command:

```powershell
cd "D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app"
npx supabase login
npx supabase link --project-ref kuhwxfyqmaeytlktenab
npx supabase functions deploy ai-dm-turn --remote=kuhwxfyqmaeytlktenab --yes
```

Do not print or store the Gemini key in the app or migration files.

## Local Commands

Install dependencies:

```powershell
cd "D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app"
npm install
```

Build:

```powershell
npm run build
```

Lint:

```powershell
npm run lint
```

Development server:

```powershell
npm run dev -- --host 127.0.0.1
```

Preview:

```powershell
http://127.0.0.1:5173
```

## Supabase Dashboard Requirements

Enable:

- Anonymous Sign-ins.
- Realtime publication for current tables.
- Edge Function Secret `GEMINI_API_KEY` (optional fallback: `OPENROUTER_API_KEY`).

Verify project URL and publishable key in `.env`:

```text
VITE_SUPABASE_URL
VITE_SUPABASE_PUBLISHABLE_KEY
```

Do not change to a secret key or `service_role` key.

## Remaining Work

Prioritize in this order.

### 1. AI-DM Pause and Cancel (implemented; migration 011 applied and `ai-dm-turn` deployed on 2026-12-29)

Add server-side run state for:

- paused;
- active turn;
- cancellation request;
- cancelled turn;
- active request ID.

Requirements:

- Host can pause AI-DM.
- Host can cancel active AI-DM turn.
- Gemini request timeout still returns a safe response.
- UI reports paused/cancelling/cancelled status.
- Cancelled turn cannot apply a late state mutation.

### 2. Pause and Reconnect Handling (implemented at UI level; retest reconnect state in browser)

Add room presence for:

- connected;
- disconnected;
- reconnecting;
- active tab.

On reconnect:

- re-read room state;
- re-read active run;
- re-read character;
- re-read pending wipe proposal;
- re-read checkpoint list;
- restore subscriptions.

### 3. Mobile UX (Parchment tabs present; needs final browser verification) (tab isolation and safe-area implemented on 2026-12-29; mobile widths not yet checked in a browser)

Complete mobile behavior:

- Peta tab shows tactical board.
- Party tab shows active player and character card.
- Dice tab shows dice tray only.
- Log tab shows round/AI-DM log.
- Bottom navigation fixed with safe-area spacing.
- No horizontal overflow.
- 44px minimum touch targets.
- Bottom nav must not cover content.
- Sheet and dice tray remain usable on 360px.

Test widths:

- 360px
- 375px
- 768px
- 1024px
- 1440px

### 4. NPC Roster (implemented; migration 012 applied and Edge Function redeployed)

Add server table or use an existing structured state table for NPCs.

Required fields:

- id;
- run_id or room_id;
- name;
- type;
- AC;
- HP;
- max HP;
- discovered;
- reveal state;
- coordinate;
- disposition;
- notes.

AI-DM may propose NPC IDs and positions only through server-allowed actions.
Host may reveal/hide NPC.
Players see discovered NPC only unless the host reveals hidden NPC.

### 5. Host and Emergency Controls

Add:

- emergency stop AI;
- pause AI;
- cancel active turn;
- reset/reconnect state;
- reveal/hide NPC;
- restore checkpoint;
- confirm wipe.

Every control must be host-only server-side.

### 6. Roguelite Inventory and Hub

Finish:

- temporary item effects;
- duplicate loot prevention;
- wipe inventory reset;
- permanent hub upgrade purchase;
- first-wipe narrative recovery upgrade effect;
- shop stock removal after purchase;
- 2-shard hub upgrade test.

### 7. AI-DM Run Control

Extend Gemini function for:

- floor generation;
- shop generation;
- encounter generation;
- NPC proposal;
- story consequence;
- wipe proposal;
- replay of campaign memory.

AI-DM must not mutate arbitrary database fields.
AI-DM action types must stay on the server allowlist.

### 8. Campaign Memory

Implement UI and RPC for:

- lore flags;
- NPC memories;
- faction shifts;
- meta-currency.

Wipe must preserve these values.

### 9. Security Verification

Test:

- anonymous user cannot modify another player's character;
- only host can host-only RPC;
- player cannot read hidden NPC state;
- player cannot create a host room action;
- unknown loot/floor/gimmick/enemy IDs are rejected;
- stale revision mutation is rejected;
- duplicate floor clear cannot pay twice;
- duplicate hub purchase is rejected;
- duplicate wipe confirm is rejected;
- service role key is absent from browser.

Run Supabase advisors and security review after SQL changes.

### 10. Deployment

Before production:

- set production publishable key;
- configure production redirect/auth settings;
- deploy Vite build;
- deploy Edge Function;
- configure environment variables;
- test HTTPS Realtime;
- test 7-player room;
- test mobile WebView;
- test reconnect;
- test provider failure fallback;

## Automated Tests

Add Playwright only after core UI stabilizes.

Minimum tests:

1. anonymous guest enters.
2. host creates room.
3. second guest joins room.
4. two players appear in roster.
5. player edits own character.
6. player cannot edit another character.
7. d20 roll creates event.
8. HP change updates character.
9. start run creates Floor 1.
10. clear floor advances and pays one shard once.
11. duplicate floor clear cannot pay twice.
12. wipe proposal waits for host.
13. confirmed wipe resets run to Floor 1.
14. AI-DM turn creates narration event.
15. unknown AI floor ID is rejected.
16. reconnect rehydrates room state.
17. mobile 360px has no horizontal overflow.

## UI Verification

Before any UI is considered complete:

1. Run `npm run build`.
2. Run `npm run lint`.
3. Run the Impeccable detector on changed UI files.
4. Capture 1440px desktop.
5. Capture 360px mobile.
6. Exercise map, party, dice, AI-DM, log, sheet, and room controls.
7. Check loading, empty, disabled, error, and confirmation states.
8. Check reduced-motion behavior.
9. Check keyboard focus.
10. Check 44px touch targets.
11. Check no horizontal scroll.

## Recommended Next Step

Do not start all remaining work at once.

Next implementation slice:

1. Browser-verify mobile and reconnect recovery.
2. NPC roster browser test.
3. Supabase advisor/security review.

Do not change product truth, rogue persistence, AI authority, or Parchment War Table
direction without explicit user approval.

## Handoff Rule for Next Agent

Before editing:

- Read this file.
- Read `PRODUCT.md`.
- Read `DESIGN.md`.
- Inspect existing code and migrations.
- Verify which migrations run successfully.
- Make the smallest next slice.
- Do not invent features outside the remaining work list.
- Do not silently replace locked decisions.
- Build and lint after UI or logic changes.
- Report exact files changed and exact unverified items.

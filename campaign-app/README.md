# Grahang Campaign App

React + Vite + TypeScript foundation for the Grahang AI-DM campaign website.

## Setup

```powershell
npm install
Copy-Item .env.example .env
npm run dev
```

Isi `.env` dengan Supabase publishable key dan project URL.
Jangan menaruh secret atau `service_role` key di browser.

## Scripts

- `npm run dev` membuka development server.
- `npm run build` membuat production build.
- `npm run lint` menjalankan Oxlint.

## Status

Phase 0 foundation only:

- React TypeScript project.
- Supabase client guard.
- Campaign board shell.
- Player strip.
- Dice tray shell.
- AI-DM action and Story Log shell.
- Responsive desktop/mobile layout.

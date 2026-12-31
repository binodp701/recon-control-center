# Reconciliation Control Center

A web-based Reconciliation Control Center comparing internal ledger balances against external partner statements, backed by **Supabase** (PostgreSQL + Auth + RLS).

## Features
- **Executive Summary**: Multi-currency KPI cards, partner-type filtering, search, CSV export, and variance drill-down.
- **Unmatched Exceptions**: Track `INTERNAL_ONLY`, `EXTERNAL_ONLY`, and `AMOUNT_MISMATCH` items, edit investigation notes, and resolve exceptions.
- **Daily Balance History**: Cumulative 7-day SVG comparison chart and daily closing status table.
- **Supabase Integration**: Live PostgreSQL tables (`partners`, `daily_external_balances`, `reconciliation_exceptions`), SQL views (`v_partner_summary`, `v_daily_balance_history`), Row Level Security, and email/password authentication.

## Database Setup
SQL scripts are in `supabase/`:
1. `supabase/01_schema.sql` — Tables, constraints, triggers, views, and RLS policies.
2. `supabase/02_seed.sql` — Demo seed dataset.

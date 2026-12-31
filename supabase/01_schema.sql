-- ============================================================================
-- Reconciliation Control Center — Supabase (PostgreSQL) Schema
-- Run this first in Supabase SQL Editor.
-- ============================================================================

create extension if not exists pgcrypto;

-- ----------------------------------------------------------------------------
-- 1. TABLES
-- ----------------------------------------------------------------------------

create table if not exists public.partners (
  id text primary key,
  name text not null,
  partner_type text not null check (
    partner_type in (
      'Virtual Account',
      'Domestic CMS',
      'Payout Network',
      'FX Settlement'
    )
  ),
  corridor text not null default '',
  currency char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  opening_balance numeric(18, 2) not null default 0.00,
  opening_balance_date date not null default '2026-12-23',
  external_balance numeric(18, 2) not null default 0.00,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.daily_external_balances (
  id uuid primary key default gen_random_uuid(),
  partner_id text not null references public.partners(id) on delete cascade,
  balance_date date not null,
  daily_external_total numeric(18, 2) not null default 0.00,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint uq_daily_external_partner_date unique (partner_id, balance_date)
);

create table if not exists public.reconciliation_exceptions (
  id uuid primary key default gen_random_uuid(),
  partner_id text not null references public.partners(id) on delete cascade,
  txn_date date not null,
  ref_no text not null,
  exception_type text not null check (
    exception_type in ('INTERNAL_ONLY', 'EXTERNAL_ONLY', 'AMOUNT_MISMATCH')
  ),
  internal_amount numeric(18, 2) not null default 0.00,
  external_amount numeric(18, 2) not null default 0.00,
  diff numeric(18, 2) generated always as (internal_amount - external_amount) stored,
  owner text not null default 'Recon Ops',
  notes text not null default '',
  status text not null default 'OPEN' check (status in ('OPEN', 'RESOLVED')),
  resolved_at timestamptz,
  resolved_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_non_zero_variance check (abs(internal_amount - external_amount) >= 0.01),
  constraint chk_type_amounts check (
    (exception_type = 'INTERNAL_ONLY' and external_amount = 0)
    or (exception_type = 'EXTERNAL_ONLY' and internal_amount = 0)
    or (exception_type = 'AMOUNT_MISMATCH')
  )
);

-- ----------------------------------------------------------------------------
-- 2. INDEXES
-- ----------------------------------------------------------------------------

create index if not exists idx_partners_type_active
  on public.partners (partner_type, is_active);

create index if not exists idx_daily_external_partner_date
  on public.daily_external_balances (partner_id, balance_date);

create index if not exists idx_exceptions_partner_status_date
  on public.reconciliation_exceptions (partner_id, status, txn_date);

create index if not exists idx_exceptions_status_type
  on public.reconciliation_exceptions (status, exception_type);

create index if not exists idx_exceptions_ref_no
  on public.reconciliation_exceptions (ref_no);

-- ----------------------------------------------------------------------------
-- 3. TRIGGERS (updated_at & resolved_at)
-- ----------------------------------------------------------------------------

create or replace function public.handle_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create or replace function public.handle_exception_resolution()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status = 'RESOLVED' and (tg_op = 'INSERT' or old.status is distinct from 'RESOLVED') then
    new.resolved_at = coalesce(new.resolved_at, now());
    new.resolved_by = coalesce(new.resolved_by, (select auth.uid()));
  elsif new.status = 'OPEN' then
    new.resolved_at = null;
    new.resolved_by = null;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_partners_updated_at on public.partners;
create trigger trg_partners_updated_at
  before update on public.partners
  for each row execute function public.handle_updated_at();

drop trigger if exists trg_daily_external_updated_at on public.daily_external_balances;
create trigger trg_daily_external_updated_at
  before update on public.daily_external_balances
  for each row execute function public.handle_updated_at();

drop trigger if exists trg_exceptions_updated_at on public.reconciliation_exceptions;
create trigger trg_exceptions_updated_at
  before update on public.reconciliation_exceptions
  for each row execute function public.handle_updated_at();

drop trigger if exists trg_exceptions_resolution on public.reconciliation_exceptions;
create trigger trg_exceptions_resolution
  before insert or update on public.reconciliation_exceptions
  for each row execute function public.handle_exception_resolution();

-- ----------------------------------------------------------------------------
-- 4. VIEWS (Executive Summary & Daily Balance History)
-- ----------------------------------------------------------------------------

create or replace view public.v_partner_summary
with (security_invoker = true) as
with open_exc as (
  select
    partner_id,
    count(*)::int as open_count,
    coalesce(sum(diff), 0)::numeric(18, 2) as variance,
    min(txn_date) as oldest_open_date
  from public.reconciliation_exceptions
  where status = 'OPEN'
  group by partner_id
)
select
  p.id,
  p.name,
  p.partner_type,
  p.corridor,
  p.currency,
  (p.external_balance + coalesce(o.variance, 0))::numeric(18, 2) as internal_balance,
  p.external_balance,
  coalesce(o.variance, 0)::numeric(18, 2) as variance,
  coalesce(o.open_count, 0) as open_count,
  case
    when o.oldest_open_date is not null then (o.oldest_open_date - interval '1 day')::date
    else current_date
  end as matched_until,
  (coalesce(o.open_count, 0) = 0 and abs(coalesce(o.variance, 0)) < 0.01) as is_matched
from public.partners p
left join open_exc o on o.partner_id = p.id
where p.is_active = true;

create or replace view public.v_daily_balance_history
with (security_invoker = true) as
with all_dates as (
  select partner_id, balance_date as dt from public.daily_external_balances
  union
  select partner_id, txn_date as dt
  from public.reconciliation_exceptions
  where status = 'OPEN'
),
daily_exc as (
  select
    partner_id,
    txn_date as dt,
    count(*)::int as open_count,
    coalesce(sum(diff), 0)::numeric(18, 2) as daily_variance
  from public.reconciliation_exceptions
  where status = 'OPEN'
  group by partner_id, txn_date
),
daily_joined as (
  select
    p.id as partner_id,
    p.name as partner_name,
    p.currency,
    p.opening_balance,
    d.dt as balance_date,
    coalesce(deb.daily_external_total, 0)::numeric(18, 2) as daily_external,
    coalesce(de.daily_variance, 0)::numeric(18, 2) as daily_variance,
    (coalesce(deb.daily_external_total, 0) + coalesce(de.daily_variance, 0))::numeric(18, 2) as daily_internal,
    coalesce(de.open_count, 0) as open_count
  from all_dates d
  join public.partners p on p.id = d.partner_id
  left join public.daily_external_balances deb
    on deb.partner_id = d.partner_id and deb.balance_date = d.dt
  left join daily_exc de
    on de.partner_id = d.partner_id and de.dt = d.dt
)
select
  partner_id,
  partner_name,
  currency,
  balance_date,
  daily_internal,
  daily_external,
  (
    opening_balance
    + sum(daily_internal) over (partition by partner_id order by balance_date rows between unbounded preceding and current row)
  )::numeric(18, 2) as running_internal,
  (
    opening_balance
    + sum(daily_external) over (partition by partner_id order by balance_date rows between unbounded preceding and current row)
  )::numeric(18, 2) as running_external,
  daily_variance,
  open_count,
  case
    when open_count = 0 and abs(daily_variance) < 0.01 then 'CLOSED'
    else 'OPEN'
  end as day_status
from daily_joined;

-- ----------------------------------------------------------------------------
-- 5. ROW LEVEL SECURITY (RLS) & DATA API GRANTS
-- ----------------------------------------------------------------------------

alter table public.partners enable row level security;
alter table public.daily_external_balances enable row level security;
alter table public.reconciliation_exceptions enable row level security;

grant usage on schema public to authenticated;
grant select, insert, update, delete on public.partners to authenticated;
grant select, insert, update, delete on public.daily_external_balances to authenticated;
grant select, insert, update, delete on public.reconciliation_exceptions to authenticated;
grant select on public.v_partner_summary to authenticated;
grant select on public.v_daily_balance_history to authenticated;

-- Authenticated (non-anonymous) team members can read and manage reconciliation records.
-- Tighten by org_id / role claim if you add multi-tenant auth later.
drop policy if exists "Authenticated select partners" on public.partners;
create policy "Authenticated select partners"
  on public.partners for select
  to authenticated
  using ((select auth.uid()) is not null);

drop policy if exists "Authenticated insert partners" on public.partners;
create policy "Authenticated insert partners"
  on public.partners for insert
  to authenticated
  with check ((select auth.uid()) is not null);

drop policy if exists "Authenticated update partners" on public.partners;
create policy "Authenticated update partners"
  on public.partners for update
  to authenticated
  using ((select auth.uid()) is not null)
  with check ((select auth.uid()) is not null);

drop policy if exists "Authenticated delete partners" on public.partners;
create policy "Authenticated delete partners"
  on public.partners for delete
  to authenticated
  using ((select auth.uid()) is not null);

drop policy if exists "Authenticated select daily_external_balances" on public.daily_external_balances;
create policy "Authenticated select daily_external_balances"
  on public.daily_external_balances for select
  to authenticated
  using ((select auth.uid()) is not null);

drop policy if exists "Authenticated insert daily_external_balances" on public.daily_external_balances;
create policy "Authenticated insert daily_external_balances"
  on public.daily_external_balances for insert
  to authenticated
  with check ((select auth.uid()) is not null);

drop policy if exists "Authenticated update daily_external_balances" on public.daily_external_balances;
create policy "Authenticated update daily_external_balances"
  on public.daily_external_balances for update
  to authenticated
  using ((select auth.uid()) is not null)
  with check ((select auth.uid()) is not null);

drop policy if exists "Authenticated delete daily_external_balances" on public.daily_external_balances;
create policy "Authenticated delete daily_external_balances"
  on public.daily_external_balances for delete
  to authenticated
  using ((select auth.uid()) is not null);

drop policy if exists "Authenticated select reconciliation_exceptions" on public.reconciliation_exceptions;
create policy "Authenticated select reconciliation_exceptions"
  on public.reconciliation_exceptions for select
  to authenticated
  using ((select auth.uid()) is not null);

drop policy if exists "Authenticated insert reconciliation_exceptions" on public.reconciliation_exceptions;
create policy "Authenticated insert reconciliation_exceptions"
  on public.reconciliation_exceptions for insert
  to authenticated
  with check ((select auth.uid()) is not null);

drop policy if exists "Authenticated update reconciliation_exceptions" on public.reconciliation_exceptions;
create policy "Authenticated update reconciliation_exceptions"
  on public.reconciliation_exceptions for update
  to authenticated
  using ((select auth.uid()) is not null)
  with check ((select auth.uid()) is not null);

drop policy if exists "Authenticated delete reconciliation_exceptions" on public.reconciliation_exceptions;
create policy "Authenticated delete reconciliation_exceptions"
  on public.reconciliation_exceptions for delete
  to authenticated
  using ((select auth.uid()) is not null);

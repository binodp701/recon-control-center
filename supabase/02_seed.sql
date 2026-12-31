-- ============================================================================
-- Reconciliation Control Center — Demo Seed Data
-- Run this after 01_schema.sql in Supabase SQL Editor.
-- Safe to re-run (uses ON CONFLICT DO NOTHING).
-- ============================================================================

insert into public.partners (
  id, name, partner_type, corridor, currency,
  opening_balance, opening_balance_date, external_balance
)
values
  ('SHB', 'Shinhan Bank VAS',  'Virtual Account', 'KR Virtual Account', 'USD', 1052100.00, '2026-12-23', 1245600.00),
  ('KJB', 'Kwangju Bank CMS1', 'Domestic CMS',    'KR Domestic CMS',    'USD',  548800.00, '2026-12-23',  642300.00),
  ('THU', 'Thunes SEA',        'Payout Network',  'SEA Payout Network', 'USD',  264150.00, '2026-12-23',  318450.00),
  ('KEB', 'KEB Hana Bank',     'FX Settlement',   'KR FX Settlement',   'USD',  829200.00, '2026-12-23',  985200.00),
  ('JBB', 'Jeonbuk Bank VA',   'Virtual Account', 'KR Virtual Account', 'USD',  344300.00, '2026-12-23',  412800.00)
on conflict (id) do nothing;

insert into public.daily_external_balances (partner_id, balance_date, daily_external_total)
values
  -- Shinhan Bank VAS
  ('SHB', '2026-12-24', 24000.00), ('SHB', '2026-12-25', 19500.00), ('SHB', '2026-12-26', 31000.00),
  ('SHB', '2026-12-27', 28500.00), ('SHB', '2026-12-28', 33000.00), ('SHB', '2026-12-29', 29500.00),
  ('SHB', '2026-12-30', 28000.00),
  -- Kwangju Bank CMS1
  ('KJB', '2026-12-24', 12500.00), ('KJB', '2026-12-25', 11000.00), ('KJB', '2026-12-26', 14000.00),
  ('KJB', '2026-12-27', 13500.00), ('KJB', '2026-12-28', 15000.00), ('KJB', '2026-12-29', 14500.00),
  ('KJB', '2026-12-30', 13000.00),
  -- Thunes SEA
  ('THU', '2026-12-24',  6800.00), ('THU', '2026-12-25',  7200.00), ('THU', '2026-12-26',  8100.00),
  ('THU', '2026-12-27',  7900.00), ('THU', '2026-12-28',  8500.00), ('THU', '2026-12-29',  7800.00),
  ('THU', '2026-12-30',  8000.00),
  -- KEB Hana Bank
  ('KEB', '2026-12-24', 21000.00), ('KEB', '2026-12-25', 20000.00), ('KEB', '2026-12-26', 24000.00),
  ('KEB', '2026-12-27', 22000.00), ('KEB', '2026-12-28', 23500.00), ('KEB', '2026-12-29', 23000.00),
  ('KEB', '2026-12-30', 22500.00),
  -- Jeonbuk Bank VA
  ('JBB', '2026-12-24',  8500.00), ('JBB', '2026-12-25',  9000.00), ('JBB', '2026-12-26', 10200.00),
  ('JBB', '2026-12-27',  9800.00), ('JBB', '2026-12-28', 10500.00), ('JBB', '2026-12-29', 10100.00),
  ('JBB', '2026-12-30', 10400.00)
on conflict (partner_id, balance_date) do nothing;

insert into public.reconciliation_exceptions (
  partner_id, txn_date, ref_no, exception_type,
  internal_amount, external_amount, owner, notes, status
)
select * from (
  values
    ('SHB', date '2026-12-28', 'SHB-20261228-88412',   'INTERNAL_ONLY',   12450.00,    0.00, 'Recon Ops',  'Outbound batch posted after bank cutoff; expected on Dec 31 statement.', 'OPEN'),
    ('SHB', date '2026-12-29', 'SHB-20261229-91044',   'AMOUNT_MISMATCH',  8200.00, 7950.00, 'FX Team',    'Possible correspondent fee deduction not yet booked in ERP.',             'OPEN'),
    ('KJB', date '2026-12-29', 'KJB-CMS-20261229-047', 'EXTERNAL_ONLY',       0.00, 3400.00, 'Treasury',   'Direct CMS credit received without matching virtual account reference.',   'OPEN'),
    ('KJB', date '2026-12-30', 'KJB-CMS-20261230-112', 'INTERNAL_ONLY',    1850.00,    0.00, 'Recon Ops',  'T+0 settlement pending confirmation from Kwangju Bank.',                  'OPEN'),
    ('THU', date '2026-12-30', 'THU-SEA-7782910',      'AMOUNT_MISMATCH',  4500.00, 4280.00, 'Payout Ops', 'FX spread variance between quoted rate and partner settlement rate.',     'OPEN')
) as v(partner_id, txn_date, ref_no, exception_type, internal_amount, external_amount, owner, notes, status)
where not exists (
  select 1 from public.reconciliation_exceptions e where e.ref_no = v.ref_no
);

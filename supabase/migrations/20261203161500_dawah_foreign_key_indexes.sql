-- Add covering indexes for foreign keys reported by Supabase performance advisor.
-- These are additive and safe to apply repeatedly.
create index if not exists dawah_reconciliation_log_slot_run_id_idx
  on private.dawah_reconciliation_log(slot_run_id);

create index if not exists dawah_source_staging_reviewed_by_idx
  on public.dawah_source_staging(reviewed_by);

create index if not exists dawah_hadith_source_staging_reviewed_by_idx
  on public.dawah_hadith_source_staging(reviewed_by);

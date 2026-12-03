-- Public visitors only need to read rows that pass the published-content RLS policy.
-- Remove unnecessary write privileges from browser roles.
revoke insert, update, delete, truncate, references, trigger
  on table public.dawah_public_content
  from anon, authenticated;

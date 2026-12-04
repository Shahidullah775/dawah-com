create or replace function public.dawah_story_automation_enabled()
returns boolean
language sql
security definer
set search_path = private, pg_temp
as $$
  select coalesce(
    (select automation_enabled from private.dawah_settings where id = 1),
    false
  );
$$;

revoke all on function public.dawah_story_automation_enabled() from public, anon, authenticated;
grant execute on function public.dawah_story_automation_enabled() to service_role;

comment on function public.dawah_story_automation_enabled() is 'Read-only gate for story publishing; respects the global Dawah automation switch.';
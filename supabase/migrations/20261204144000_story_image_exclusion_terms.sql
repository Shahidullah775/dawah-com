alter table public.dawah_story_library
  add column if not exists image_exclude_terms text[] not null default '{}';

comment on column public.dawah_story_library.image_exclude_terms is 'Terms that must not appear in image source metadata for a story photo candidate.';

update public.dawah_story_library
set image_exclude_terms = case story_no
  when 2 then array['statue','deity','god','idol','temple']
  when 3 then array['diagram','graph','chart','formation model','video']
  when 4 then array['tawaf','diagram','map','illustration','drawing','pilgrims','kaaba','oryx','antelope','wildlife','flower','blossom','animal']
  when 9 then array['graffiti','bridge','street sign','indian land']
  when 10 then array['museum','sculpture','art installation','gallery','modern art','roman','palace','modern wall','concrete wall','brick wall']
  when 11 then array['boat','fish','euphrates','river boat']
  when 13 then array['turtle','tortoise','reptile','car','racing','indianapolis','nascar']
  when 16 then array['rome','roman','lateran','vatican','italy']
  when 17 then array['fish','dried','market','dried market']
  else image_exclude_terms end,
updated_at = now()
where story_no in (2,3,4,9,10,11,13,16,17);
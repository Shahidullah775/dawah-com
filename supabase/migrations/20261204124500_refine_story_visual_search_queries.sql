update public.dawah_story_library
set image_search_query = case story_no
  when 6 then 'empty ancient palace doorway with soft morning light and a quiet courtyard, no people, symbolic architectural photography'
  when 20 then 'quiet garden with an olive tree, stone bench and warm daylight, no people, reflective nature photography'
  when 28 then 'three worn travel satchels beside an old desert well beneath a starry sky, no people, symbolic documentary photography'
  else image_search_query
end,
updated_at = now()
where story_no in (6,20,28);
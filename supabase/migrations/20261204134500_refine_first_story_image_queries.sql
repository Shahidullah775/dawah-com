update public.dawah_story_library
set image_search_query = case story_no
  when 1 then 'ancient Mesopotamian stone relief sculpture museum'
  when 2 then 'bonfire flames at night'
  else image_search_query
end,
card_status = case when story_no in (1,2) and card_image_path is null then 'not_started' else card_status end,
publish_error = case when story_no in (1,2) and card_image_path is null then null else publish_error end,
updated_at = now()
where story_no in (1,2);
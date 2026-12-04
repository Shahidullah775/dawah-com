update public.dawah_story_library
set image_search_query = case story_no
  when 1 then 'ancient statue'
  when 2 then 'bonfire flames at night'
  when 3 then 'four birds flying in a blue sky'
  when 4 then 'desert spring water well rocky valley'
  else image_search_query
end,
card_visual_brief = case story_no
  when 3 then 'নীল আকাশে চারটি পাখির প্রতীকী উড্ডয়ন; কোনো মানব অবয়ব নয়।'
  when 4 then 'মরুভূমির নির্জন কূপ ও স্বচ্ছ পানির ঝরনা; কোনো মানব অবয়ব নয়।'
  else card_visual_brief
end,
card_status = case when story_no in (1,2,3,4) and card_image_path is null then 'not_started' else card_status end,
publish_error = case when story_no in (1,2,3,4) and card_image_path is null then null else publish_error end,
updated_at = now()
where story_no in (1,2,3,4);
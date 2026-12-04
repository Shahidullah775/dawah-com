update public.dawah_story_library
set title_bn = case story_no
  when 1 then 'মূর্তিপূজার বিরুদ্ধে ইবরাহিম (আ.)-এর যুক্তি'
  when 4 then 'হাজেরা ও জমজমের ঘটনা'
  when 23 then 'অগ্নিখন্দকের মুমিনদের ঈমান'
  when 29 then 'কিশোরের ঈমান ও জালিম রাজার পরিণতি'
  else title_bn end,
story_text_bn = case story_no
  when 22 then 'সমুদ্রতীরের এক জনপদের মানুষকে শনিবারে মাছ শিকার না করার নির্দেশ দেওয়া হয়েছিল। কুরআনে বর্ণিত আছে, পরীক্ষার সময় শনিবারে মাছ বেশি দেখা দিত। একদল নিষেধ অমান্য করে, আর অন্যরা তাদের সতর্ক করে। শেষ পর্যন্ত অবাধ্যদের শাস্তির কথা কুরআনে এসেছে।'
  when 23 then 'সূরা আল-বুরুজে আসহাবুল উখদুদের—অগ্নিখন্দকের অধিবাসীদের—কথা এসেছে। তারা মুমিনদের আগুনের খন্দকে শাস্তি দিয়েছিল এবং নিজেরা সেই ঘটনার সাক্ষী ছিল। কুরআন নির্যাতিত মুমিনদের ঈমানের দৃঢ়তা ও জালিমদের অপরাধ তুলে ধরে।'
  else story_text_bn end,
card_hook_bn = case story_no
  when 23 then 'আগুনের খন্দক ঘিরে জুলুম—তবু মুমিনদের ঈমান ছিল অবিচল।'
  when 29 then 'এক কিশোরের ঈমানের দৃঢ়তা রাজার জুলুমের সামনে সত্যকে প্রকাশ করল।'
  else card_hook_bn end,
card_visual_brief = case story_no
  when 6 then 'প্রাচীন প্রাসাদের খোলা দরজা ও সকালের আলো; কোনো মানব অবয়ব নয়।'
  when 23 then 'দূর থেকে দেখা প্রাচীন অগ্নিখন্দকের আলো; কোনো মানুষ, দেহাবয়ব বা সহিংসতার দৃশ্য নয়।'
  when 28 then 'চাঁদের আলোয় মরুভূমির প্রান্তে উট, গরু ও ভেড়ার প্রতীকী দৃশ্য; কোনো মানব অবয়ব নয়।'
  when 29 then 'প্রাচীন রাজদরবারের খালি সিংহাসন ও দূরের তেলের প্রদীপ; কোনো মানব অবয়ব নয়।'
  else card_visual_brief end,
image_search_query = case story_no
  when 28 then 'camel, cow and sheep together near a quiet desert oasis under a calm moonlit sky, no people, symbolic pastoral photography'
  else image_search_query end,
updated_at = now()
where story_no in (1,4,6,22,23,28,29);
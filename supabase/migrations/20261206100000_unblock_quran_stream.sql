-- Unblock the Quran stream without skipping any ayah, and let Hadith slots skip an unavailable item.
-- 1) Quran no longer requires a secondary translation (explanation_one). When it is absent, comment #1 carries the
--    Arabic text + source links + Tanzil credit (owner decision). When present, the previous two-comment format is kept.
-- 2) Al-Fatiha 5 was missing from the queue (a legacy Al-Kahf 10 one-off occupied sequence 5). The legacy row is
--    moved to sequence 6238 (kept, not deleted) and Al-Fatiha 5 is restored verbatim from the staged QuranEnc source.
-- 3) Hadith slots advance to the next claimable approved item when the expected one cannot be published.
-- All function edits are exact-text replacements with assertions; the migration aborts if any anchor is missing.

do $mig$
declare
  v text;
  v_old text;
  v_new text;
begin
  -- A. claim: Quran does not need explanation_one; Hadith skip-ahead -------------------------------------------
  v := pg_get_functiondef('private.dawah_claim_next_content(text)'::regprocedure);

  v_old := $a$    and (q.content_type <> 'quran' OR nullif(pg_catalog.btrim(q.explanation_one),'') IS NOT NULL)
$a$;
  if position(v_old in v) = 0 then raise exception 'anchor claim-1 missing'; end if;
  v := replace(v, v_old, '');

  v_old := E'  v_new_run_id uuid;\nbegin\n';
  if position(v_old in v) = 0 then raise exception 'anchor claim-2 missing'; end if;
  v := replace(v, v_old, E'  v_new_run_id uuid;\n  v_skip integer;\nbegin\n');

  v_old := E'  select * into v_item\n  from private.dawah_content_queue q\n  where q.source_name = v_slot.source_name\n';
  if position(v_old in v) = 0 then raise exception 'anchor claim-3 missing'; end if;
  v_new := $a$  -- Hadith only: if the expected hadith is not publishable, advance to the next approved item that is.
  if v_slot.content_type = 'hadith' then
    select min(q3.sequence_no) into v_skip
    from private.dawah_content_queue q3
    where q3.source_name = v_slot.source_name
      and q3.sequence_no > v_slot.next_sequence
      and q3.status in ('approved', 'scheduled')
      and q3.worker_claim_token is null
      and q3.reviewed_at is not null
      and (q3.reviewed_by is not null OR q3.review_method = 'automated_source_verified')
      and q3.arabic_source_verified IS TRUE
      and nullif(pg_catalog.btrim(q3.arabic_source_evidence_url),'') IS NOT NULL
      and nullif(pg_catalog.btrim(q3.explanation_one),'') IS NOT NULL
      and nullif(pg_catalog.btrim(q3.explanation_two),'') IS NOT NULL
      and nullif(pg_catalog.btrim(q3.translation_source),'') IS NOT NULL
      and exists (select 1 from private.dawah_photocards c where c.content_id = q3.id and c.status = 'approved')
      and not exists (
        select 1 from private.dawah_content_queue q4
        where q4.source_name = v_slot.source_name and q4.sequence_no = v_slot.next_sequence
          and q4.status in ('approved', 'scheduled')
          and (q4.reviewed_by is not null OR q4.review_method = 'automated_source_verified')
          and q4.reviewed_at is not null
          and q4.arabic_source_verified IS TRUE
          and nullif(pg_catalog.btrim(q4.explanation_one),'') IS NOT NULL
          and nullif(pg_catalog.btrim(q4.explanation_two),'') IS NOT NULL
          and exists (select 1 from private.dawah_photocards c2 where c2.content_id = q4.id and c2.status = 'approved')
      );
    if v_skip is not null then
      update public.autopost_slots set next_sequence = v_skip, updated_at = v_now where id = p_slot_id;
      v_slot.next_sequence := v_skip;
    end if;
  end if;

$a$;
  v := replace(v, v_old, v_new || v_old);
  execute v;

  -- B. card pending list: Quran without explanation_one ---------------------------------------------------------
  v := pg_get_functiondef('public.dawah_auto_card_pending(integer)'::regprocedure);
  v_old := $a$          AND q0.arabic_source_sha256='ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af'
          AND nullif(pg_catalog.btrim(q0.explanation_one),'') IS NOT NULL
$a$;
  if position(v_old in v) = 0 then raise exception 'anchor pending-1 missing'; end if;
  v := replace(v, v_old, E'          AND q0.arabic_source_sha256=''ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af''\n');
  execute v;

  -- C. card commit: Quran without explanation_one --------------------------------------------------------------
  v := pg_get_functiondef('public.dawah_auto_card_commit(uuid,text,text,text,jsonb)'::regprocedure);
  v_old := $a$     OR (v_q.content_type='quran' AND nullif(pg_catalog.btrim(v_q.explanation_one),'') IS NULL)
$a$;
  if position(v_old in v) = 0 then raise exception 'anchor commit-1 missing'; end if;
  v := replace(v, v_old, '');
  execute v;

  -- D. confirm publish: Arabic + links comment when no secondary translation --------------------------------
  v := pg_get_functiondef('private.dawah_confirm_publish_core(uuid,text,text)'::regprocedure);
  v_old := $a$    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one,'')), '') IS NULL THEN
      RAISE EXCEPTION 'The second Quran translation for the comments is required';
    END IF;
    v_comments := ARRAY[
$a$;
  if position(v_old in v) = 0 then raise exception 'anchor confirm-1 missing'; end if;
  v_new := $a$    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one,'')), '') IS NULL THEN
      v_comments := ARRAY[
        pg_catalog.concat_ws(E'\n\n',
          'আরবি মূল পাঠ:' || E'\n' || q.arabic_text,
          'আয়াতের তথ্য: ' || v_ayah_url,
          CASE WHEN coalesce(array_length(q.source_links,1),0)>0
            THEN 'অতিরিক্ত নির্ভরযোগ্য উৎস:' || E'\n' || pg_catalog.array_to_string(q.source_links,E'\n')
            ELSE NULL END,
          CASE WHEN nullif(q.footnotes,'') IS NOT NULL
            THEN 'মূল উৎসের পাদটীকা:' || E'\n' || q.footnotes ELSE NULL END,
          'আরবি মূল পাঠ: Tanzil Project (Uthmani 1.1) — https://tanzil.net/',
          'বাংলা মূল অনুবাদের উৎস: ' || q.translation_source,
          E'PLEASE DO NOT REMOVE OR CHANGE THIS COPYRIGHT BLOCK\n\nTanzil Quran Text (Uthmani, Version 1.1)\nCopyright (C) 2007-2026 Tanzil Project\nLicense: Creative Commons Attribution 3.0\n\nTERMS OF USE:\n- Permission is granted to copy and distribute verbatim copies of this text, but CHANGING IT IS NOT ALLOWED.\n- This Quran text can be used in any website or application, provided that its source (Tanzil Project) is clearly indicated, and a link is made to tanzil.net to enable users to keep track of changes.\n- This copyright notice shall be included in all verbatim copies of the text, and shall be reproduced appropriately in all files derived from or containing substantial portion of this text.\n- Please check updates at: http://tanzil.net/updates/'
        )
      ];
    ELSE
    v_comments := ARRAY[
$a$;
  v := replace(v, v_old, v_new);
  v_old := E'    ];\n  ELSE\n    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one, \'\')), \'\') IS NULL';
  if position(v_old in v) = 0 then raise exception 'anchor confirm-2 missing'; end if;
  v := replace(v, v_old, E'    ];\n    END IF;\n  ELSE\n    IF nullif(pg_catalog.btrim(coalesce(q.explanation_one, \'\')), \'\') IS NULL');
  execute v;
end
$mig$;

-- E. Data: restore Al-Fatiha 5 (verbatim from staged QuranEnc source), keep the legacy Al-Kahf 10 one-off ---------
do $mig$
declare
  v_legacy uuid;
  v_s public.dawah_source_staging%rowtype;
  v_base jsonb;
  v_row private.dawah_content_queue%rowtype;
begin
  if exists (select 1 from private.dawah_content_queue where source_name='Quran' and reference_text like '%আল-ফাতেহা, আয়াত 5') then
    return; -- already restored
  end if;
  select id into v_legacy from private.dawah_content_queue
   where source_name='Quran' and sequence_no=5 and reference_text like '%কাহফ%' and status='pending_approval' and external_post_id is null;
  if v_legacy is null then raise exception 'sequence 5 is not the expected unpublished legacy Al-Kahf row'; end if;
  select * into v_s from public.dawah_source_staging where content_type='quran' and sura_number=1 and aya_number=5;
  if not found then raise exception 'staged Al-Fatiha 5 missing'; end if;

  update private.dawah_content_queue
     set sequence_no = 6238,
         error_message = 'Moved out of the Quran stream: legacy one-off row (Tafheem translation, rights unverified). The verse is served from QuranEnc at its own sequence.',
         updated_at = now()
   where id = v_legacy;

  select to_jsonb(q) into v_base from private.dawah_content_queue q where source_name='Quran' and sequence_no=6;
  v_base := v_base - 'id' - 'created_at' - 'updated_at' - 'worker_claim_token' - 'worker_claimed_at' - 'last_publish_attempt_at'
            - 'external_post_id' - 'external_comment_one_id' - 'external_comment_two_id' - 'external_comment_three_id'
            - 'external_comment_four_id' - 'external_comment_five_id' - 'published_at';
  v_base := v_base || jsonb_build_object(
    'sequence_no', 5, 'status', 'pending_approval', 'publish_attempts', 0,
    'arabic_text', v_s.arabic_text, 'bengali_translation', v_s.bengali_translation, 'footnotes', v_s.footnotes,
    'tanzil_arabic_text', v_s.tanzil_arabic_text, 'source_arabic_text', v_s.source_arabic_text, 'bismillah_text', v_s.bismillah_text,
    'arabic_source_evidence_url', v_s.arabic_source_evidence_url,
    'reference_text', 'সূরা আল-ফাতেহা, আয়াত 5',
    'source_links', (select to_jsonb(array_agg(replace(x, '#1:6', '#1:5'))) from jsonb_array_elements_text(v_base->'source_links') x),
    'reviewed_at', null, 'reviewed_by', null, 'review_method', null, 'error_message', null);
  v_row := jsonb_populate_record(null::private.dawah_content_queue, v_base);
  v_row.id := gen_random_uuid();
  v_row.created_at := now();
  v_row.updated_at := now();
  insert into private.dawah_content_queue select v_row.*;
end
$mig$;

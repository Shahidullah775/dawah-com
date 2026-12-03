-- Keep the reference table's source_url field ayah-specific and preserve it on future imports.
UPDATE private.dawah_tanzil_reference
SET source_url = 'https://tanzil.net/#' || sura_number::text || ':' || aya_number::text;

CREATE OR REPLACE FUNCTION public.dawah_tanzil_import(p_raw_text text, p_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_hash text;
  v_bytes bigint;
  v_lines integer;
  v_staged integer;
  v_bismillah integer;
BEGIN
  IF coalesce(auth.jwt()->>'role','') <> 'service_role' THEN
    RAISE EXCEPTION 'service role required' USING errcode='42501';
  END IF;
  IF p_raw_text IS NULL OR p_sha256 IS NULL THEN
    RAISE EXCEPTION 'source text and SHA-256 are required' USING errcode='22023';
  END IF;

  v_hash:=encode(digest(convert_to(p_raw_text,'UTF8'),'sha256'),'hex');
  v_bytes:=octet_length(convert_to(p_raw_text,'UTF8'));
  IF v_hash<>'ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af'
     OR lower(p_sha256)<>v_hash OR v_bytes<>1334737 THEN
    RAISE EXCEPTION 'Tanzil source hash/size verification failed' USING errcode='22023';
  END IF;

  SELECT count(*) INTO v_lines
  FROM pg_catalog.regexp_split_to_table(p_raw_text,E'\n') AS t(line)
  WHERE line<>'' AND line !~ '^#';
  SELECT count(*) INTO v_staged
  FROM public.dawah_source_staging WHERE content_type='quran';
  IF v_lines<>6236 OR v_staged<>6236 THEN
    RAISE EXCEPTION 'Expected 6,236 Tanzil lines and 6,236 Quran staging rows; got % and %',v_lines,v_staged;
  END IF;

  INSERT INTO private.dawah_tanzil_source(
    source_version,source_url,retrieved_url,license,sha256,byte_length,raw_text
  ) VALUES (
    'Uthmani 1.1','https://tanzil.net/download/',
    'https://raw.githubusercontent.com/iptvchecker/content-tanzil/main/tanzil-uthmani-1.1.txt',
    'Creative Commons Attribution 3.0; verbatim copying only; no text changes; credit and link to tanzil.net required',
    v_hash,v_bytes,p_raw_text
  ) ON CONFLICT(source_version,sha256) DO UPDATE SET
    raw_text=excluded.raw_text,byte_length=excluded.byte_length,retrieved_at=now();

  INSERT INTO private.dawah_tanzil_reference(
    sura_number,aya_number,source_line_no,arabic_text,source_version,source_sha256,source_url
  )
  WITH lines AS (
    SELECT row_number() OVER(ORDER BY ord)::integer AS idx,line
    FROM pg_catalog.regexp_split_to_table(p_raw_text,E'\n') WITH ORDINALITY AS t(line,ord)
    WHERE line<>'' AND line !~ '^#'
  ),
  staged AS (
    SELECT row_number() OVER(ORDER BY sura_number,aya_number)::integer AS idx,sura_number,aya_number
    FROM public.dawah_source_staging WHERE content_type='quran'
  )
  SELECT s.sura_number,s.aya_number,l.idx,l.line,'Uthmani 1.1',v_hash,'https://tanzil.net/#'||s.sura_number::text||':'||s.aya_number::text
  FROM lines l JOIN staged s ON s.idx=l.idx
  ON CONFLICT(sura_number,aya_number) DO UPDATE SET
    source_line_no=excluded.source_line_no,arabic_text=excluded.arabic_text,
    source_version=excluded.source_version,source_sha256=excluded.source_sha256,source_url=excluded.source_url;

  UPDATE private.dawah_tanzil_reference
  SET bismillah_text=CASE
    WHEN sura_number NOT IN (1,9) AND aya_number=1
      AND left(arabic_text,char_length('بِّسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'))='بِّسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
      THEN 'بِّسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
    WHEN sura_number NOT IN (1,9) AND aya_number=1
      AND left(arabic_text,char_length('بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'))='بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
      THEN 'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
    ELSE NULL END;

  UPDATE private.dawah_tanzil_reference
  SET verse_text=CASE WHEN bismillah_text IS NOT NULL
    THEN substring(arabic_text FROM char_length(bismillah_text)+2)
    ELSE arabic_text END;

  SELECT count(*) INTO v_bismillah FROM private.dawah_tanzil_reference WHERE bismillah_text IS NOT NULL;
  IF (SELECT count(*) FROM private.dawah_tanzil_reference)<>6236 OR v_bismillah<>112
     OR EXISTS(SELECT 1 FROM private.dawah_tanzil_reference WHERE verse_text IS NULL) THEN
    RAISE EXCEPTION 'Tanzil reference table failed integrity checks';
  END IF;

  RETURN jsonb_build_object('status','imported','sha256',v_hash,'bytes',v_bytes,
    'verses',6236,'bismillah_segments',v_bismillah);
END;
$function$

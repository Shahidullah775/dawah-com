ALTER TABLE private.dawah_tanzil_reference ADD COLUMN IF NOT EXISTS verse_text text;
ALTER TABLE private.dawah_tanzil_reference ADD COLUMN IF NOT EXISTS bismillah_text text;

UPDATE private.dawah_tanzil_reference
SET bismillah_text = CASE
  WHEN sura_number NOT IN (1,9) AND aya_number=1
       AND left(arabic_text,char_length('بِّسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'))='بِّسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
    THEN 'بِّسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
  WHEN sura_number NOT IN (1,9) AND aya_number=1
       AND left(arabic_text,char_length('بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'))='بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
    THEN 'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ'
  ELSE NULL
END;

UPDATE private.dawah_tanzil_reference
SET verse_text = CASE
  WHEN bismillah_text IS NOT NULL THEN substring(arabic_text FROM char_length(bismillah_text)+2)
  ELSE arabic_text
END;

DO $verify$
DECLARE v_count integer; v_bismillah integer; v_null_verses integer;
BEGIN
  SELECT count(*),count(*) FILTER (WHERE bismillah_text IS NOT NULL),count(*) FILTER (WHERE verse_text IS NULL)
  INTO v_count,v_bismillah,v_null_verses
  FROM private.dawah_tanzil_reference;
  IF v_count<>6236 OR v_bismillah<>112 OR v_null_verses<>0 THEN
    RAISE EXCEPTION 'Tanzil segmentation failed: rows %, Bismillah rows %, missing verse text %',v_count,v_bismillah,v_null_verses;
  END IF;
END;
$verify$;

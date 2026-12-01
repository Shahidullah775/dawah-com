ALTER TABLE public.dawah_source_staging ADD COLUMN IF NOT EXISTS linked_queue_id uuid;
ALTER TABLE public.dawah_hadith_source_staging ADD COLUMN IF NOT EXISTS linked_queue_id uuid;

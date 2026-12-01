-- Private, pinned Tanzil Uthmani 1.1 source archive and verse index.
CREATE TABLE IF NOT EXISTS private.dawah_tanzil_source (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  source_version text NOT NULL,
  source_url text NOT NULL,
  retrieved_url text NOT NULL,
  license text NOT NULL,
  sha256 text NOT NULL,
  byte_length bigint NOT NULL,
  raw_text text NOT NULL,
  retrieved_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(source_version,sha256)
);

CREATE TABLE IF NOT EXISTS private.dawah_tanzil_reference (
  sura_number integer NOT NULL,
  aya_number integer NOT NULL,
  source_line_no integer NOT NULL,
  arabic_text text NOT NULL,
  source_version text NOT NULL,
  source_sha256 text NOT NULL,
  source_url text NOT NULL,
  verse_text text,
  bismillah_text text,
  PRIMARY KEY(sura_number,aya_number),
  UNIQUE(source_line_no)
);

ALTER TABLE private.dawah_tanzil_source ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.dawah_tanzil_reference ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='private' AND tablename='dawah_tanzil_source' AND policyname='dawah_tanzil_source_owner_only') THEN
    CREATE POLICY dawah_tanzil_source_owner_only ON private.dawah_tanzil_source
      FOR ALL TO postgres USING (true) WITH CHECK (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='private' AND tablename='dawah_tanzil_reference' AND policyname='dawah_tanzil_reference_owner_only') THEN
    CREATE POLICY dawah_tanzil_reference_owner_only ON private.dawah_tanzil_reference
      FOR ALL TO postgres USING (true) WITH CHECK (true);
  END IF;
END $$;

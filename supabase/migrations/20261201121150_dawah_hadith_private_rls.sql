ALTER TABLE private.dawah_hadith_auto_import_control ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.dawah_hadith_import_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY dawah_hadith_control_owner_only
ON private.dawah_hadith_auto_import_control
FOR ALL TO postgres
USING (true) WITH CHECK (true);

CREATE POLICY dawah_hadith_log_owner_only
ON private.dawah_hadith_import_log
FOR ALL TO postgres
USING (true) WITH CHECK (true);

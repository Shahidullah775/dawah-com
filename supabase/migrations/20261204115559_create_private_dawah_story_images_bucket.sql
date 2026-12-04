insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('dawah-story-images', 'dawah-story-images', false, 12582912, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;
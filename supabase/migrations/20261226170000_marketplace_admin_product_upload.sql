begin;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'marketplace-product-images',
  'marketplace-product-images',
  true,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set
  name = excluded.name,
  public = true,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists marketplace_product_images_admin_upload on storage.objects;
create policy marketplace_product_images_admin_upload
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'marketplace-product-images'
  and coalesce((select auth.jwt())->'app_metadata'->>'role', '') = 'admin'
);

drop policy if exists marketplace_product_images_admin_read on storage.objects;
create policy marketplace_product_images_admin_read
on storage.objects
for select
to authenticated
using (
  bucket_id = 'marketplace-product-images'
  and coalesce((select auth.jwt())->'app_metadata'->>'role', '') = 'admin'
);

drop policy if exists marketplace_product_images_admin_delete on storage.objects;
create policy marketplace_product_images_admin_delete
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'marketplace-product-images'
  and coalesce((select auth.jwt())->'app_metadata'->>'role', '') = 'admin'
);

commit;

-- Run in a new Supabase project with the SQL Editor. Safe to rerun.
create table if not exists public.popcorn_backups (
  owner_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  library jsonb not null check (jsonb_typeof(library) = 'object' and octet_length(library::text) <= 5000000),
  updated_at timestamptz not null default now()
);
alter table public.popcorn_backups enable row level security;
revoke all on public.popcorn_backups from public, anon, authenticated;
grant select, insert, update on public.popcorn_backups to authenticated;
drop policy if exists "Only my library" on public.popcorn_backups;
create policy "Only my library" on public.popcorn_backups for all to authenticated
using ((select auth.uid()) = owner_id) with check ((select auth.uid()) = owner_id);

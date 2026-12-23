-- =====================================================================
-- Nação Capoeira – propositions de chants
-- À coller dans Supabase > SQL Editor > New query, puis "Run".
-- À lancer après setup.sql. Le script peut être relancé sans risque.
--
-- Tout le monde peut envoyer une proposition (texte, lien, vocal ou vidéo),
-- mais seuls les admins connectés peuvent les lire et les supprimer.
-- =====================================================================

-- ---------- 1. La table ----------
create table if not exists public.propositions (
  id bigint generated always as identity primary key,
  prenom text not null check (char_length(trim(prenom)) between 1 and 60),
  texte text check (char_length(texte) <= 3000),
  lien text check (char_length(lien) <= 500),
  fichier text check (char_length(fichier) <= 100 and fichier ~ '^(audio|video)-[a-z0-9-]+\.[a-z0-9]{2,5}$'),
  created_at timestamptz not null default now(),
  -- il faut au moins un indice
  check (coalesce(trim(texte), '') <> '' or coalesce(trim(lien), '') <> '' or fichier is not null)
);

-- ---------- 2. L'espace de stockage (privé, 50 Mo par fichier, son ou vidéo) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('propositions', 'propositions', false, 52428800, array['audio/*', 'video/*'])
  on conflict (id) do update set
    public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

-- ---------- 3. Garde-fous ----------
-- Au-delà de 100 propositions en attente ou de 500 Mo de fichiers, les envois sont bloqués
-- jusqu'à ce qu'un admin fasse le tri.
create or replace function public.propositions_ouvertes()
returns boolean
language sql
security definer
stable
set search_path = ''
as $$
  select (select count(*) from public.propositions) < 100;
$$;

create or replace function public.propositions_place_fichiers()
returns boolean
language sql
security definer
stable
set search_path = ''
as $$
  select count(*) < 200 and coalesce(sum((metadata->>'size')::bigint), 0) < 524288000
  from storage.objects where bucket_id = 'propositions';
$$;

-- ---------- 4. Qui a le droit de quoi ----------
alter table public.propositions enable row level security;

revoke all on public.propositions from anon, authenticated;
grant insert (prenom, texte, lien, fichier) on public.propositions to anon, authenticated;
grant select, delete on public.propositions to authenticated;

drop policy if exists "envoi public" on public.propositions;
drop policy if exists "lecture admin" on public.propositions;
drop policy if exists "suppression admin" on public.propositions;
create policy "envoi public" on public.propositions for insert to anon, authenticated
  with check (public.propositions_ouvertes());
create policy "lecture admin" on public.propositions for select to authenticated
  using (public.is_admin());
create policy "suppression admin" on public.propositions for delete to authenticated
  using (public.is_admin());

drop policy if exists "propositions envoi" on storage.objects;
drop policy if exists "propositions admin lecture" on storage.objects;
drop policy if exists "propositions admin suppression" on storage.objects;
create policy "propositions envoi" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'propositions' and public.propositions_place_fichiers());
create policy "propositions admin lecture" on storage.objects for select to authenticated
  using (bucket_id = 'propositions' and public.is_admin());
create policy "propositions admin suppression" on storage.objects for delete to authenticated
  using (bucket_id = 'propositions' and public.is_admin());

notify pgrst, 'reload schema';

-- =====================================================================
-- Réglages privés de l'admin (ex. : clé API GoatCounter pour l'onglet Statistiques)
-- À coller dans Supabase > SQL Editor > New query, puis "Run".
-- Le script peut être relancé sans risque.
-- =====================================================================

create table if not exists public.admin_secrets (
  key text primary key,
  value text
);

-- Sécurité : aucune lecture publique. Seuls les admins connectés lisent et écrivent.
alter table public.admin_secrets enable row level security;
drop policy if exists "admin seulement" on public.admin_secrets;
create policy "admin seulement" on public.admin_secrets for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

notify pgrst, 'reload schema';

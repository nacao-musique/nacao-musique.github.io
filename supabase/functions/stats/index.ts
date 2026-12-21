// =====================================================================
// Fonction Supabase « stats » : relais entre l'onglet Statistiques de l'admin et GoatCounter.
// C'est Supabase (côté serveur) qui interroge GoatCounter : le navigateur ne lui parle jamais
// directement, ce qui évite les blocages du navigateur (CORS, bloqueurs de pub).
//
// Installation : Supabase > Edge Functions > Deploy a new function > Via Editor,
// nom « stats », coller ce fichier, puis Deploy.
// =====================================================================
import { createClient } from 'npm:@supabase/supabase-js@2.120.0';

const GC_API = 'https://nacao-musique.goatcounter.com/api/v0';
// seules ces demandes de lecture sont relayées
const ALLOWED_PATHS = new Set(['/stats/hits', '/stats/sizes', '/stats/toprefs']);
const ALLOWED_PARAMS = ['start', 'end', 'limit'];

function corsHeaders(req: Request) {
  const origin = req.headers.get('Origin') ?? '';
  const allowed = origin === 'https://nacao-musique.github.io' || /^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/.test(origin);
  return {
    'Access-Control-Allow-Origin': allowed ? origin : 'https://nacao-musique.github.io',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'GET, OPTIONS',
    'Vary': 'Origin',
  };
}

Deno.serve(async (req) => {
  const cors = corsHeaders(req);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'GET') return json({ error: 'method' }, 405);

  // on agit au nom de la personne connectée : les règles de sécurité (RLS) s'appliquent
  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
    global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } },
  });

  // réservé aux admins
  const { data: isAdmin, error: adminError } = await supabase.rpc('is_admin');
  if (adminError || isAdmin !== true) return json({ error: 'not_admin' }, 403);

  // la clé GoatCounter est dans admin_secrets, lisible seulement par les admins
  const { data: secret } = await supabase.from('admin_secrets').select('value').eq('key', 'goatcounter_api_key').maybeSingle();
  if (!secret?.value) return json({ error: 'no_key' }, 409);

  const url = new URL(req.url);
  const path = url.searchParams.get('path') ?? '';
  if (!ALLOWED_PATHS.has(path)) return json({ error: 'path' }, 400);
  const params = new URLSearchParams();
  for (const p of ALLOWED_PARAMS) {
    const v = url.searchParams.get(p);
    if (v) params.set(p, v);
  }

  let gc: Response;
  try {
    gc = await fetch(`${GC_API}${path}?${params}`, { headers: { Authorization: `Bearer ${secret.value}` } });
  } catch (e) {
    return json({ error: 'goatcounter_unreachable', detail: String(e) }, 502);
  }
  const body = await gc.text();
  if (!gc.ok) {
    // on renvoie le code de GoatCounter (401 clé refusée, 403 droits...) et le début de son explication
    const detail = body.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 200);
    return json({ error: 'goatcounter', status: gc.status, detail }, 502);
  }
  return new Response(body, { status: 200, headers: { ...cors, 'Content-Type': 'application/json' } });
});

// Konfiguracja połączenia z Supabase. Wpisz dane ze swojego projektu (Project Settings → API).
// KLUCZ "anon"/"publishable" jest publiczny z założenia — bezpieczeństwo daje schema.sql (RLS + funkcje RPC).
// NIGDY nie wklejaj tu klucza "service_role" ani "secret"!
window.APP_CONFIG = {
  SUPABASE_URL: "",            // np. "https://abcdefghijkl.supabase.co"
  SUPABASE_ANON_KEY: "",       // klucz anon / publishable
  EMAIL_DOMAIN: "players.appraiser-sim.app"  // musi być taka sama jak 'email_domain' w schema.sql
};

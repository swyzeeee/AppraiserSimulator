// Konfiguracja połączenia z Supabase. Wpisz dane ze swojego projektu (Project Settings → API).
// KLUCZ "anon"/"publishable" jest publiczny z założenia — bezpieczeństwo daje schema.sql (RLS + funkcje RPC).
// NIGDY nie wklejaj tu klucza "service_role" ani "secret"!
window.APP_CONFIG = {
  SUPABASE_URL: "https://swyzeeee.github.io/AppraiserSimulator/",   // ⬅️ UZUPEŁNIJ: Project Settings → API → Project URL
  SUPABASE_ANON_KEY: "sb_publishable_A1eCHyfXtDYWu6bEDZFuNg_ohbdMaXT",
  EMAIL_DOMAIN: "players.appraiser-sim.app"  // musi być taka sama jak 'email_domain' w schema.sql
};

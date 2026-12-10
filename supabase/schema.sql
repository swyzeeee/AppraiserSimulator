-- =====================================================================
--  APPRAISER SIMULATOR – schemat bazy Supabase (Postgres)
--  Uruchom CAŁY plik raz w: Supabase → SQL Editor → New query → Run.
--
--  Zasady bezpieczeństwa tego schematu:
--   * Hasła obsługuje Supabase Auth (bcrypt). Ta baza nigdy ich nie widzi.
--   * Wszystkie dane gry leżą w schemacie `private`, którego API nie udostępnia.
--     Przeglądarka nie ma bezpośredniego dostępu do żadnej tabeli.
--   * Przeglądarka może tylko wywołać kilka funkcji (RPC) z `public`.
--     Każda sprawdza zalogowanego gracza (auth.uid()) i robi walidację po stronie serwera:
--     liczenie klejnotów, losowanie skrzynek, kody, ranking. Klient nie ustawia
--     klejnotów, wygranych ani skinów samodzielnie.
--   * Kody: w bazie leży tylko ich hash, ważność, limit użyć, jednorazowość na konto.
--   * Zabezpieczenia przed nadużyciami: minimalny czas gry, limit gier na godzinę,
--     limit błędnych kodów (zgadywanie kodów).
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

-- ---------- konfiguracja ----------
create table if not exists private.config (key text primary key, value text not null);
insert into private.config(key,value) values
  ('email_domain','players.appraiser-sim.app'),   -- musi być IDENTYCZNE jak EMAIL_DOMAIN w config.js gry
  ('min_game_seconds','90'),                      -- tyle minimum musi trwać wygrana gra, żeby dała nagrodę
  ('max_games_per_hour','30')
on conflict (key) do nothing;

create or replace function private.cfg(k text) returns text
language sql stable security definer set search_path = '' as
$$ select value from private.config where key = k $$;

-- ---------- katalog skinów i skrzynek (po stronie serwera) ----------
create table if not exists private.skins (
  tool text not null, id text not null, name text not null, rarity text not null,
  crate int not null,                 -- 0 = skin startowy, 1..3 = z której skrzynki wypada
  primary key (tool, id)
);
create table if not exists private.crates (
  id int primary key, cost int not null check (cost > 0), refund int not null check (refund >= 0),
  odds jsonb not null                -- szanse na rzadkość, np. {"e":70,"l":30}
);
insert into private.skins(tool,id,name,rarity,crate) values
  ('lupa','klasyk','Mosiężna klasyka','c',0),
  ('lupa','srebro','Srebrna z ebonem','c',1),
  ('lupa','miedz','Miedziana','c',1),
  ('lupa','rozowe','Różowe złoto i perła','r',1),
  ('lupa','lazur','Granatowa z mosiądzem','r',1),
  ('lupa','onyks','Onyks i rubin','e',1),
  ('lupa','ametyst','Ametystowy blask','l',1),
  ('lupa','demon','Demoniczna Lupa','e',2),
  ('lupa','kosc','Lupa Nekromanty','l',2),
  ('lupa','archaniol','Lupa Archanioła','l',3),
  ('lupa','trojzab','Trójząb Władcy Piekieł','m',3),
  ('waga','klasyk','Grafitowa klasyka','c',0),
  ('waga','mosiadz','Mosiężna','c',1),
  ('waga','lab','Laboratoryjna biel','c',1),
  ('waga','mieta','Miętowe retro','r',1),
  ('waga','czerwien','Czerwona sport','r',1),
  ('waga','karbon','Karbonowa','e',1),
  ('waga','zloto','Złota waga','l',1),
  ('waga','imp','Waga Impa','e',2),
  ('waga','alchemik','Waga Alchemika','l',2),
  ('waga','kosciotrup','Kościany Sędzia','l',3),
  ('waga','smok','Smocza Waga','m',3),
  ('uv','klasyk','Czarna aluminiowa','c',0),
  ('uv','wojsko','Wojskowa zieleń','c',1),
  ('uv','biala','Polarna biel','c',1),
  ('uv','roz','Neonowy róż','r',1),
  ('uv','blekit','Błękit kobaltowy','r',1),
  ('uv','karbon','Karbon z neonem','e',1),
  ('uv','zloto','Złota latarka','l',1),
  ('uv','diabel','Latarnia Diabła','e',2),
  ('uv','rozdzka','Różdżka Arcymaga','l',2),
  ('uv','licz','Berło Licza','l',3),
  ('uv','smocze','Smocze Serce','m',3)
on conflict (tool,id) do update set name=excluded.name, rarity=excluded.rarity, crate=excluded.crate;
insert into private.crates(id,cost,refund,odds) values
  (1,5,2,'{"c": 60, "r": 28, "e": 9, "l": 3}'::jsonb),
  (2,15,6,'{"e": 70, "l": 30}'::jsonb),
  (3,40,16,'{"l": 80, "m": 20}'::jsonb)
on conflict (id) do update set cost=excluded.cost, refund=excluded.refund, odds=excluded.odds;

-- ---------- gracze ----------
create table if not exists private.players (
  id uuid primary key references auth.users(id) on delete cascade,
  nick text not null check (nick ~ '^[A-Za-z0-9_-]{3,16}$'),
  gems int not null default 0 check (gems >= 0),
  wins int not null default 0 check (wins >= 0),
  equip jsonb not null default '{"lupa":"klasyk","waga":"klasyk","uv":"klasyk"}'::jsonb,
  created_at timestamptz not null default now()
);
create unique index if not exists players_nick_ci on private.players (lower(nick));

create table if not exists private.inventory (
  user_id uuid not null references private.players(id) on delete cascade,
  tool text not null, skin_id text not null, got_at timestamptz not null default now(),
  primary key (user_id, tool, skin_id),
  foreign key (tool, skin_id) references private.skins(tool, id)
);

create table if not exists private.game_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references private.players(id) on delete cascade,
  started_at timestamptz not null default now(),
  finished_at timestamptz, won boolean
);
create index if not exists game_sessions_user_time on private.game_sessions (user_id, started_at desc);

-- ---------- kody ----------
create table if not exists private.codes (
  code_hash text primary key,                 -- sha256('appraiser|' || KOD_WIELKIMI_LITERAMI_BEZ_ZNAKÓW_SPECJALNYCH)
  gems int not null default 0 check (gems >= 0),
  grant_all boolean not null default false,   -- true = daje wszystkie skiny
  max_uses int,                               -- null = bez limitu łącznych użyć
  uses int not null default 0,
  expires_at timestamptz,                     -- null = nie wygasa; po tej dacie kod przestaje działać sam
  active boolean not null default true,
  note text
);
create table if not exists private.code_redemptions (
  user_id uuid not null references private.players(id) on delete cascade,
  code_hash text not null references private.codes(code_hash) on delete cascade,
  redeemed_at timestamptz not null default now(),
  primary key (user_id, code_hash)            -- jedno użycie kodu na konto
);
create table if not exists private.code_attempts (
  user_id uuid not null, at timestamptz not null default now()
);
create index if not exists code_attempts_user_time on private.code_attempts (user_id, at desc);

-- Dodawanie kodów (tylko z SQL Editora, jako właściciel projektu):
--   select private.add_code('MOJKOD2026', 10, false, 100, now() + interval '7 days', 'promocja');
create or replace function private.add_code(p_code text, p_gems int, p_all boolean default false,
  p_max_uses int default null, p_expires timestamptz default null, p_note text default null)
returns void language sql security definer set search_path = '' as
$$ insert into private.codes(code_hash,gems,grant_all,max_uses,expires_at,note)
   values (encode(extensions.digest('appraiser|' || upper(regexp_replace(p_code,'[^A-Za-z0-9]','','g')),'sha256'),'hex'),
           p_gems,p_all,p_max_uses,p_expires,p_note) $$;
revoke all on function private.add_code(text,int,boolean,int,timestamptz,text) from public, anon, authenticated;

-- RLS włączone wszędzie, bez żadnych polityk = nikt z API nic nie przeczyta ani nie zapisze
alter table private.config enable row level security;
alter table private.skins enable row level security;
alter table private.crates enable row level security;
alter table private.players enable row level security;
alter table private.inventory enable row level security;
alter table private.game_sessions enable row level security;
alter table private.codes enable row level security;
alter table private.code_redemptions enable row level security;
alter table private.code_attempts enable row level security;

-- ---------- funkcje pomocnicze (niedostępne z API) ----------
create or replace function private.rnd() returns double precision
language sql volatile set search_path = '' as
$$ select (('x' || encode(extensions.gen_random_bytes(6),'hex'))::bit(48)::bigint)::double precision / 281474976710656.0 $$;

create or replace function private.state(p_uid uuid) returns jsonb
language sql stable security definer set search_path = '' as
$$ select jsonb_build_object('nick',p.nick,'gems',p.gems,'wins',p.wins,'equip',p.equip,
     'owned',(select coalesce(jsonb_object_agg(x.tool,x.ids),'{}'::jsonb)
              from (select i.tool, jsonb_agg(i.skin_id order by i.skin_id) as ids
                    from private.inventory i where i.user_id = p_uid group by i.tool) x))
   from private.players p where p.id = p_uid $$;

-- losowanie skina z danej skrzynki i narzędzia (waga = szansa rzadkości / liczba skinów tej rzadkości)
create or replace function private.pick_skin(p_crate int, p_tool text) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare pid text;
begin
  with w as (
    select s.id, coalesce((c.odds ->> s.rarity)::numeric,0) / count(*) over (partition by s.rarity) as w
    from private.skins s join private.crates c on c.id = s.crate
    where s.crate = p_crate and s.tool = p_tool),
  cum as (select id, sum(w) over (order by id) as cs, sum(w) over () as tot from w where w > 0),
  r as (select private.rnd() as x)
  select cum.id into pid from cum, r where cum.cs > r.x * cum.tot order by cum.cs limit 1;
  return pid;
end $$;

-- ---------- tworzenie profilu przy rejestracji ----------
create or replace function private.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare n text := new.raw_user_meta_data ->> 'nick';
begin
  if n is null or n !~ '^[A-Za-z0-9_-]{3,16}$' then raise exception 'invalid_nick'; end if;
  if lower(new.email) <> lower(n) || '@' || private.cfg('email_domain') then raise exception 'invalid_email'; end if;
  insert into private.players(id, nick) values (new.id, n);
  insert into private.inventory(user_id, tool, skin_id) select new.id, s.tool, s.id from private.skins s where s.crate = 0;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function private.handle_new_user();

-- ---------- API dla gry (funkcje RPC) ----------
create or replace function public.nick_available(p_nick text) returns boolean
language sql stable security definer set search_path = '' as
$$ select p_nick ~ '^[A-Za-z0-9_-]{3,16}$'
      and not exists (select 1 from private.players where lower(nick) = lower(p_nick)) $$;

create or replace function public.get_my_state() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  return private.state(auth.uid());
end $$;

create or replace function public.start_game() returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid(); sid uuid;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  if (select count(*) from private.game_sessions where user_id = uid and started_at > now() - interval '1 hour')
       >= private.cfg('max_games_per_hour')::int then raise exception 'rate_limited'; end if;
  insert into private.game_sessions(user_id) values (uid) returning id into sid;
  return sid;
end $$;

create or replace function public.finish_game(p_session uuid, p_won boolean) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid(); s private.game_sessions%rowtype; ok boolean;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select * into s from private.game_sessions where id = p_session and user_id = uid for update;
  if not found or s.finished_at is not null then raise exception 'bad_session'; end if;
  ok := coalesce(p_won,false)
        and extract(epoch from (now() - s.started_at)) >= private.cfg('min_game_seconds')::int;
  update private.game_sessions set finished_at = now(), won = ok where id = s.id;
  if ok then update private.players set gems = gems + 1, wins = wins + 1 where id = uid; end if;
  return jsonb_build_object('awarded', ok, 'state', private.state(uid));
end $$;

create or replace function public.open_crate(p_crate int) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid(); pl private.players%rowtype; c private.crates%rowtype;
        t text; sid text; dup boolean; refund int := 0;
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  select * into pl from private.players where id = uid for update;
  select * into c from private.crates where id = p_crate;
  if not found then raise exception 'bad_crate'; end if;
  if pl.gems < c.cost then raise exception 'not_enough_gems'; end if;
  if not exists (select 1 from private.skins s where s.crate = p_crate and not exists
        (select 1 from private.inventory i where i.user_id = uid and i.tool = s.tool and i.skin_id = s.id))
  then raise exception 'all_owned'; end if;
  t := (array['lupa','waga','uv'])[1 + floor(private.rnd() * 3)::int];
  sid := private.pick_skin(p_crate, t);
  if sid is null then raise exception 'empty_pool'; end if;
  dup := exists (select 1 from private.inventory where user_id = uid and tool = t and skin_id = sid);
  if dup then refund := c.refund; else insert into private.inventory(user_id, tool, skin_id) values (uid, t, sid); end if;
  update private.players set gems = gems - c.cost + refund where id = uid;
  return jsonb_build_object('tool', t, 'skin', sid, 'dup', dup, 'refund', refund, 'state', private.state(uid));
end $$;

create or replace function public.set_equip(p_tool text, p_skin text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  if not exists (select 1 from private.inventory where user_id = uid and tool = p_tool and skin_id = p_skin)
  then raise exception 'not_owned'; end if;
  update private.players set equip = jsonb_set(equip, array[p_tool], to_jsonb(p_skin)) where id = uid;
  return private.state(uid);
end $$;

create or replace function public.redeem_code(p_code text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid(); h text; c private.codes%rowtype; clean text; parts text[] := '{}';
begin
  if uid is null then raise exception 'not_authenticated'; end if;
  clean := upper(regexp_replace(coalesce(p_code,''),'[^A-Za-z0-9]','','g'));
  if clean = '' then return jsonb_build_object('ok', false, 'msg', 'Wpisz kod.'); end if;
  if (select count(*) from private.code_attempts where user_id = uid and at > now() - interval '10 minutes') >= 8 then
    return jsonb_build_object('ok', false, 'msg', 'Za dużo prób. Spróbuj za kilka minut.');
  end if;
  delete from private.code_attempts where user_id = uid and at < now() - interval '1 day';
  h := encode(extensions.digest('appraiser|' || clean, 'sha256'), 'hex');
  select * into c from private.codes
    where code_hash = h and active and (expires_at is null or expires_at > now()) for update;
  if not found or (c.max_uses is not null and c.uses >= c.max_uses) then
    insert into private.code_attempts(user_id) values (uid);
    return jsonb_build_object('ok', false, 'msg', 'Nieprawidłowy lub wygasły kod.');
  end if;
  insert into private.code_redemptions(user_id, code_hash) values (uid, h) on conflict do nothing;
  if not found then return jsonb_build_object('ok', false, 'msg', 'Ten kod został już przez Ciebie użyty.'); end if;
  update private.codes set uses = uses + 1 where code_hash = h;
  if c.gems > 0 then update private.players set gems = gems + c.gems where id = uid; parts := array_append(parts, '+' || c.gems || ' ◆'); end if;
  if c.grant_all then
    insert into private.inventory(user_id, tool, skin_id) select uid, s.tool, s.id from private.skins s on conflict do nothing;
    parts := array_append(parts, 'wszystkie skiny');
  end if;
  return jsonb_build_object('ok', true, 'msg', 'Odebrano: ' || coalesce(array_to_string(parts, ', '), 'nic') || '.', 'state', private.state(uid));
end $$;

create or replace function public.get_leaderboard(p_sort text default 'gems', p_limit int default 25)
returns table (pos bigint, nick text, gems int, wins int, skins int, me boolean)
language sql stable security definer set search_path = '' as $$
  select (row_number() over (order by (case p_sort when 'wins' then t.wins when 'skins' then t.skins else t.gems end) desc, t.nick))::bigint,
         t.nick, t.gems, t.wins, t.skins, t.id = auth.uid()
  from (select p.id, p.nick, p.gems, p.wins, (select count(*)::int from private.inventory i where i.user_id = p.id) as skins
        from private.players p) t
  order by 1
  limit greatest(1, least(coalesce(p_limit, 25), 100)) $$;

-- ---------- uprawnienia: domyślnie nic, potem tylko to, co trzeba ----------
revoke all on all tables in schema public from anon, authenticated;
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on function public.nick_available(text), public.get_my_state(), public.start_game(),
  public.finish_game(uuid,boolean), public.open_crate(int), public.set_equip(text,text),
  public.redeem_code(text), public.get_leaderboard(text,int) from public, anon, authenticated;
grant execute on function public.nick_available(text) to anon, authenticated;
grant execute on function public.get_my_state(), public.start_game(), public.finish_game(uuid,boolean),
  public.open_crate(int), public.set_equip(text,text), public.redeem_code(text),
  public.get_leaderboard(text,int) to authenticated;

-- 11 · Studio-Bar (LiquidClouds-Getränkekarte in der App), 09.12.2026
-- Bar öffnen/schließen durch das Team, Bestellen durch Kunden mit App-Zugang,
-- Zahlung auf den eigenen Deckel (Monatsrechnung durch LiquidClouds) oder sofort an der Bar.
-- Alkohol nur für Kunden, deren Ausweis 18+ vom Team bestätigt wurde.

alter table profiles add column if not exists ab18 boolean not null default false;

create table if not exists bar_status (
  id int primary key default 1 check (id = 1),
  offen boolean not null default false,
  seit timestamptz,
  von uuid references profiles(id)
);
insert into bar_status(id) values (1) on conflict do nothing;

create table if not exists bar_artikel (
  id text primary key,
  kategorie text not null,
  name text not null,
  zutaten text,
  preis numeric(8,2) not null check (preis >= 0),
  alkohol boolean not null default false,
  aktiv boolean not null default true,
  sort int not null default 0
);

create table if not exists bar_bestellungen (
  id bigserial primary key,
  kunde uuid not null references profiles(id),
  positionen jsonb not null,
  summe numeric(10,2) not null,
  zahlart text not null check (zahlart in ('deckel','sofort')),
  status text not null default 'offen' check (status in ('offen','serviert','storniert')),
  bezahlt boolean not null default false,
  rechnung text,
  notiz text,
  raum text,
  erstellt_am timestamptz not null default now(),
  erledigt_am timestamptz,
  erledigt_von uuid references profiles(id)
);
alter table bar_bestellungen add column if not exists raum text;
create index if not exists bar_bestellungen_kunde on bar_bestellungen(kunde, erstellt_am desc);

alter table bar_status enable row level security;
alter table bar_artikel enable row level security;
alter table bar_bestellungen enable row level security;
drop policy if exists bar_artikel_lesen on bar_artikel;
create policy bar_artikel_lesen on bar_artikel for select to authenticated using (true);
drop policy if exists bar_status_lesen on bar_status;
create policy bar_status_lesen on bar_status for select to authenticated using (true);
drop policy if exists bar_bestellungen_lesen on bar_bestellungen;
create policy bar_bestellungen_lesen on bar_bestellungen for select to authenticated using (kunde = auth.uid() or ist_team());

-- Getränkekarte LiquidClouds (Stand 09.12.2026)
insert into bar_artikel(id, kategorie, name, zutaten, preis, alkohol, sort) values
  ('acqua-panna',     'Wasser', 'Acqua Panna', 'still', 2.00, false, 10),
  ('san-pellegrino',  'Wasser', 'San Pellegrino', 'Sprudel', 2.00, false, 11),
  ('cola',            'Softgetränke', 'Coca-Cola', null, 2.50, false, 20),
  ('fanta',           'Softgetränke', 'Fanta', null, 2.50, false, 21),
  ('sprite',          'Softgetränke', 'Sprite', null, 2.50, false, 22),
  ('pink-grapefruit', 'Softgetränke', 'Pink Grapefruit Soda', null, 3.00, false, 23),
  ('red-bull',        'Softgetränke', 'Red Bull', null, 3.50, false, 24),
  ('fuze-tea',        'Softgetränke', 'Fuze Tea', null, 3.00, false, 25),
  ('cafe-crema',      'Heißgetränke', 'Café Crema', null, 2.50, false, 30),
  ('espresso',        'Heißgetränke', 'Espresso', null, 2.00, false, 31),
  ('doppio',          'Heißgetränke', 'Doppio', null, 3.00, false, 32),
  ('flat-white',      'Heißgetränke', 'Flat White', null, 3.50, false, 33),
  ('cappuccino',      'Heißgetränke', 'Cappuccino', null, 3.00, false, 34),
  ('latte-macchiato', 'Heißgetränke', 'Latte Macchiato', null, 3.50, false, 35),
  ('tee',             'Heißgetränke', 'Tee', 'diverse Sorten', 2.00, false, 36),
  ('gin-basil-0',     'Mocktails', 'Gin Basil', 'Zitrone · Simple Sirup · Basilikum', 5.50, false, 40),
  ('strawberry-mule', 'Mocktails', 'Strawberry Mule', 'Limette · Ginger Beer · Erdbeere', 5.50, false, 41),
  ('moskito',         'Mocktails', 'Moskito', 'Ginger Ale · Minze · Limette · Brauner Zucker', 5.50, false, 42),
  ('mango-mule-0',    'Signature Mocktails', 'Mango Mule', 'Limette · Ginger Beer · Mango · Gurke', 5.50, false, 50),
  ('pink-palace',     'Signature Mocktails', 'Pink Palace', 'Pink Grapefruit · Limonade · Limette · Brauner Zucker', 5.50, false, 51),
  ('gin-tonic',       'Highballs', 'Gin & Tonic', 'Gin Sul · Tonic Water · Zitronenzeste', 7.50, true, 60),
  ('cuba-libre',      'Highballs', 'Cuba Libre', 'Bacardí Carta Blanca · Limette · Cola', 7.50, true, 61),
  ('skinny-b',        'Highballs', 'Skinny B', 'Beluga Vodka · Limette · Soda Water', 7.50, true, 62),
  ('paloma',          'Highballs', 'Paloma', 'Patrón Tequila · Limette · Agave · Pink Grapefruit Soda', 7.50, true, 63),
  ('vodka-e',         'Highballs', 'Vodka E', 'Beluga Vodka · Red Bull', 8.50, true, 64),
  ('mango-mule',      'Signature Highballs', 'Mango Mule', 'Beluga Vodka · Limette · Ginger Beer · Mango · Gurke · Angostura', 7.50, true, 70),
  ('pornstar-martini','Cocktails', 'Pornstar Martini', 'Beluga Vodka · Limette · Passoã · Maracuja · Vanille Likör · Fee Foam · Secco Brut', 10.00, true, 80),
  ('espresso-martini','Cocktails', 'Espresso Martini', 'Beluga Vodka · Espresso · Kaffee Likör · Vanille Sirup', 10.00, true, 81),
  ('negroni',         'Cocktails', 'Negroni', 'Tanqueray Ten · Roter Wermut · Campari', 10.00, true, 82),
  ('whiskey-sour',    'Cocktails', 'Whiskey Sour', 'Four Roses Bourbon · Zitrone · Simple Sirup · Eiweiß', 10.00, true, 83),
  ('gin-basil-smash', 'Cocktails', 'Gin Basil Smash', 'Tanqueray Ten · Zitrone · Simple Sirup · Basilikum', 10.00, true, 84),
  ('copper-en-route', 'Signature Cocktails', 'Copper en Route', 'Hennessy · Safran-Honig · Zitrone · Rosé Secco · Fee Foam', 11.00, true, 90),
  ('belugas-politon', 'Signature Cocktails', 'Belugas Politon', 'Beluga Vodka · Cranberry · Limette · Simple Sirup · Soda Water · Fee Foam', 11.00, true, 91),
  ('after-glow',      'Signature Cocktails', 'After Glow', 'Patrón Tequila · Limette · Mango · Agave · Vanille · Rosé Secco · Fee Foam', 11.00, true, 92),
  ('bourbon-passion', 'Signature Cocktails', 'Bourbon Passion', 'Four Roses Bourbon · Maracuja · Limette · Simple Sirup · Milk Wash', 12.00, true, 93)
on conflict (id) do update set kategorie = excluded.kategorie, name = excluded.name, zutaten = excluded.zutaten,
  preis = excluded.preis, alkohol = excluded.alkohol, sort = excluded.sort;

-- Daten für die App (Kunde: Karte + eigene Bestellungen + Deckel; Team: alles Offene)
create or replace function bar_daten() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_rolle text := meine_rolle(); v_team boolean; v jsonb;
begin
  if v_rolle is null then raise exception 'NICHT_ANGEMELDET'; end if;
  v_team := v_rolle in ('admin','team');
  select jsonb_build_object(
    'offen', s.offen, 'seit', s.seit,
    'ab18', coalesce((select ab18 from profiles where id = auth.uid()), false),
    'raum_jetzt', bar_raum_jetzt(auth.uid()),
    'team', v_team,
    'artikel', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'kategorie', a.kategorie, 'name', a.name, 'zutaten', a.zutaten,
                 'preis', a.preis, 'alkohol', a.alkohol) order by a.sort, a.name) from bar_artikel a where a.aktiv), '[]'::jsonb),
    'bestellungen', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'kunde', b.kunde, 'name', p.name, 'kn', p.kn,
                 'positionen', b.positionen, 'summe', b.summe, 'zahlart', b.zahlart, 'status', b.status, 'bezahlt', b.bezahlt,
                 'rechnung', b.rechnung, 'notiz', b.notiz, 'raum', b.raum, 'am', b.erstellt_am) order by b.erstellt_am desc)
               from bar_bestellungen b join profiles p on p.id = b.kunde
              where (v_team or b.kunde = auth.uid())
                and (b.erstellt_am > now() - interval '45 days' or (b.zahlart = 'deckel' and not b.bezahlt and b.status <> 'storniert'))), '[]'::jsonb),
    'ab18_kunden', case when v_team then coalesce((select jsonb_agg(id) from profiles where ab18), '[]'::jsonb) else '[]'::jsonb end
  ) into v from bar_status s where s.id = 1;
  return v;
end $$;

create or replace function bar_oeffnen(p_offen boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() not in ('admin','team') or not darf('eintragen') then raise exception 'KEIN_ZUGRIFF'; end if;
  update bar_status set offen = p_offen, seit = case when p_offen then now() else null end, von = auth.uid() where id = 1;
  perform log_aktion('bar_oeffnen', jsonb_build_object('offen', p_offen));
end $$;

-- Raum automatisch: laufende Session des Kunden (oder eine, die er als Producer für einen Artist gebucht hat), sonst seine Angabe
create or replace function bar_raum_jetzt(p_kunde uuid) returns text
language sql stable security definer set search_path = public as $$
  select s.name from buchungen b join studios s on s.id = b.studio
   where b.status in ('gebucht','geschlossen') and b.zeitraum @> now()
     and (b.kunde = p_kunde or b.erstellt_von = p_kunde)
   order by (b.kunde = p_kunde) desc, lower(b.zeitraum) desc limit 1;
$$;

drop function if exists bar_bestellen(jsonb, text, text);
create or replace function bar_bestellen(p_positionen jsonb, p_zahlart text, p_notiz text default null, p_raum text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_pos jsonb := '[]'::jsonb; v_summe numeric := 0; r record; v_art bar_artikel; v_menge int; v_id bigint; v_name text; v_text text := ''; v_raum text;
begin
  if meine_rolle() <> 'kunde' then raise exception 'KEIN_ZUGRIFF'; end if;
  if not (select aktiv from profiles where id = auth.uid()) then raise exception 'KONTO_GESPERRT'; end if;
  if not (select offen from bar_status where id = 1) then raise exception 'BAR_GESCHLOSSEN'; end if;
  if p_zahlart not in ('deckel','sofort') then raise exception 'UNGUELTIGE_ZAHLART'; end if;
  if jsonb_typeof(p_positionen) <> 'array' or jsonb_array_length(p_positionen) = 0 then raise exception 'NICHTS_BESTELLT'; end if;
  for r in select e.value as e from jsonb_array_elements(p_positionen) e loop
    select * into v_art from bar_artikel where id = r.e->>'id' and aktiv;
    if not found then raise exception 'ARTIKEL_UNBEKANNT'; end if;
    v_menge := coalesce((r.e->>'menge')::int, 1);
    if v_menge < 1 or v_menge > 20 then raise exception 'UNGUELTIGE_MENGE'; end if;
    if v_art.alkohol and not (select ab18 from profiles where id = auth.uid()) then raise exception 'NUR_AB_18'; end if;
    v_pos := v_pos || jsonb_build_array(jsonb_build_object('id', v_art.id, 'name', v_art.name, 'preis', v_art.preis, 'menge', v_menge, 'alkohol', v_art.alkohol));
    v_summe := v_summe + v_art.preis * v_menge;
    v_text := v_text || case when v_text = '' then '' else ', ' end || v_menge || '× ' || v_art.name;
  end loop;
  v_raum := coalesce(bar_raum_jetzt(auth.uid()), nullif(trim(coalesce(p_raum, '')), ''));
  insert into bar_bestellungen(kunde, positionen, summe, zahlart, notiz, raum)
  values (auth.uid(), v_pos, v_summe, p_zahlart, nullif(trim(coalesce(p_notiz, '')), ''), v_raum)
  returning id into v_id;
  select name into v_name from profiles where id = auth.uid();
  perform push_an_team('bar', 'Bar-Bestellung · ' || coalesce(v_name, 'Kunde') || coalesce(' · ' || v_raum, ''),
    v_text || ' · ' || replace(to_char(v_summe, 'FM9999990.00'), '.', ',') || ' € · ' || case p_zahlart when 'deckel' then 'auf Deckel' else 'zahlt sofort bar' end,
    'bar:' || v_id);
  perform log_aktion('bar_bestellen', jsonb_build_object('bestellung', v_id, 'summe', v_summe, 'zahlart', p_zahlart));
  return v_id;
end $$;

-- Team: servieren, Sofortzahlung als bezahlt markieren, stornieren. Kunde: eigene offene Bestellung stornieren.
create or replace function bar_status_setzen(p_id bigint, p_status text, p_bezahlt boolean default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_b bar_bestellungen; v_team boolean := meine_rolle() in ('admin','team');
begin
  select * into v_b from bar_bestellungen where id = p_id for update;
  if not found then raise exception 'NICHT_GEFUNDEN'; end if;
  if p_status not in ('offen','serviert','storniert') then raise exception 'UNGUELTIGER_STATUS'; end if;
  if not v_team then
    if v_b.kunde <> auth.uid() or v_b.status <> 'offen' or p_status <> 'storniert' then raise exception 'KEIN_ZUGRIFF'; end if;
  elsif not darf('eintragen') then raise exception 'KEIN_ZUGRIFF';
  end if;
  if v_b.bezahlt and p_status = 'storniert' then raise exception 'SCHON_BEZAHLT'; end if;
  update bar_bestellungen set status = p_status, bezahlt = coalesce(case when v_team then p_bezahlt end, bezahlt),
         erledigt_am = case when p_status <> 'offen' then now() end, erledigt_von = case when p_status <> 'offen' then auth.uid() end
   where id = p_id;
  perform log_aktion('bar_status_setzen', jsonb_build_object('bestellung', p_id, 'status', p_status, 'bezahlt', p_bezahlt));
end $$;

-- Team: Deckel eines Kunden abrechnen (alle servierten, unbezahlten Deckel-Bestellungen bekommen die Rechnungsnummer)
create or replace function bar_abrechnen(p_kunde uuid, p_rechnung text) returns numeric
language plpgsql security definer set search_path = public as $$
declare v_summe numeric;
begin
  if meine_rolle() not in ('admin','team') or not darf('zahlen') then raise exception 'KEIN_ZUGRIFF'; end if;
  if p_rechnung is null or length(trim(p_rechnung)) < 3 then raise exception 'RECHNUNG_FEHLT'; end if;
  select coalesce(sum(summe), 0) into v_summe from bar_bestellungen
   where kunde = p_kunde and zahlart = 'deckel' and status = 'serviert' and not bezahlt;
  update bar_bestellungen set bezahlt = true, rechnung = trim(p_rechnung)
   where kunde = p_kunde and zahlart = 'deckel' and status = 'serviert' and not bezahlt;
  perform log_aktion('bar_abrechnen', jsonb_build_object('kunde', p_kunde, 'rechnung', p_rechnung, 'summe', v_summe));
  return v_summe;
end $$;

-- Team: Ausweis 18+ bestätigen (schaltet Alkohol frei)
create or replace function bar_ab18_setzen(p_kunde uuid, p_an boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() not in ('admin','team') or not darf('kunden') then raise exception 'KEIN_ZUGRIFF'; end if;
  update profiles set ab18 = p_an where id = p_kunde;
  perform log_aktion('bar_ab18_setzen', jsonb_build_object('kunde', p_kunde, 'an', p_an));
end $$;

grant execute on function bar_daten(), bar_oeffnen(boolean), bar_bestellen(jsonb, text, text, text), bar_raum_jetzt(uuid),
  bar_status_setzen(bigint, text, boolean), bar_abrechnen(uuid, text), bar_ab18_setzen(uuid, boolean) to authenticated;

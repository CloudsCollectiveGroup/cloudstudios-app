-- 13 · Walk-In-Anfrage durch Kunden, Mikrofone kosten Credits, Aktionen mit Enddatum (Entscheidungen Cem, 09.12.2026)

-- ---------- Aktionen mit festem Enddatum (Berliner Zeit) ----------
create table if not exists aktionen (
  id   text primary key,
  name text not null,
  ab   timestamptz not null,
  bis  timestamptz not null
);
alter table aktionen enable row level security;
drop policy if exists aktionen_lesen on aktionen;
create policy aktionen_lesen on aktionen for select to authenticated using (true);
insert into aktionen(id, name, ab, bis) values
  ('weihnachten', 'Weihnachtsaktion 2026', '2026-12-01 00:00:00 Europe/Berlin', '2026-12-31 23:59:59.999 Europe/Berlin'),
  ('zwischen_den_jahren', 'Studio 1 zwischen den Jahren', '2026-12-01 00:00:00 Europe/Berlin', '2027-01-02 23:59:59.999 Europe/Berlin')
on conflict (id) do update set name = excluded.name, ab = excluded.ab, bis = excluded.bis;

create or replace function aktion_aktiv(p_id text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from aktionen where id = p_id and now() between ab and bis);
$$;

-- ---------- Mikrofone ----------
create table if not exists mikrofone (
  id text primary key,
  name text not null,
  credits numeric(4,2) not null,
  credits_mitglied numeric(4,2) not null,
  aktiv boolean not null default true
);
alter table mikrofone enable row level security;
drop policy if exists mikrofone_lesen on mikrofone;
create policy mikrofone_lesen on mikrofone for select to authenticated using (true);
insert into mikrofone(id, name, credits, credits_mitglied) values
  ('tlm103', 'Neumann TLM 103', 1, 0),
  ('u87', 'Neumann U87', 2, 1)
on conflict (id) do update set name = excluded.name, credits = excluded.credits, credits_mitglied = excluded.credits_mitglied;

alter table buchungen add column if not exists extras text[] not null default '{}';
alter table buchungen add column if not exists extra_credits numeric(6,2) not null default 0;
alter table buchungen add column if not exists walkin_von_kunde boolean not null default false;
alter table buchungen add column if not exists walkin_freigegeben_am timestamptz;

-- Mitglied = laufende Mitgliedschaft mit Tarif-Art „mitglied“ (nicht Label, nicht Basement)
create or replace function ist_mitglied(p_kunde uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from mitgliedschaften m join tarife t on t.id = m.tarif_id
                  where m.kunde = p_kunde and t.art = 'mitglied'
                    and m.aktiv_ab <= berlin_datum(now()) and (m.aktiv_bis is null or m.aktiv_bis >= berlin_datum(now())));
$$;

-- Preis eines Mikrofons für einen Kunden. Weihnachtsaktion: TLM 103 gratis, U87 50 %.
create or replace function mikro_preis(p_kunde uuid, p_mikro text) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare m mikrofone; v numeric;
begin
  select * into m from mikrofone where id = p_mikro and aktiv;
  if not found then raise exception 'MIKRO_UNBEKANNT'; end if;
  v := case when ist_mitglied(p_kunde) then m.credits_mitglied else m.credits end;
  if aktion_aktiv('weihnachten') then
    v := case p_mikro when 'tlm103' then 0 when 'u87' then round(v / 2, 2) else v end;
  end if;
  return v;
end $$;

-- ---------- Buchen mit Mikrofonen (ersetzt die Fassung aus 10) ----------
drop function if exists credits_buchen(text, timestamptz, numeric, uuid, text);
create or replace function credits_buchen(p_studio text, p_start timestamptz, p_stunden numeric, p_kunde uuid default null, p_notiz text default null,
  p_extras text[] default '{}')
returns bigint
language plpgsql security definer set search_path = public as $$
declare
  v_rolle text := meine_rolle();
  v_kunde uuid;
  v_st studios;
  v_bedarf numeric; v_offen numeric; v_nimm numeric; v_verfuegbar numeric;
  v_tag date; v_id bigint; r record; v_fuer boolean := false;
  v_extras text[] := coalesce(p_extras, '{}'); v_extra numeric := 0; v_std_bedarf numeric; e text;
begin
  if v_rolle is null then raise exception 'NICHT_ANGEMELDET'; end if;
  if v_rolle = 'kunde' then
    if p_kunde is not null and p_kunde <> auth.uid() then
      -- Producer mit Label-Recht bucht für einen Clouds-Records-Artist (nur dessen Label-Credits)
      if not darf_fuer_artist(p_kunde) then raise exception 'KEIN_ZUGRIFF'; end if;
      v_kunde := p_kunde; v_fuer := true;
    else
      v_kunde := auth.uid();
    end if;
  elsif v_rolle in ('admin','team') then
    if not darf('eintragen') then raise exception 'KEIN_ZUGRIFF'; end if;
    if p_kunde is null then raise exception 'KUNDE_FEHLT'; end if;
    if not (select aktiv from profiles where id = p_kunde) then raise exception 'KONTO_GESPERRT'; end if;
    v_kunde := p_kunde;
  else
    raise exception 'KEIN_ZUGRIFF';
  end if;

  select * into v_st from studios where id = p_studio;
  if not found or not v_st.aktiv then raise exception 'STUDIO_INAKTIV'; end if;
  if p_studio = 'lounge' then raise exception 'NUR_VERANSTALTUNG'; end if;
  if v_rolle = 'kunde' and not v_st.selbst_buchbar
     and not exists (select 1 from freigaben f where f.kunde = v_kunde and f.studio = p_studio) then
    raise exception 'NUR_AUF_ANFRAGE';
  end if;
  -- Clouds Records (Artists und Producer): schon ab 1 Stunde, z. B. zum Verlängern. Alle anderen: mindestens 2 Stunden.
  if p_stunden < 1 then raise exception 'MINDESTENS_1_STUNDE'; end if;
  if p_stunden < 2 and not ist_label_kunde(v_kunde) then raise exception 'MINDESTENS_2_STUNDEN'; end if;
  if p_stunden > 24 or (p_stunden * 2) <> floor(p_stunden * 2) then raise exception 'UNGUELTIGE_DAUER'; end if;
  if p_start < now() then raise exception 'VERGANGENHEIT'; end if;

  -- Pro Kunde nacheinander buchen, damit dasselbe Guthaben nie doppelt verwendet wird
  perform pg_advisory_xact_lock(hashtext('konto:' || v_kunde::text));
  perform anfragen_verfallen_lassen();

  v_tag := berlin_datum(p_start + make_interval(mins => (p_stunden * 60)::int) - interval '1 second');
  -- Credits müssen am Ende des Termins noch gültig sein; Beginn-Tag muss im Gültigkeitszeitraum liegen
  v_std_bedarf := round(p_stunden * v_st.credits_pro_std, 2);
  perform partner_grenze_pruefen(v_kunde, p_studio, p_start, v_std_bedarf);
  -- Mikrofone (13): Preis aus der Datenbank (Mitglied/Aktion), jedes Mikro nur einmal gleichzeitig
  if cardinality(v_extras) > 0 then
    if exists (select 1 from unnest(v_extras) x where x not in (select id from mikrofone where aktiv)) then raise exception 'MIKRO_UNBEKANNT'; end if;
    if cardinality(v_extras) <> (select count(distinct x) from unnest(v_extras) x) then raise exception 'MIKRO_UNBEKANNT'; end if;
    perform pg_advisory_xact_lock(hashtext('mikrofone'));
    if exists (select 1 from buchungen b2 where b2.status in ('angefragt','gebucht','geschlossen') and b2.extras && v_extras
                and b2.zeitraum && tstzrange(p_start, p_start + make_interval(mins => (p_stunden * 60)::int), '[)')) then
      raise exception 'MIKRO_VERGEBEN';
    end if;
    foreach e in array v_extras loop v_extra := v_extra + mikro_preis(v_kunde, e); end loop;
  end if;
  v_bedarf := v_std_bedarf + v_extra;

  select coalesce(sum(n.rest),0) into v_verfuegbar
    from nutzbare_posten(v_kunde, p_studio, v_tag) n
    join credit_posten p on p.id = n.posten
   where p.gueltig_ab <= berlin_datum(p_start) and (not v_fuer or p.art = 'label');
  if v_verfuegbar < v_bedarf then
    raise exception 'ZU_WENIG_CREDITS:%', trim_scale(greatest(0, floor((v_verfuegbar - v_extra) / v_st.credits_pro_std * 2) / 2));
  end if;

  begin
    insert into buchungen(studio, zeitraum, status, kunde, kn, credits, erstellt_von, notiz, extras, extra_credits)
    select p_studio, tstzrange(p_start, p_start + make_interval(mins => (p_stunden * 60)::int), '[)'),
           'gebucht', v_kunde, pr.kn, v_bedarf, auth.uid(), p_notiz, v_extras, v_extra
      from profiles pr where pr.id = v_kunde
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'SLOT_BELEGT';
  end;

  v_offen := v_bedarf;
  for r in select n.* from nutzbare_posten(v_kunde, p_studio, v_tag) n
             join credit_posten p on p.id = n.posten
            where p.gueltig_ab <= berlin_datum(p_start) and (not v_fuer or p.art = 'label') loop
    exit when v_offen <= 0;
    v_nimm := least(r.rest, v_offen);
    insert into zuordnungen(buchung, posten, credits) values (v_id, r.posten, v_nimm);
    v_offen := v_offen - v_nimm;
  end loop;

  insert into bewegungen(kunde, art, credits, buchung, von, notiz)
  values (v_kunde, 'buchung', -v_bedarf, v_id, auth.uid(), v_st.name || ', ' || p_stunden || ' Std.' || case when v_extra > 0 then ' + Mikrofone ' || trim_scale(v_extra) || ' Cr' else '' end);
  perform log_aktion('credits_buchen', jsonb_build_object('buchung', v_id, 'studio', p_studio, 'start', p_start, 'stunden', p_stunden, 'credits', v_bedarf, 'extras', v_extras));
  return v_id;
end $$;
grant execute on function credits_buchen(text, timestamptz, numeric, uuid, text, text[]) to authenticated;

-- Partner-Abrechnung ohne Mikrofon-Credits
create or replace function partner_abrechnung(p_monat date, p_partner text default null)
returns table(partner text, posten text, menge numeric, betrag numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_von date := date_trunc('month', p_monat)::date; v_bis date := monatsende(p_monat);
        v_partner text := case when meine_rolle() = 'admin' then p_partner else mein_partner() end;
begin
  if meine_rolle() not in ('admin','partner') then raise exception 'KEIN_ZUGRIFF'; end if;
  return query
  -- BlackClouds, Credits: Festbetrag je angerechneter Stunde (= angerechnete Credits / Credits pro Stunde).
  -- Späte Stornos zählen so weit, wie dem Kunden Credits angerechnet wurden (Mitglieder: halb).
  select s.partner, s.name || ' · Credit-Stunden', round(sum(greatest(0, b.credits - b.extra_credits) / s.credits_pro_std), 2),
         round(sum(greatest(0, b.credits - b.extra_credits) / s.credits_pro_std) * s.partner_eur_std, 2)
    from buchungen b join studios s on s.id = b.studio
   where s.partner_eur_std is not null and b.status in ('gebucht','storniert') and not b.erstattet
     and b.credits > 0
     and berlin_datum(lower(b.zeitraum)) between v_von and v_bis
     and (v_partner is null or s.partner = v_partner)
   group by s.partner, s.name, s.partner_eur_std, s.credits_pro_std
  union all
  -- BlackClouds, Walk-In: 70 % des vom Kunden gezahlten Bruttopreises
  select s.partner, s.name || ' · Walk-In (70 % brutto)', count(*)::numeric, round(sum(b.preis_brutto) * 0.7, 2)
    from buchungen b join studios s on s.id = b.studio
   where s.partner = 'blackclouds' and b.status = 'gebucht' and b.credits = 0 and b.preis_brutto is not null
     and berlin_datum(lower(b.zeitraum)) between v_von and v_bis
     and (v_partner is null or s.partner = v_partner)
   group by s.partner, s.name
  union all
  -- Basement: CloudStudios-Credits in Studio 3 (ohne Basement- und Bonus-Credits)
  -- Mikrofon-Credits (13) gehören CloudStudios und zählen nicht für Basement
  select 'basement', 'Studio 3 · CloudStudios-Credits', coalesce(sum(x.cr),0), coalesce(sum(x.cr),0) * 5
    from (select greatest(0, sum(z.credits) - max(b.extra_credits)) as cr
            from zuordnungen z join buchungen b on b.id = z.buchung join credit_posten p on p.id = z.posten
           where b.studio = 's3' and not b.erstattet and p.art not in ('basement','bonus')
             and berlin_datum(lower(b.zeitraum)) between v_von and v_bis
           group by b.id) x
  having (v_partner is null or v_partner = 'basement')
  union all
  -- Basement: Walk-In in Studio 3, 50 % vom Netto
  select 'basement', 'Studio 3 · Walk-In (50 % netto)', count(*)::numeric, round(coalesce(sum(b.preis_brutto),0) / 1.19 / 2, 2)
    from buchungen b
   where b.studio = 's3' and b.status = 'gebucht' and b.credits = 0 and b.preis_brutto is not null
     and berlin_datum(lower(b.zeitraum)) between v_von and v_bis
  having (v_partner is null or v_partner = 'basement');
  -- Basement-Pauschalen laufen seit 25.11.2026 nicht mehr über CloudStudios:
  -- Basement verwaltet sie selbst und blockiert die Zeiten als Eigennutzung (kein Anteil).
end $$;

-- ---------- Walk-In-Anfrage durch Kunden ----------
-- Kunde fragt an (grün), Cem gibt frei und schickt das Angebot, nach Zahlung „Zahlung bestätigen“ (blau).
create or replace function walkin_anfragen(p_studio text, p_start timestamptz, p_stunden numeric, p_notiz text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_st studios;
begin
  if meine_rolle() is distinct from 'kunde' then raise exception 'KEIN_ZUGRIFF'; end if;
  if not (select aktiv from profiles where id = auth.uid()) then raise exception 'KONTO_GESPERRT'; end if;
  if p_stunden not in (4, 8) then raise exception 'NUR_4_ODER_8_STUNDEN'; end if;
  select * into v_st from studios where id = p_studio;
  if not found or not v_st.aktiv or p_studio = 'lounge' then raise exception 'STUDIO_INAKTIV'; end if;
  if p_start < now() then raise exception 'VERGANGENHEIT'; end if;
  perform anfragen_verfallen_lassen();
  if (select count(*) from buchungen where kunde = auth.uid() and walkin_von_kunde and status = 'angefragt') >= 2 then
    raise exception 'ZU_VIELE_ANFRAGEN';
  end if;
  begin
    insert into buchungen(studio, zeitraum, status, kunde, kn, credits, reserviert_bis, erstellt_von, notiz, walkin_von_kunde)
    select p_studio, tstzrange(p_start, p_start + make_interval(mins => (p_stunden * 60)::int), '[)'), 'angefragt',
           auth.uid(), pr.kn, 0,
           greatest(p_start - interval '24 hours', least(now() + interval '24 hours', p_start), now() + interval '3 hours'),
           auth.uid(), coalesce(nullif(trim(coalesce(p_notiz, '')), ''), 'Walk-In-Anfrage über die App'), true
      from profiles pr where pr.id = auth.uid()
    returning id into v_id;
  exception when exclusion_violation then raise exception 'SLOT_BELEGT';
  end;
  perform log_aktion('walkin_anfragen', jsonb_build_object('buchung', v_id, 'studio', p_studio, 'start', p_start, 'stunden', p_stunden));
  return v_id;
end $$;

-- Nur Cem: Anfrage freigeben und Angebot (Nummer + Preis) hinterlegen. Gebucht ist erst nach Zahlung.
create or replace function walkin_freigeben(p_buchung bigint, p_angebot text, p_preis_brutto numeric) returns void
language plpgsql security definer set search_path = public as $$
declare b buchungen;
begin
  if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  select * into b from buchungen where id = p_buchung for update;
  if not found or not b.walkin_von_kunde or b.status <> 'angefragt' then raise exception 'NICHT_ANGEFRAGT'; end if;
  if p_angebot is null or length(trim(p_angebot)) < 3 then raise exception 'ANGEBOT_FEHLT'; end if;
  if p_preis_brutto is null or p_preis_brutto <= 0 then raise exception 'PREIS_FEHLT'; end if;
  update buchungen set walkin_freigegeben_am = now(), angebot = trim(p_angebot), preis_brutto = p_preis_brutto,
         reserviert_bis = greatest(reserviert_bis, least(lower(zeitraum), now() + interval '48 hours'))
   where id = p_buchung;
  perform push_an(b.kunde, 'bestaetigt', 'Walk-In: Angebot ist da',
    (select name from studios where id = b.studio) || ' · ' || push_zeit(lower(b.zeitraum)) || ' · ' || trim(p_angebot)
      || ' · ' || replace(to_char(p_preis_brutto, 'FM99990.00'), '.', ',') || ' € – gebucht ist es nach Zahlungseingang.', null, 'b' || b.id);
  perform log_aktion('walkin_freigeben', jsonb_build_object('buchung', p_buchung, 'angebot', p_angebot, 'preis', p_preis_brutto));
end $$;

create or replace function zahlung_bestaetigen(p_buchung bigint, p_rechnung text default null)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not darf('aufladen') then raise exception 'KEIN_ZUGRIFF'; end if;
  -- Walk-In-Anfrage eines Kunden: erst nach Freigabe durch Cem (Angebot raus)
  if exists (select 1 from buchungen where id = p_buchung and walkin_von_kunde and walkin_freigegeben_am is null) then
    raise exception 'NICHT_FREIGEGEBEN';
  end if;
  update buchungen set status = 'gebucht', rechnung = coalesce(p_rechnung, rechnung), reserviert_bis = null
   where id = p_buchung and status = 'angefragt';
  if not found then raise exception 'NICHT_ANGEFRAGT'; end if;
  perform log_aktion('zahlung_bestaetigen', jsonb_build_object('buchung', p_buchung, 'rechnung', p_rechnung));
end $$;

create or replace function anfrage_neu(p_art text, p_text text, p_daten jsonb default null, p_studio text default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if meine_rolle() is null then raise exception 'NICHT_ANGEMELDET'; end if;
  if p_art not in ('paket','event','bestellung','problem','s5','label') then raise exception 'UNGUELTIGE_ART'; end if;
  if p_art = 'label' and not exists (select 1 from mitgliedschaften m join tarife t on t.id = m.tarif_id where m.kunde = auth.uid() and t.art = 'label' and (m.aktiv_bis is null or m.aktiv_bis >= current_date)) then raise exception 'KEIN_ZUGRIFF'; end if;
  if p_text is null or length(trim(p_text)) < 3 then raise exception 'TEXT_FEHLT'; end if;
  -- Bonus/Extra-Stunden im Shop nur während der Weihnachtsaktion (13)
  if p_art = 'bestellung' and not aktion_aktiv('weihnachten')
     and exists (select 1 from jsonb_array_elements(coalesce(p_daten->'posten', '[]'::jsonb)) x where coalesce((x->>'bonus')::numeric, 0) > 0) then
    raise exception 'AKTION_BEENDET';
  end if;
  insert into anfragen(kunde, studio, wunsch, art, daten) values (auth.uid(), p_studio, p_text, p_art, p_daten) returning id into v_id;
  perform log_aktion('anfrage_neu', jsonb_build_object('anfrage', v_id, 'art', p_art));
  return v_id;
end $$;

-- ---------- Zusatzdaten für die App ----------
create or replace function app_zusatz(p_von timestamptz default now() - interval '63 days', p_bis timestamptz default now() + interval '120 days') returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_rolle text := meine_rolle(); v_team boolean; v_ich uuid := auth.uid();
begin
  if v_rolle is null then raise exception 'NICHT_ANGEMELDET'; end if;
  v_team := v_rolle in ('admin','team');
  return jsonb_build_object(
    'aktionen', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'bis', bis)) from aktionen where now() between ab and bis), '[]'::jsonb),
    'mikro_preise', coalesce((select jsonb_object_agg(id, mikro_preis(v_ich, id)) from mikrofone where aktiv), '{}'::jsonb),
    'mikro_preise_normal', coalesce((select jsonb_object_agg(id, case when aktion_aktiv('weihnachten') then case id when 'tlm103' then 0 when 'u87' then round(credits / 2, 2) else credits end else credits end) from mikrofone where aktiv), '{}'::jsonb),
    'mikros_belegt', coalesce((select jsonb_agg(jsonb_build_object('mikro', x, 'beginn', lower(b.zeitraum), 'ende', upper(b.zeitraum)))
        from buchungen b, unnest(b.extras) x
       where b.status in ('angefragt','gebucht','geschlossen') and b.zeitraum && tstzrange(p_von, p_bis)), '[]'::jsonb),
    'buchungen', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'extras', b.extras, 'extra_credits', b.extra_credits,
          'walkin_kunde', b.walkin_von_kunde, 'freigegeben', b.walkin_freigegeben_am is not null,
          'angebot', b.angebot, 'preis', b.preis_brutto))
        from buchungen b
       where b.zeitraum && tstzrange(p_von, p_bis) and (cardinality(b.extras) > 0 or b.walkin_von_kunde)
         and (v_team or b.kunde = v_ich or b.erstellt_von = v_ich)), '[]'::jsonb));
end $$;

revoke execute on function app_zusatz(timestamptz, timestamptz), walkin_anfragen(text, timestamptz, numeric, text), walkin_freigeben(bigint, text, numeric),
  mikro_preis(uuid, text), ist_mitglied(uuid), aktion_aktiv(text) from public, anon;
grant execute on function app_zusatz(timestamptz, timestamptz), walkin_anfragen(text, timestamptz, numeric, text), walkin_freigeben(bigint, text, numeric),
  mikro_preis(uuid, text), ist_mitglied(uuid), aktion_aktiv(text), zahlung_bestaetigen(bigint, text), anfrage_neu(text, text, jsonb, text) to authenticated;

-- ---------- Live-Aktualisierung (Supabase Realtime) ----------
-- Die App lädt neu, sobald sich Bar, Buchungen oder Anfragen ändern. Jeder bekommt nur Änderungen an Zeilen, die er lesen darf.
do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['bar_status','bar_bestellungen','buchungen','anfragen'] loop
      if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

-- ---------- Bar: Getränke als „gerade aus“ markieren (Cem und Team mit Recht „eintragen“) ----------
-- Ausverkaufte Getränke bleiben auf der Karte sichtbar, sind aber nicht bestellbar (bar_bestellen prüft aktiv).
create or replace function bar_artikel_setzen(p_id text, p_aktiv boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() not in ('admin','team') or not darf('eintragen') then raise exception 'KEIN_ZUGRIFF'; end if;
  update bar_artikel set aktiv = p_aktiv where id = p_id;
  if not found then raise exception 'ARTIKEL_UNBEKANNT'; end if;
  perform log_aktion('bar_artikel_setzen', jsonb_build_object('artikel', p_id, 'aktiv', p_aktiv));
end $$;
grant execute on function bar_artikel_setzen(text, boolean) to authenticated;

create or replace function bar_daten() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_rolle text := meine_rolle(); v_team boolean; v jsonb;
begin
  if v_rolle is null then raise exception 'NICHT_ANGEMELDET'; end if;
  v_team := v_rolle in ('admin','team');
  select jsonb_build_object(
    'offen', s.offen, 'seit', s.seit,
    'ab18', coalesce((select ab18 from profiles where id = auth.uid()), false),
    'deckel_erlaubt', coalesce((select deckel_erlaubt from profiles where id = auth.uid()), false),
    'deckel_kunden', case when v_team then coalesce((select jsonb_agg(id) from profiles where deckel_erlaubt), '[]'::jsonb) else '[]'::jsonb end,
    'raum_jetzt', bar_raum_jetzt(auth.uid()),
    'team', v_team, 'admin', v_rolle = 'admin',
    'artikel', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'kategorie', a.kategorie, 'name', a.name, 'zutaten', a.zutaten,
                 'preis', a.preis, 'alkohol', a.alkohol, 'aktiv', a.aktiv) order by a.sort, a.name) from bar_artikel a), '[]'::jsonb),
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

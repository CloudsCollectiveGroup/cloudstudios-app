-- 15 · Deckel-System: Limit pro Kunde, Monatsinfo am Ersten, Übersicht (Cem, 09.12.2026)

alter table profiles add column if not exists deckel_limit numeric(8,2) check (deckel_limit is null or deckel_limit > 0);

-- Nur Cem: Limit setzen (null = kein Limit)
create or replace function bar_deckel_limit_setzen(p_kunde uuid, p_limit numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  if p_limit is not null and p_limit <= 0 then raise exception 'UNGUELTIGE_MENGE'; end if;
  update profiles set deckel_limit = p_limit where id = p_kunde;
  perform log_aktion('bar_deckel_limit_setzen', jsonb_build_object('kunde', p_kunde, 'limit', p_limit));
end $$;

create or replace function bar_bestellen(p_positionen jsonb, p_zahlart text, p_notiz text default null, p_raum text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_pos jsonb := '[]'::jsonb; v_summe numeric := 0; v_rabatt numeric := bar_rabatt_von(auth.uid()); r record; v_art bar_artikel; v_menge int; v_id bigint; v_name text; v_text text := ''; v_raum text; v_offen numeric;
begin
  -- Bestellen dürfen alle mit Zugang (Kunden, Team, Cem, Partner) – Deckel nur mit Freigabe (14)
  if meine_rolle() is null then raise exception 'NICHT_ANGEMELDET'; end if;
  if not (select aktiv from profiles where id = auth.uid()) then raise exception 'KONTO_GESPERRT'; end if;
  if not (select offen from bar_status where id = 1) then raise exception 'BAR_GESCHLOSSEN'; end if;
  if p_zahlart not in ('deckel','sofort') then raise exception 'UNGUELTIGE_ZAHLART'; end if;
  if p_zahlart = 'deckel' and not coalesce((select deckel_erlaubt from profiles where id = auth.uid()), false) then raise exception 'DECKEL_NICHT_FREIGEGEBEN'; end if;
  if jsonb_typeof(p_positionen) <> 'array' or jsonb_array_length(p_positionen) = 0 then raise exception 'NICHTS_BESTELLT'; end if;
  for r in select e.value as e from jsonb_array_elements(p_positionen) e loop
    select * into v_art from bar_artikel where id = r.e->>'id' and aktiv;
    if not found then raise exception 'ARTIKEL_UNBEKANNT'; end if;
    v_menge := coalesce((r.e->>'menge')::int, 1);
    if v_menge < 1 or v_menge > 20 then raise exception 'UNGUELTIGE_MENGE'; end if;
    v_pos := v_pos || jsonb_build_array(jsonb_build_object('id', v_art.id, 'name', v_art.name, 'preis', v_art.preis, 'menge', v_menge, 'alkohol', v_art.alkohol));
    v_summe := v_summe + v_art.preis * v_menge;
    v_text := v_text || case when v_text = '' then '' else ', ' end || v_menge || '× ' || v_art.name;
  end loop;
  v_summe := round(v_summe * (100 - v_rabatt) / 100, 2);
  -- Deckel-Limit (15): offener Deckel + neue Bestellung darf das Limit nicht überschreiten
  if p_zahlart = 'deckel' and (select deckel_limit from profiles where id = auth.uid()) is not null then
    v_offen := coalesce((select sum(summe) from bar_bestellungen where kunde = auth.uid() and zahlart = 'deckel' and not bezahlt and status <> 'storniert'), 0);
    if v_offen + v_summe > (select deckel_limit from profiles where id = auth.uid()) then
      raise exception 'DECKEL_LIMIT:%', trim_scale(greatest(0, (select deckel_limit from profiles where id = auth.uid()) - v_offen));
    end if;
  end if;
  v_raum := coalesce(bar_raum_jetzt(auth.uid()), nullif(trim(coalesce(p_raum, '')), ''));
  insert into bar_bestellungen(kunde, positionen, summe, zahlart, notiz, raum, rabatt)
  values (auth.uid(), v_pos, v_summe, p_zahlart, nullif(trim(coalesce(p_notiz, '')), ''), v_raum, v_rabatt)
  returning id into v_id;
  select name into v_name from profiles where id = auth.uid();
  perform push_an_team('bar', 'Bar-Bestellung · ' || coalesce(v_name, 'Kunde') || coalesce(' · ' || v_raum, ''),
    v_text || ' · ' || replace(to_char(v_summe, 'FM9999990.00'), '.', ',') || ' €' || case when v_rabatt > 0 then ' (−' || trim_scale(v_rabatt) || ' %)' else '' end || ' · ' || case p_zahlart when 'deckel' then 'auf Deckel' else 'zahlt sofort bar' end,
    'bar:' || v_id);
  perform log_aktion('bar_bestellen', jsonb_build_object('bestellung', v_id, 'summe', v_summe, 'zahlart', p_zahlart));
  return v_id;
end $$;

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
    'team', v_team, 'admin', v_rolle = 'admin', 'ich', auth.uid(), 'rolle', v_rolle,
    'rabatt', bar_rabatt_von(auth.uid()),
    'deckel_limit', (select deckel_limit from profiles where id = auth.uid()),
    'deckel_limits', case when v_team then coalesce((select jsonb_object_agg(id, deckel_limit) from profiles where deckel_limit is not null), '{}'::jsonb) else '{}'::jsonb end,
    'rabatte', case when v_team then coalesce((select jsonb_object_agg(id, bar_rabatt_von(id)) from profiles where bar_rabatt > 0 or ist_label_kunde(id)), '{}'::jsonb) else '{}'::jsonb end,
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

-- Monatsinfo: am Ersten bekommt jeder mit offenem Deckel aus dem Vormonat eine Mitteilung, Cem eine Übersicht. Nur einmal pro Monat.
create table if not exists deckel_meldungen (
  monat date not null,
  kunde uuid not null references profiles(id),
  summe numeric(10,2) not null,
  am timestamptz not null default now(),
  primary key (monat, kunde)
);
alter table deckel_meldungen enable row level security;

create or replace function deckel_monatsinfo(p_heute date default null) returns int
language plpgsql security definer set search_path = public as $$
declare v_heute date := coalesce(p_heute, berlin_datum(now())); v_monat date := (date_trunc('month', v_heute) - interval '1 month')::date; r record; n int := 0; v_ges numeric := 0;
        v_name text := to_char(v_monat, 'TMMonth YYYY');
begin
  if extract(day from v_heute) <> 1 then return 0; end if;
  for r in select b.kunde, sum(b.summe) as summe from bar_bestellungen b
            where b.zahlart = 'deckel' and not b.bezahlt and b.status = 'serviert'
              and berlin_datum(b.erstellt_am) < date_trunc('month', v_heute)::date
              and not exists (select 1 from deckel_meldungen m where m.monat = v_monat and m.kunde = b.kunde)
            group by b.kunde loop
    insert into deckel_meldungen(monat, kunde, summe) values (v_monat, r.kunde, r.summe);
    perform push_an(r.kunde, 'bestaetigt', 'Dein Deckel ' || v_name,
      replace(to_char(r.summe, 'FM99990.00'), '.', ',') || ' € · Die Rechnung von LiquidClouds folgt per E-Mail. Ab heute startet dein Deckel neu.', null, 'deckel:' || v_monat);
    n := n + 1; v_ges := v_ges + r.summe;
  end loop;
  if n > 0 then
    perform push_an_team('bar', 'Deckel abrechnen · ' || v_name, n || ' Kunden · ' || replace(to_char(v_ges, 'FM999990.00'), '.', ',') || ' € offen. Unter Mehr › Bar abrechnen.', 'deckel:' || v_monat);
  end if;
  return n;
end $$;

-- Täglich 9:05 Uhr prüfen (läuft nur am Ersten wirklich)
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule('deckel-monat') where exists (select 1 from cron.job where jobname = 'deckel-monat');
    perform cron.schedule('deckel-monat', '5 8 * * *', 'select public.deckel_monatsinfo()');
  end if;
end $$;

revoke execute on function bar_deckel_limit_setzen(uuid, numeric), deckel_monatsinfo(date) from public, anon;
grant execute on function bar_deckel_limit_setzen(uuid, numeric), bar_bestellen(jsonb, text, text, text), bar_daten() to authenticated;

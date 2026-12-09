-- 17 · Getränkeschrank (Selbstbedienung), wenn die Bar zu ist (Cem, 09.12.2026)
-- Ausgewählte Personen nehmen Getränke aus dem Schrank und buchen sie selbst nach (Zettel oder bar).
-- Automatisch: Cem, Team, Clouds Records (Artists/Producer). Weitere per Schalter durch Cem.

alter table profiles add column if not exists schrank_erlaubt boolean not null default false;
alter table bar_artikel add column if not exists im_schrank boolean not null default false;
alter table bar_bestellungen add column if not exists schrank boolean not null default false;
update bar_artikel set im_schrank = true where kategorie in ('Wasser','Softgetränke');

create or replace function darf_schrank(p_nutzer uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select aktiv and (schrank_erlaubt or rolle in ('admin','team')) from profiles where id = p_nutzer), false) or ist_label_kunde(p_nutzer);
$$;

create or replace function bar_schrank_setzen(p_nutzer uuid, p_an boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  update profiles set schrank_erlaubt = p_an where id = p_nutzer;
  perform log_aktion('bar_schrank_setzen', jsonb_build_object('nutzer', p_nutzer, 'an', p_an));
end $$;

create or replace function bar_artikel_schrank(p_id text, p_an boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() not in ('admin','team') or not darf('eintragen') then raise exception 'KEIN_ZUGRIFF'; end if;
  update bar_artikel set im_schrank = p_an where id = p_id;
  if not found then raise exception 'ARTIKEL_UNBEKANNT'; end if;
end $$;

create or replace function bar_bestellen(p_positionen jsonb, p_zahlart text, p_notiz text default null, p_raum text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_schrank boolean := false; v_pos jsonb := '[]'::jsonb; v_summe numeric := 0; v_rabatt numeric := bar_rabatt_von(auth.uid()); r record; v_art bar_artikel; v_menge int; v_id bigint; v_name text; v_text text := ''; v_raum text; v_offen numeric;
begin
  -- Bestellen dürfen alle mit Zugang (Kunden, Team, Cem, Partner) – Deckel nur mit Freigabe (14)
  if meine_rolle() is null then raise exception 'NICHT_ANGEMELDET'; end if;
  if not (select aktiv from profiles where id = auth.uid()) then raise exception 'KONTO_GESPERRT'; end if;
  -- Bar zu (17): Selbstbedienung aus dem Schrank – nur freigeschaltete Personen, nur Schrank-Getränke, wird direkt als genommen erfasst
  if not (select offen from bar_status where id = 1) then
    if not darf_schrank(auth.uid()) then raise exception 'BAR_GESCHLOSSEN'; end if;
    v_schrank := true;
  end if;
  if p_zahlart not in ('deckel','sofort','einladung') then raise exception 'UNGUELTIGE_ZAHLART'; end if;
  -- Einladung (16): nur Cem, Getränke aufs Haus (als Bewirtung erfasst, voller Wert, kein Rabatt)
  if p_zahlart = 'einladung' then
    if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
    v_rabatt := 0;
  end if;
  if p_zahlart = 'deckel' and not coalesce((select deckel_erlaubt from profiles where id = auth.uid()), false) then raise exception 'DECKEL_NICHT_FREIGEGEBEN'; end if;
  if jsonb_typeof(p_positionen) <> 'array' or jsonb_array_length(p_positionen) = 0 then raise exception 'NICHTS_BESTELLT'; end if;
  for r in select e.value as e from jsonb_array_elements(p_positionen) e loop
    select * into v_art from bar_artikel where id = r.e->>'id' and aktiv;
    if not found then raise exception 'ARTIKEL_UNBEKANNT'; end if;
    if v_schrank and not v_art.im_schrank then raise exception 'NICHT_IM_SCHRANK'; end if;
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
  insert into bar_bestellungen(kunde, positionen, summe, zahlart, notiz, raum, rabatt, bezahlt, status, erledigt_am, schrank)
  values (auth.uid(), v_pos, v_summe, p_zahlart, nullif(trim(coalesce(p_notiz, '')), ''), v_raum, v_rabatt, p_zahlart = 'einladung',
          case when v_schrank then 'serviert' else 'offen' end, case when v_schrank then now() end, v_schrank)
  returning id into v_id;
  select name into v_name from profiles where id = auth.uid();
  perform push_an_team('bar', case when v_schrank then 'Schrank · ' else 'Bar-Bestellung · ' end || coalesce(v_name, 'Kunde') || coalesce(' · ' || v_raum, ''),
    v_text || ' · ' || replace(to_char(v_summe, 'FM9999990.00'), '.', ',') || ' €' || case when v_rabatt > 0 then ' (−' || trim_scale(v_rabatt) || ' %)' else '' end || ' · ' || case p_zahlart when 'deckel' then 'auf Deckel' when 'einladung' then 'Einladung · aufs Haus' else 'zahlt sofort bar' end,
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
    'schrank', darf_schrank(auth.uid()),
    'schrank_nutzer', case when v_team then coalesce((select jsonb_agg(id) from profiles where schrank_erlaubt), '[]'::jsonb) else '[]'::jsonb end,
    'deckel_limit', (select deckel_limit from profiles where id = auth.uid()),
    'deckel_limits', case when v_team then coalesce((select jsonb_object_agg(id, deckel_limit) from profiles where deckel_limit is not null), '{}'::jsonb) else '{}'::jsonb end,
    'rabatte', case when v_team then coalesce((select jsonb_object_agg(id, bar_rabatt_von(id)) from profiles where bar_rabatt > 0 or ist_label_kunde(id)), '{}'::jsonb) else '{}'::jsonb end,
    'artikel', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'kategorie', a.kategorie, 'name', a.name, 'zutaten', a.zutaten,
                 'preis', a.preis, 'alkohol', a.alkohol, 'aktiv', a.aktiv, 'schrank', a.im_schrank) order by a.sort, a.name) from bar_artikel a), '[]'::jsonb),
    'bestellungen', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'kunde', b.kunde, 'name', p.name, 'kn', p.kn,
                 'positionen', b.positionen, 'summe', b.summe, 'zahlart', b.zahlart, 'status', b.status, 'bezahlt', b.bezahlt,
                 'rechnung', b.rechnung, 'notiz', b.notiz, 'raum', b.raum, 'am', b.erstellt_am, 'schrank', b.schrank) order by b.erstellt_am desc)
               from bar_bestellungen b join profiles p on p.id = b.kunde
              where (v_team or b.kunde = auth.uid())
                and (b.erstellt_am > now() - interval '45 days' or (b.zahlart = 'deckel' and not b.bezahlt and b.status <> 'storniert'))), '[]'::jsonb),
    'ab18_kunden', case when v_team then coalesce((select jsonb_agg(id) from profiles where ab18), '[]'::jsonb) else '[]'::jsonb end
  ) into v from bar_status s where s.id = 1;
  return v;
end $$;

revoke execute on function darf_schrank(uuid), bar_schrank_setzen(uuid, boolean), bar_artikel_schrank(text, boolean) from public, anon;
grant execute on function darf_schrank(uuid), bar_schrank_setzen(uuid, boolean), bar_artikel_schrank(text, boolean), bar_bestellen(jsonb, text, text, text), bar_daten() to authenticated;

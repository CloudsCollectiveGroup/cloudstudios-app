-- 12 · Bar-Deckel nur mit Freigabe durch den Admin (Entscheidung Cem, 09.12.2026)
-- Ausweis-Check 18+ in der App entfällt (App-Zugang nur für Kunden ab 18, Entscheidung Cem 09.12.2026).
-- Standard: kein Deckel. Ohne Freigabe nur Sofortzahlung (bar). Die Regel prüft die Datenbank.

alter table profiles add column if not exists deckel_erlaubt boolean not null default false;

create or replace function bar_deckel_setzen(p_kunde uuid, p_an boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  update profiles set deckel_erlaubt = p_an where id = p_kunde;
  perform log_aktion('bar_deckel_setzen', jsonb_build_object('kunde', p_kunde, 'an', p_an));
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
    'team', v_team, 'admin', v_rolle = 'admin',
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

create or replace function bar_bestellen(p_positionen jsonb, p_zahlart text, p_notiz text default null, p_raum text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_pos jsonb := '[]'::jsonb; v_summe numeric := 0; r record; v_art bar_artikel; v_menge int; v_id bigint; v_name text; v_text text := ''; v_raum text;
begin
  if meine_rolle() <> 'kunde' then raise exception 'KEIN_ZUGRIFF'; end if;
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

grant execute on function bar_deckel_setzen(uuid, boolean), bar_daten(), bar_bestellen(jsonb, text, text, text) to authenticated;

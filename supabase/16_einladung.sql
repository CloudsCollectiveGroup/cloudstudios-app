-- 16 · Einladungen: Getränke aufs Haus für Gespräche im Studio (Cem, 09.12.2026)
-- Nur Cem und Team können „Einladung“ wählen. Erfasst wird der volle Wert als Bewirtung, berechnet wird nichts.

alter table bar_bestellungen drop constraint if exists bar_bestellungen_zahlart_check;
alter table bar_bestellungen add constraint bar_bestellungen_zahlart_check check (zahlart in ('deckel','sofort','einladung'));

create or replace function bar_bestellen(p_positionen jsonb, p_zahlart text, p_notiz text default null, p_raum text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_pos jsonb := '[]'::jsonb; v_summe numeric := 0; v_rabatt numeric := bar_rabatt_von(auth.uid()); r record; v_art bar_artikel; v_menge int; v_id bigint; v_name text; v_text text := ''; v_raum text; v_offen numeric;
begin
  -- Bestellen dürfen alle mit Zugang (Kunden, Team, Cem, Partner) – Deckel nur mit Freigabe (14)
  if meine_rolle() is null then raise exception 'NICHT_ANGEMELDET'; end if;
  if not (select aktiv from profiles where id = auth.uid()) then raise exception 'KONTO_GESPERRT'; end if;
  if not (select offen from bar_status where id = 1) then raise exception 'BAR_GESCHLOSSEN'; end if;
  if p_zahlart not in ('deckel','sofort','einladung') then raise exception 'UNGUELTIGE_ZAHLART'; end if;
  -- Einladung (16): nur Cem und Team, Getränke aufs Haus (als Bewirtung erfasst, voller Wert, kein Rabatt)
  if p_zahlart = 'einladung' then
    if meine_rolle() not in ('admin','team') then raise exception 'KEIN_ZUGRIFF'; end if;
    v_rabatt := 0;
  end if;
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
  insert into bar_bestellungen(kunde, positionen, summe, zahlart, notiz, raum, rabatt, bezahlt)
  values (auth.uid(), v_pos, v_summe, p_zahlart, nullif(trim(coalesce(p_notiz, '')), ''), v_raum, v_rabatt, p_zahlart = 'einladung')
  returning id into v_id;
  select name into v_name from profiles where id = auth.uid();
  perform push_an_team('bar', 'Bar-Bestellung · ' || coalesce(v_name, 'Kunde') || coalesce(' · ' || v_raum, ''),
    v_text || ' · ' || replace(to_char(v_summe, 'FM9999990.00'), '.', ',') || ' €' || case when v_rabatt > 0 then ' (−' || trim_scale(v_rabatt) || ' %)' else '' end || ' · ' || case p_zahlart when 'deckel' then 'auf Deckel' when 'einladung' then 'Einladung · aufs Haus' else 'zahlt sofort bar' end,
    'bar:' || v_id);
  perform log_aktion('bar_bestellen', jsonb_build_object('bestellung', v_id, 'summe', v_summe, 'zahlart', p_zahlart));
  return v_id;
end $$;

grant execute on function bar_bestellen(jsonb, text, text, text) to authenticated;

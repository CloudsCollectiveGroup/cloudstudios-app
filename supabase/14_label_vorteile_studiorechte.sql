-- 14 · Clouds Records: Mikrofone gratis · Getränke-Rabatt 25 % · Studio-Rechte pro Kunde · Bar-Bestellung für alle Zugänge (Cem, 09.12.2026)

alter table profiles add column if not exists bar_rabatt numeric(5,2) not null default 0 check (bar_rabatt between 0 and 100);
alter table profiles add column if not exists studios_gesperrt text[] not null default '{}';
alter table bar_bestellungen add column if not exists rabatt numeric(5,2) not null default 0;

-- Getränke-Rabatt: Clouds Records (Artists/Producer) automatisch 25 %, sonst wie von Cem gesetzt (z. B. Team, Partner)
create or replace function bar_rabatt_von(p_nutzer uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select greatest(coalesce((select bar_rabatt from profiles where id = p_nutzer), 0), case when ist_label_kunde(p_nutzer) then 25 else 0 end);
$$;

create or replace function bar_rabatt_setzen(p_nutzer uuid, p_prozent numeric) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  if p_prozent < 0 or p_prozent > 100 then raise exception 'UNGUELTIGE_MENGE'; end if;
  update profiles set bar_rabatt = p_prozent where id = p_nutzer;
  perform log_aktion('bar_rabatt_setzen', jsonb_build_object('nutzer', p_nutzer, 'prozent', p_prozent));
end $$;

-- Studio-Rechte pro Kunde: Studio 1, 3, 4 sperren/freigeben; Studio 5 über die bestehende Freigabeliste
create or replace function studio_recht_setzen(p_kunde uuid, p_studio text, p_an boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  if p_studio not in ('s1','s3','s4','s5') then raise exception 'STUDIO_INAKTIV'; end if;
  if p_studio = 's5' then
    if p_an then insert into freigaben(kunde, studio, von) values (p_kunde, 's5', auth.uid()) on conflict do nothing;
    else delete from freigaben where kunde = p_kunde and studio = 's5'; end if;
  else
    update profiles set studios_gesperrt = case when p_an then array_remove(studios_gesperrt, p_studio)
                                                else array(select distinct x from unnest(studios_gesperrt || p_studio) x) end
     where id = p_kunde;
  end if;
  perform log_aktion('studio_recht_setzen', jsonb_build_object('kunde', p_kunde, 'studio', p_studio, 'an', p_an));
end $$;

create or replace function mikro_preis(p_kunde uuid, p_mikro text) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare m mikrofone; v numeric;
begin
  select * into m from mikrofone where id = p_mikro and aktiv;
  if not found then raise exception 'MIKRO_UNBEKANNT'; end if;
  -- Clouds Records (Artists und Producer): Mikrofone immer gratis (14)
  if ist_label_kunde(p_kunde) then return 0; end if;
  v := case when ist_mitglied(p_kunde) then m.credits_mitglied else m.credits end;
  if aktion_aktiv('weihnachten') then
    v := case p_mikro when 'tlm103' then 0 when 'u87' then round(v / 2, 2) else v end;
  end if;
  return v;
end $$;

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
  -- Studio-Rechte pro Kunde (14): von Cem gesperrte Studios kann der Kunde nicht selbst buchen
  if v_rolle = 'kunde' and p_studio = any(coalesce((select studios_gesperrt from profiles where id = v_kunde), '{}')) then
    raise exception 'STUDIO_GESPERRT';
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

create or replace function app_zusatz(p_von timestamptz default now() - interval '63 days', p_bis timestamptz default now() + interval '120 days') returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_rolle text := meine_rolle(); v_team boolean; v_ich uuid := auth.uid();
begin
  if v_rolle is null then raise exception 'NICHT_ANGEMELDET'; end if;
  v_team := v_rolle in ('admin','team');
  return jsonb_build_object(
    'aktionen', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'bis', bis)) from aktionen where now() between ab and bis), '[]'::jsonb),
    'mikro_preise', coalesce((select jsonb_object_agg(id, mikro_preis(v_ich, id)) from mikrofone where aktiv), '{}'::jsonb),
    -- für Buchungen eines Producers für einen Clouds-Records-Artist: Mikrofone gratis
    'mikro_preise_normal', coalesce((select jsonb_object_agg(id, 0) from mikrofone where aktiv), '{}'::jsonb),
    'studios_gesperrt', case when v_team then coalesce((select jsonb_object_agg(id, studios_gesperrt) from profiles where cardinality(studios_gesperrt) > 0), '{}'::jsonb)
                        else jsonb_build_object(v_ich::text, coalesce((select studios_gesperrt from profiles where id = v_ich), '{}')) end,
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

create or replace function bar_bestellen(p_positionen jsonb, p_zahlart text, p_notiz text default null, p_raum text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_pos jsonb := '[]'::jsonb; v_summe numeric := 0; v_rabatt numeric := bar_rabatt_von(auth.uid()); r record; v_art bar_artikel; v_menge int; v_id bigint; v_name text; v_text text := ''; v_raum text;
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

revoke execute on function bar_rabatt_von(uuid), bar_rabatt_setzen(uuid, numeric), studio_recht_setzen(uuid, text, boolean) from public, anon;
grant execute on function bar_rabatt_von(uuid), bar_rabatt_setzen(uuid, numeric), studio_recht_setzen(uuid, text, boolean),
  bar_bestellen(jsonb, text, text, text), bar_daten(), app_zusatz(timestamptz, timestamptz), mikro_preis(uuid, text) to authenticated;

-- Getränkekarte: Fuze Tea in zwei Sorten (0,2 l), Stand 09.12.2026
update bar_artikel set name = 'Fuze Tea Zitrone', zutaten = '0,2 l', preis = 3.00 where id = 'fuze-tea';
insert into bar_artikel(id, kategorie, name, zutaten, preis, alkohol, sort)
values ('fuze-tea-pfirsich', 'Softgetränke', 'Fuze Tea Pfirsich', '0,2 l', 3.00, false, 26)
on conflict (id) do update set name = excluded.name, zutaten = excluded.zutaten, preis = excluded.preis, kategorie = excluded.kategorie, sort = excluded.sort;

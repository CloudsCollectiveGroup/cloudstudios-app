-- 10 · Clouds Records: Buchung schon ab 1 Stunde (Entscheidung Cem, 09.12.2026)
-- Gilt für Artists und Producer mit laufender Label-Mitgliedschaft. Alle anderen Kunden: weiter mindestens 2 Stunden.
create or replace function ist_label_kunde(p_kunde uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from mitgliedschaften m join tarife t on t.id = m.tarif_id
                  where m.kunde = p_kunde and t.art = 'label' and (m.aktiv_bis is null or m.aktiv_bis >= berlin_datum(now())));
$$;
grant execute on function ist_label_kunde(uuid) to authenticated;

create or replace function credits_buchen(p_studio text, p_start timestamptz, p_stunden numeric, p_kunde uuid default null, p_notiz text default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare
  v_rolle text := meine_rolle();
  v_kunde uuid;
  v_st studios;
  v_bedarf numeric; v_offen numeric; v_nimm numeric; v_verfuegbar numeric;
  v_tag date; v_id bigint; r record; v_fuer boolean := false;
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
  v_bedarf := round(p_stunden * v_st.credits_pro_std, 2);
  perform partner_grenze_pruefen(v_kunde, p_studio, p_start, v_bedarf);

  select coalesce(sum(n.rest),0) into v_verfuegbar
    from nutzbare_posten(v_kunde, p_studio, v_tag) n
    join credit_posten p on p.id = n.posten
   where p.gueltig_ab <= berlin_datum(p_start) and (not v_fuer or p.art = 'label');
  if v_verfuegbar < v_bedarf then
    raise exception 'ZU_WENIG_CREDITS:%', trim_scale(floor(v_verfuegbar / v_st.credits_pro_std * 2) / 2);
  end if;

  begin
    insert into buchungen(studio, zeitraum, status, kunde, kn, credits, erstellt_von, notiz)
    select p_studio, tstzrange(p_start, p_start + make_interval(mins => (p_stunden * 60)::int), '[)'),
           'gebucht', v_kunde, pr.kn, v_bedarf, auth.uid(), p_notiz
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
  values (v_kunde, 'buchung', -v_bedarf, v_id, auth.uid(), v_st.name || ', ' || p_stunden || ' Std.');
  perform log_aktion('credits_buchen', jsonb_build_object('buchung', v_id, 'studio', p_studio, 'start', p_start, 'stunden', p_stunden, 'credits', v_bedarf));
  return v_id;
end $$;

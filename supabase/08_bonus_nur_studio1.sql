-- 08 · Bonus-Credits nur noch in Studio 1 (Entscheidung Cem, 09.12.2026)
-- Einmal im Supabase SQL-Editor ausführen.
create or replace function credits_aufladen(p_kunde uuid, p_art text, p_credits numeric,
  p_rechnung text default null, p_zahlungsdatum date default null, p_notiz text default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_ab date := coalesce(p_zahlungsdatum, berlin_datum(now())); v_bis date; v_nur text[]; v_id bigint;
begin
  if not darf('aufladen') then raise exception 'KEIN_ZUGRIFF'; end if;
  if p_art not in ('paket','bonus','label','basement') then raise exception 'UNGUELTIGE_ART'; end if;
  if p_credits <= 0 then raise exception 'UNGUELTIGE_MENGE'; end if;
  if p_art = 'paket' and p_rechnung is null then raise exception 'RECHNUNG_FEHLT'; end if;
  case p_art
    when 'paket'    then v_bis := (v_ab + interval '3 months' - interval '1 day')::date; v_nur := null;
    when 'bonus'    then v_bis := (v_ab + interval '3 months' - interval '1 day')::date; v_nur := array['s1'];
    when 'label'    then v_bis := monatsende(v_ab); v_nur := array['s1'];
    when 'basement' then v_bis := monatsende(v_ab); v_nur := array['s3'];
  end case;
  insert into credit_posten(kunde, art, credits, gueltig_ab, gueltig_bis, nur_studios, rechnung, notiz, erstellt_von)
  values (p_kunde, p_art, p_credits, v_ab, v_bis, v_nur, p_rechnung, p_notiz, auth.uid())
  returning id into v_id;
  insert into bewegungen(kunde, art, credits, posten, von, notiz)
  values (p_kunde, 'kauf', p_credits, v_id, auth.uid(), p_art || coalesce(' · ' || p_rechnung, ''));
  perform log_aktion('credits_aufladen', jsonb_build_object('posten', v_id, 'kunde', p_kunde, 'art', p_art, 'credits', p_credits));
  return v_id;
end $$;

-- Bereits geladene, noch gültige Bonus-Credits ebenfalls auf Studio 1 begrenzen
update credit_posten set nur_studios = array['s1'] where art = 'bonus' and gueltig_bis >= berlin_datum(now());

-- 18 · Partner: Rechte pro Person (BlackClouds-Team), Namen bei Eigennutzung, Anfrage an den Partner-Chef (Cem, 09.12.2026)
-- Standard (wie bisher): alle Studios des Partners blockieren, Abrechnung sehen, Studio-5-Anfragen entscheiden.

alter table profiles add column if not exists partner_studios text[];            -- null = alle Studios des Partners
alter table profiles add column if not exists partner_abrechnung boolean not null default true;
alter table profiles add column if not exists partner_s5_entscheiden boolean not null default true;

create or replace function partner_darf_blockieren(p_nutzer uuid, p_studio text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select partner_studios is null or p_studio = any(partner_studios) from profiles where id = p_nutzer), false);
$$;

-- Nur Cem: Rechte eines Partner-Zugangs setzen
create or replace function partner_rechte_setzen(p_nutzer uuid, p_studios text[], p_abrechnung boolean, p_s5_entscheiden boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() is distinct from 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  update profiles set partner_studios = p_studios, partner_abrechnung = p_abrechnung, partner_s5_entscheiden = p_s5_entscheiden
   where id = p_nutzer and rolle = 'partner';
  if not found then raise exception 'NICHT_GEFUNDEN'; end if;
  perform log_aktion('partner_rechte_setzen', jsonb_build_object('nutzer', p_nutzer, 'studios', p_studios, 'abrechnung', p_abrechnung, 's5', p_s5_entscheiden));
end $$;

-- Anfrage eines Partner-Mitarbeiters an den Partner-Chef (z. B. Studio 5), Zusage blockiert den Slot mit seinem Namen
create table if not exists partner_anfragen (
  id bigserial primary key,
  von uuid not null references profiles(id),
  partner text not null,
  studio text not null references studios(id),
  zeitraum tstzrange not null,
  notiz text,
  status text not null default 'offen' check (status in ('offen','zugesagt','abgelehnt','zurueckgezogen')),
  buchung bigint references buchungen(id),
  entschieden_von uuid references profiles(id),
  erstellt_am timestamptz not null default now()
);
alter table partner_anfragen enable row level security;
drop policy if exists partner_anfragen_lesen on partner_anfragen;
create policy partner_anfragen_lesen on partner_anfragen for select to authenticated using (partner = mein_partner() or meine_rolle() = 'admin');

create or replace function partner_anfrage_senden(p_studio text, p_start timestamptz, p_ende timestamptz, p_notiz text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_partner text := mein_partner(); v_name text;
begin
  if meine_rolle() is distinct from 'partner' then raise exception 'KEIN_ZUGRIFF'; end if;
  if (select partner from studios where id = p_studio) is distinct from v_partner then raise exception 'KEIN_ZUGRIFF'; end if;
  if p_ende <= p_start or p_start < now() then raise exception 'UNGUELTIGE_DAUER'; end if;
  insert into partner_anfragen(von, partner, studio, zeitraum, notiz) values (auth.uid(), v_partner, p_studio, tstzrange(p_start, p_ende, '[)'), nullif(trim(coalesce(p_notiz,'')), ''))
  returning id into v_id;
  select name into v_name from profiles where id = auth.uid();
  perform push_an(p.id, 'p_buchung', 'Anfrage · ' || (select name from studios where id = p_studio), coalesce(v_name, 'Kollege') || ' · ' || push_zeit(p_start), null, 'pa' || v_id)
     from profiles p where p.rolle = 'partner' and p.partner = v_partner and p.id <> auth.uid() and partner_darf_blockieren(p.id, p_studio) and p.aktiv;
  perform log_aktion('partner_anfrage_senden', jsonb_build_object('anfrage', v_id, 'studio', p_studio));
  return v_id;
end $$;

create or replace function partner_anfrage_entscheiden(p_id bigint, p_zusage boolean) returns void
language plpgsql security definer set search_path = public as $$
declare a partner_anfragen; v_b bigint;
begin
  select * into a from partner_anfragen where id = p_id for update;
  if not found or a.status <> 'offen' then raise exception 'NICHT_ANGEFRAGT'; end if;
  if not (meine_rolle() = 'admin' or (meine_rolle() = 'partner' and mein_partner() = a.partner and a.von <> auth.uid() and partner_darf_blockieren(auth.uid(), a.studio))) then
    raise exception 'KEIN_ZUGRIFF';
  end if;
  if p_zusage then
    begin
      insert into buchungen(studio, zeitraum, status, grund, eigennutzung_partner, erstellt_von)
      values (a.studio, a.zeitraum, 'blockiert', 'Eigennutzung · ' || coalesce((select name from profiles where id = a.von), 'Partner'), a.partner, a.von)
      returning id into v_b;
    exception when exclusion_violation then raise exception 'SLOT_BELEGT';
    end;
  end if;
  update partner_anfragen set status = case when p_zusage then 'zugesagt' else 'abgelehnt' end, buchung = v_b, entschieden_von = auth.uid() where id = p_id;
  perform push_an(a.von, 'p_buchung', case when p_zusage then 'Zugesagt' else 'Abgesagt' end || ' · ' || (select name from studios where id = a.studio), push_zeit(lower(a.zeitraum)), null, 'pa' || p_id);
  perform log_aktion('partner_anfrage_entscheiden', jsonb_build_object('anfrage', p_id, 'zusage', p_zusage));
end $$;

-- Daten für die Partner-Ansicht: eigene Rechte, Anfragen im Team
create or replace function partner_daten() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_rolle text := meine_rolle();
begin
  if v_rolle is null then raise exception 'NICHT_ANGEMELDET'; end if;
  return jsonb_build_object(
    'ich', (select jsonb_build_object('studios', partner_studios, 'abrechnung', partner_abrechnung, 's5', partner_s5_entscheiden) from profiles where id = auth.uid()),
    'rechte', case when v_rolle = 'admin' then coalesce((select jsonb_object_agg(id, jsonb_build_object('studios', partner_studios, 'abrechnung', partner_abrechnung, 's5', partner_s5_entscheiden)) from profiles where rolle = 'partner'), '{}'::jsonb) else '{}'::jsonb end,
    'anfragen', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'von', a.von, 'name', p.name, 'studio', a.studio, 'beginn', lower(a.zeitraum), 'ende', upper(a.zeitraum),
                 'notiz', a.notiz, 'status', a.status, 'eigen', a.von = auth.uid()) order by a.erstellt_am desc)
               from partner_anfragen a join profiles p on p.id = a.von
              where (a.partner = mein_partner() or v_rolle = 'admin') and a.erstellt_am > now() - interval '60 days'), '[]'::jsonb));
end $$;

create or replace function blockieren(p_studio text, p_start timestamptz, p_ende timestamptz,
  p_grund text, p_geschlossen boolean default false)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_rolle text := meine_rolle(); v_partner text; v_id bigint; v_grund text := p_grund;
begin
  if v_rolle in ('admin','team') then
    if not darf('eintragen') then raise exception 'KEIN_ZUGRIFF'; end if;
  elsif v_rolle = 'partner' then
    if p_geschlossen then raise exception 'KEIN_ZUGRIFF'; end if;
    select partner into v_partner from studios where id = p_studio;
    if v_partner is distinct from mein_partner() then raise exception 'KEIN_ZUGRIFF'; end if;
    -- Rechte pro Person (18): nur freigegebene Studios selbst blockieren, sonst Anfrage an den Partner-Chef
    if not partner_darf_blockieren(auth.uid(), p_studio) then raise exception 'NUR_PER_ANFRAGE'; end if;
    -- Name dazu, damit die Kollegen sehen, wer blockiert hat
    v_grund := coalesce(nullif(trim(p_grund), ''), 'Eigennutzung') || ' · ' || coalesce((select name from profiles where id = auth.uid()), 'Partner');
  else
    raise exception 'KEIN_ZUGRIFF';
  end if;
  perform anfragen_verfallen_lassen();
  begin
    insert into buchungen(studio, zeitraum, status, grund, eigennutzung_partner, erstellt_von)
    values (p_studio, tstzrange(p_start, p_ende, '[)'),
            case when p_geschlossen then 'geschlossen' else 'blockiert' end,
            v_grund, case when v_rolle = 'partner' then mein_partner() end, auth.uid())
    returning id into v_id;
  exception when exclusion_violation then raise exception 'SLOT_BELEGT';
  end;
  perform log_aktion('blockieren', jsonb_build_object('buchung', v_id, 'studio', p_studio, 'geschlossen', p_geschlossen));
  return v_id;
end $$;

create or replace function partner_abrechnung(p_monat date, p_partner text default null)
returns table(partner text, posten text, menge numeric, betrag numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_von date := date_trunc('month', p_monat)::date; v_bis date := monatsende(p_monat);
        v_partner text := case when meine_rolle() = 'admin' then p_partner else mein_partner() end;
begin
  if meine_rolle() not in ('admin','partner') then raise exception 'KEIN_ZUGRIFF'; end if;
  if meine_rolle() = 'partner' and not coalesce((select partner_abrechnung from profiles where id = auth.uid()), true) then raise exception 'KEIN_ZUGRIFF'; end if;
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

create or replace function bewerbung_entscheiden(p_id bigint, p_zusage boolean, p_dauerhaft boolean default false)
returns void
language plpgsql security definer set search_path = public as $$
declare b bewerbungen;
begin
  if not (meine_rolle() = 'admin' or (mein_partner() = 'blackclouds' and coalesce((select partner_s5_entscheiden from profiles where id = auth.uid()), true))) then raise exception 'KEIN_ZUGRIFF'; end if;
  select * into b from bewerbungen where id = p_id for update;
  if not found then raise exception 'NICHT_GEFUNDEN'; end if;
  if b.status <> 'offen' then raise exception 'SCHON_ENTSCHIEDEN'; end if;
  update bewerbungen set status = case when p_zusage then 'zugesagt' else 'abgelehnt' end,
         dauerhaft = p_zusage and p_dauerhaft, entschieden_von = auth.uid(), entschieden_am = now()
   where id = p_id;
  if p_zusage and p_dauerhaft then
    insert into freigaben(kunde, studio, von) values (b.kunde, b.studio, auth.uid()) on conflict do nothing;
  end if;
  perform log_aktion('bewerbung_entscheiden', jsonb_build_object('bewerbung', p_id, 'zusage', p_zusage, 'dauerhaft', p_dauerhaft));
end $$;

-- Bisherige Eigennutzungen mit Namen versehen
update buchungen b set grund = coalesce(nullif(b.grund, ''), 'Eigennutzung') || ' · ' || p.name
  from profiles p where p.id = b.erstellt_von and b.eigennutzung_partner is not null and b.status = 'blockiert'
   and b.grund not like '% · %';

revoke execute on function partner_darf_blockieren(uuid, text), partner_rechte_setzen(uuid, text[], boolean, boolean), partner_anfrage_senden(text, timestamptz, timestamptz, text),
  partner_anfrage_entscheiden(bigint, boolean), partner_daten() from public, anon;
grant execute on function partner_darf_blockieren(uuid, text), partner_rechte_setzen(uuid, text[], boolean, boolean), partner_anfrage_senden(text, timestamptz, timestamptz, text),
  partner_anfrage_entscheiden(bigint, boolean), partner_daten(), blockieren(text, timestamptz, timestamptz, text, boolean), partner_abrechnung(date, text), bewerbung_entscheiden(bigint, boolean, boolean) to authenticated;

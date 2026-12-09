-- 09 · Producer-Recht „für Label-Artists buchen“ per App setzen (09.12.2026)
-- Producer-Konten (Clouds Records · Producer) bekommen das Recht beim Anlegen automatisch.
create or replace function label_bucher_setzen(p_kunde uuid, p_an boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if meine_rolle() <> 'admin' then raise exception 'KEIN_ZUGRIFF'; end if;
  update profiles set label_bucher = p_an where id = p_kunde;
  perform log_aktion('label_bucher_setzen', jsonb_build_object('kunde', p_kunde, 'an', p_an));
end $$;
grant execute on function label_bucher_setzen(uuid, boolean) to authenticated;

-- Amir (KN - 031, Artist + Producer): falls das Konto schon angelegt ist
update profiles set label_bucher = true where kn in ('KN - 031', 'KN-031');

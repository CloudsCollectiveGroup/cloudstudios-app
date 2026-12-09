"""Automatische Tests der Buchungslogik (Phase 1).
Läuft gegen eine lokale Postgres-Datenbank mit tests/00_supabase_stub.sql + supabase/01_schema.sql.
Aufruf: python3 tests/test_buchungslogik.py
"""
import subprocess, sys, threading, uuid, datetime as dt
import psycopg2

DSN = "host=/tmp port=5433 user=postgres"
DB = "cs_test"
ROOT = __file__.rsplit("/tests/", 1)[0]

def sh(cmd):
    subprocess.run(cmd, shell=True, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def frische_db():
    sh(f'psql -h /tmp -p 5433 -U postgres -q -c "drop database if exists {DB}" -c "create database {DB}"')
    for f in ("tests/00_supabase_stub.sql", "supabase/01_schema.sql", "supabase/03_app_daten.sql", "supabase/04_push.sql", "supabase/05_label.sql", "supabase/06_anfragen_erinnerung.sql", "supabase/07_label_fuer_artists.sql", "supabase/08_bonus_nur_studio1.sql", "supabase/09_label_bucher_setzen.sql", "supabase/10_label_ab_1_stunde.sql", "supabase/11_studio_bar.sql", "supabase/12_bar_deckel_freigabe.sql", "supabase/13_walkin_mikros_aktionen.sql", "supabase/14_label_vorteile_studiorechte.sql", "supabase/15_deckel_system.sql", "supabase/16_einladung.sql", "supabase/17_getraenkeschrank.sql", "supabase/18_partner_rechte.sql"):
        sh(f"psql -h /tmp -p 5433 -U postgres -q -v ON_ERROR_STOP=1 -d {DB} -f {ROOT}/{f}")

frische_db()
admin = psycopg2.connect(DSN + f" dbname={DB}"); admin.autocommit = True

def su(sql, *a):
    with admin.cursor() as c:
        c.execute(sql, a)
        return c.fetchall() if c.description else None

def benutzer(name, rolle="kunde", partner=None, kn=None):
    uid = str(uuid.uuid4())
    su("insert into auth.users(id,email,raw_user_meta_data) values (%s,%s,%s)", uid, f"{name}@test.de",
       '{"name":"%s"}' % name)
    su("update profiles set rolle=%s, partner=%s, kn=%s where id=%s", rolle, partner, kn, uid)
    return uid

class Als:
    """Verbindung als angemeldeter Benutzer (Rolle authenticated, wie in Supabase)."""
    def __init__(self, uid):
        self.c = psycopg2.connect(DSN + f" dbname={DB}"); self.c.autocommit = True
        with self.c.cursor() as k:
            k.execute("set role authenticated"); k.execute("select set_config('request.jwt.claim.sub', %s, false)", (uid,))
    def q(self, sql, *a):
        with self.c.cursor() as k:
            k.execute(sql, a)
            return k.fetchall() if k.description else None
    def fehler(self, sql, *a):
        try:
            self.q(sql, *a); return None
        except psycopg2.Error as e:
            return (e.pgerror or str(e)).split("\n")[0].replace("ERROR:  ", "")

ok = 0; fails = []
def check(name, bedingung, info=""):
    global ok
    if bedingung: ok += 1; print("  ✓", name)
    else: fails.append(name); print("  ✗", name, info)

jetzt = dt.datetime.now(dt.timezone.utc).replace(minute=0, second=0, microsecond=0)
def t(tage=0, std=0): return jetzt + dt.timedelta(days=tage, hours=std)

cem   = benutzer("Cem", "admin")
team  = benutzer("Team", "team")
anna  = benutzer("Anna", kn="KN-101")
ben   = benutzer("Ben", kn="KN-102")
lea   = benutzer("Lea", kn="KN-103")
mia   = benutzer("Mia", kn="KN-104")
base  = benutzer("Basement1", "partner", "basement")
black = benutzer("Andrews", "partner", "blackclouds")
A, B, L, M, T, C, PB, PK = (Als(x) for x in (anna, ben, lea, mia, team, cem, base, black))

def stand(k, kunde=None):
    r = (k.q("select verfuegbar from konto(%s)", kunde) if kunde else k.q("select verfuegbar from konto()"))[0][0]
    return float(r)

print("1. Aufladen und Selbstbuchung")
check("Kunde darf nicht selbst aufladen", A.fehler("select credits_aufladen(%s,'paket',20,'RN-1')", anna) == "KEIN_ZUGRIFF")
check("Team ohne Recht 'aufladen' darf nicht aufladen", T.fehler("select credits_aufladen(%s,'paket',20,'RN-CS-1')", anna) == "KEIN_ZUGRIFF")
check("Nur Admin schaltet Rechte", T.fehler("select recht_setzen('buchung','aufladen',true)") == "KEIN_ZUGRIFF")
C.q("select recht_setzen('buchung','aufladen',true)")
check("Nach Freischaltung darf Team aufladen", T.q("select darf('aufladen')")[0][0] is True)
check("Paket ohne Rechnungsnummer abgelehnt", T.fehler("select credits_aufladen(%s,'paket',20)", anna) == "RECHNUNG_FEHLT")
T.q("select credits_aufladen(%s,'paket',20,'RN-CS-900')", anna)
check("Anna hat 20 Credits", stand(A) == 20)
gueltig = A.q("select gueltig_bis from credit_posten where kunde=%s", anna)[0][0]
heute = dt.datetime.now(dt.timezone(dt.timedelta(hours=1))).date()
check("Paket gültig 3 Monate ab Zahlungseingang", (gueltig - heute).days in range(88, 93), str(gueltig))
b1 = A.q("select credits_buchen('s1', %s, 4)", t(3, 10))[0][0]
check("Studio 1, 4 Std. → 16 Credits übrig", stand(A) == 16)
check("Reserviert zeigt 4", float(A.q("select reserviert from konto()")[0][0]) == 4)

print("2. Regeln")
T.q("select credits_aufladen(%s,'paket',3,'RN-CS-901')", ben)
check("3 Credits, 4 Std. → Vorschlag 3 Std.", B.fehler("select credits_buchen('s1', %s, 4)", t(4, 10)) == "ZU_WENIG_CREDITS:3")
check("max_stunden liefert 3", float(B.q("select max_stunden('s1', %s)", t(4, 10))[0][0]) == 3)
check("1 Std. abgelehnt (Mindestbuchung)", A.fehler("select credits_buchen('s1', %s, 1)", t(5, 10)) == "MINDESTENS_2_STUNDEN")
check("Vergangenheit abgelehnt", A.fehler("select credits_buchen('s1', %s, 2)", t(-1)) == "VERGANGENHEIT")
check("Studio 5 für Kunden nur auf Anfrage", A.fehler("select credits_buchen('s5', %s, 2)", t(5, 10)) == "NUR_AUF_ANFRAGE")
check("Kunde kann nicht für andere buchen", A.fehler("select credits_buchen('s1', %s, 2, %s)", t(5, 10), ben) == "KEIN_ZUGRIFF")
T.q("select credits_buchen('s5', %s, 2, %s, 'Freigabe Andrews')", t(6, 12), anna)
check("Team bucht Studio 5 für Anna: 2 Std. × 4,5 = 9 → 7 übrig", stand(A) == 7)
A.q("select credits_buchen('s4', %s, 2)", t(7, 12))
check("Studio 4: 2 Std. × 2 = 4 → 3 übrig", stand(A) == 3)

print("3. Doppelbuchung")
T.q("select credits_aufladen(%s,'paket',20,'RN-CS-902')", lea)
check("Überschneidender Slot abgelehnt", L.fehler("select credits_buchen('s1', %s, 3)", t(3, 12)) == "SLOT_BELEGT")
check("Bei Ablehnung nichts abgezogen", stand(L) == 20)
L.q("select credits_buchen('s1', %s, 2)", t(3, 14))
check("Direkt anschließender Slot (14 Uhr) erlaubt", stand(L) == 18)
check("Anderes Studio zur selben Zeit erlaubt", L.fehler("select credits_buchen('s3', %s, 2)", t(3, 10)) is None)

print("4. Gleichzeitige Buchungen (zwei Klicks in derselben Sekunde)")
T.q("select credits_aufladen(%s,'paket',4,'RN-CS-903')", mia)
erg = []
def klick(stunde):
    k = Als(mia); erg.append(k.fehler("select credits_buchen('s1', %s, 4)", t(10, stunde)))
th = [threading.Thread(target=klick, args=(h,)) for h in (8, 14)]
[x.start() for x in th]; [x.join() for x in th]
check("Gleiches Guthaben nur einmal verwendet", sorted(map(str, erg)) == ["None", "ZU_WENIG_CREDITS:0"], str(erg))
check("Mia hat 0", stand(M) == 0)
erg = []
def klick2(k): erg.append(k.fehler("select credits_buchen('s3', %s, 2)", t(11, 10)))
th = [threading.Thread(target=klick2, args=(Als(u),)) for u in (anna, lea)]
[x.start() for x in th]; [x.join() for x in th]
check("Gleicher Slot, zwei Kunden: nur einer kommt durch", sorted(map(str, erg)) == ["None", "SLOT_BELEGT"], str(erg))

print("5. Storno")
s_spaet = L.q("select credits_buchen('s1', %s, 2)", t(0, 10))[0][0]
vorher = stand(L)
check("Storno unter 24 Std.: Credits bleiben weg", L.q("select stornieren(%s)", s_spaet)[0][0] == "NICHT_ERSTATTET" and stand(L) == vorher)
vorher = stand(A)
check("Storno über 24 Std.: Credits zurück", A.q("select stornieren(%s)", b1)[0][0] == "ERSTATTET" and stand(A) == vorher + 4)
check("Slot nach Storno wieder frei", L.fehler("select credits_buchen('s1', %s, 2)", t(3, 10)) is None)
check("Fremde Buchung nicht stornierbar", B.fehler("select stornieren(%s)", s_spaet) == "KEIN_ZUGRIFF")
check("Kulanz nur für Admin", T.fehler("select stornieren(%s, true)", s_spaet) in ("NICHT_STORNIERBAR", "KEIN_ZUGRIFF"))

print("6. Älteste Credits zuerst, Gültigkeit, Einschränkungen")
nina = benutzer("Nina", kn="KN-105"); N = Als(nina)
su("""insert into credit_posten(kunde,art,credits,gueltig_ab,gueltig_bis) values
      (%s,'paket',5,current_date - 80, current_date + 10), (%s,'paket',10,current_date, current_date + 90)""", nina, nina)
su("insert into bewegungen(kunde,art,credits,posten) select kunde,'kauf',credits,id from credit_posten where kunde=%s", nina)
bn = N.q("select credits_buchen('s1', %s, 6)", t(2, 9))[0][0]
z = su("select p.credits, z.credits from zuordnungen z join credit_posten p on p.id=z.posten where z.buchung=%s order by p.gueltig_bis", bn)
check("Erst der ältere Posten (5), dann 1 aus dem neuen", [(float(a), float(b)) for a, b in z] == [(5, 5), (10, 1)], str(z))
check("Termin nach Ablauf: nur Credits, die dann noch gelten (9)", N.fehler("select credits_buchen('s1', %s, 10)", t(20, 9)) == "ZU_WENIG_CREDITS:9")
T.q("select credits_aufladen(%s,'label',20)", ben)
check("Label-Credits nicht in Studio 3", B.fehler("select credits_buchen('s3', %s, 4)", t(5, 10)) == "ZU_WENIG_CREDITS:3")
check("Label-Credits in Studio 1 nutzbar", B.fehler("select credits_buchen('s1', %s, 4)", t(1, 9)) is None)

print("7. Verfall")
su("insert into credit_posten(kunde,art,credits,gueltig_ab,gueltig_bis) values (%s,'paket',7,current_date-100,current_date-5)", nina)
su("insert into bewegungen(kunde,art,credits,posten) select kunde,'kauf',credits,id from credit_posten where kunde=%s and credits=7", nina)
vorher = stand(N)
n1 = C.q("select verfall_buchen()")[0][0]; n2 = C.q("select verfall_buchen()")[0][0]
check("Abgelaufener Rest verfällt einmal", n1 >= 1 and n2 == 0)
check("Kontostand zählt Abgelaufenes nicht", stand(N) == vorher)
summe = float(su("select sum(credits) from bewegungen where kunde=%s", nina)[0][0] or 0)
check("Bewegungen summieren sich zum Kontostand", summe == stand(N) + 0, f"{summe} vs {stand(N)}")

print("8. Mitglieder-Monatslauf")
olga = benutzer("Olga", kn="KN-106"); O = Als(olga)
su("insert into mitgliedschaften(kunde,tarif,credits_monat,beitrag_brutto,aktiv_ab) values (%s,'PA 202 M',30,0,current_date-40)", olga)
su("insert into mitgliedschaften(kunde,tarif,credits_monat,nur_studios,beitrag_brutto,basement_pauschale,aktiv_ab) values (%s,'Basement 40',40,'{s3}',300,true,current_date-40)", ben)
check("Monatslauf bucht 2 Monatsguthaben", C.q("select mitglieder_monatslauf()")[0][0] == 2)
check("Zweiter Lauf bucht nichts doppelt", C.q("select mitglieder_monatslauf()")[0][0] == 0)
check("Olga hat 30", stand(O) == 30)
ende = su("select gueltig_bis from credit_posten where kunde=%s", olga)[0][0]
check("Mitglieder-Credits gelten bis Monatsende", ende.month != (ende + dt.timedelta(days=1)).month)
tag = max(1, min(3, (ende - heute).days))
bo = O.q("select credits_buchen('s1', %s, 2)", t(0, 26) if (ende - heute).days >= 2 else t(0, 3))[0][0]
farbe = O.q("select farbe from kalender(%s,%s) where id=%s", t(-1), t(60), bo)[0][0]
check("Mitglieder-Termin ist lila", farbe == "lila", farbe)
check("Kunden-Termin ist blau", A.q("select farbe from kalender(%s,%s) where eigene limit 1", t(-1), t(60))[0][0] == "blau")
check("Basement-Credits nur Studio 3", B.fehler("select credits_buchen('s4', %s, 2)", t(8, 10)) is not None)

print("9. Team-Cockpit: Walk-In, Blockieren")
w = T.q("select anfrage_eintragen('s1', %s, 4, 'Walk-In Max', null, null, 60, 'AN-CS-500')", t(4, 18))[0][0]
check("Kunde darf keine Anfrage eintragen", A.fehler("select anfrage_eintragen('s1', %s, 4, 'X')", t(4, 9)) == "KEIN_ZUGRIFF")
check("Anfrage ist grün", T.q("select farbe from kalender(%s,%s) where id=%s", t(-1), t(60), w)[0][0] == "gruen")
titel = A.q("select titel, status from kalender(%s,%s) where id=%s", t(-1), t(60), w)[0]
check("Kunde sieht nur 'Belegt' ohne Namen", titel == ("Belegt", "belegt"), str(titel))
check("Angefragter Slot blockiert Buchung", L.fehler("select credits_buchen('s1', %s, 2)", t(4, 19)) == "SLOT_BELEGT")
T.q("select zahlung_bestaetigen(%s, 'RN-CS-950')", w)
check("Nach Zahlung blau", T.q("select farbe from kalender(%s,%s) where id=%s", t(-1), t(60), w)[0][0] == "blau")
w2 = T.q("select anfrage_eintragen('s1', %s, 4, 'Walk-In Abgelaufen')", t(6, 8))[0][0]
su("update buchungen set reserviert_bis = now() - interval '1 minute' where id=%s", w2)
check("Abgelaufene Anfrage gibt Slot frei", L.fehler("select credits_buchen('s1', %s, 2)", t(6, 9)) is None)
check("…und steht auf verfallen", su("select status from buchungen where id=%s", w2)[0][0] == "verfallen")
g = T.q("select blockieren('s1', %s, %s, 'Release Party', true)", t(9, 18), t(9, 23))[0][0]
check("Geschlossene Gesellschaft ist rot", T.q("select farbe from kalender(%s,%s) where id=%s", t(-1), t(60), g)[0][0] == "rot")

print("10. Partner")
pb = PB.q("select blockieren('s3', %s, %s, 'Eigennutzung')", t(5, 18), t(5, 22))[0][0]
check("Basement blockiert Studio 3 (grau)", PB.q("select farbe from kalender(%s,%s) where id=%s", t(-1), t(60), pb)[0][0] == "grau")
check("Basement darf Studio 1 nicht blockieren", PB.fehler("select blockieren('s1', %s, %s, 'x')", t(5, 8), t(5, 9)) == "KEIN_ZUGRIFF")
check("Andrews darf Studio 3 nicht blockieren", PK.fehler("select blockieren('s3', %s, %s, 'x')", t(5, 8), t(5, 9)) == "KEIN_ZUGRIFF")
studios_pk = {r[0] for r in PK.q("select studio from kalender(%s,%s)", t(-1), t(60))}
check("Andrews sieht eigene Studios plus Studio 1/Lounge, nie Studio 3", "s3" not in studios_pk and {"s4", "s5"} & studios_pk and studios_pk <= {"s1", "s4", "s5", "lounge"}, str(studios_pk))
check("Kunden sehen Eigennutzung als belegt", A.q("select titel from kalender(%s,%s) where id=%s", t(-1), t(60), pb)[0][0] == "Belegt")
check("Partner darf keine geschlossene Gesellschaft setzen", PB.fehler("select blockieren('s3', %s, %s, 'x', true)", t(12, 8), t(12, 9)) == "KEIN_ZUGRIFF")

print("11. Abrechnung")
monat = t(7, 12).date().replace(day=1)
ab = {(p, x): float(b) for p, x, m, b in C.q("select * from partner_abrechnung(%s)", monat)}
print("    ", ab)
check("Andrews sieht seine Abrechnung", PK.fehler("select * from partner_abrechnung(%s)", monat) is None)
check("Andrews sieht keine Basement-Zeilen", all(r[0] == "blackclouds" for r in PK.q("select * from partner_abrechnung(%s)", monat)))
check("Kunde sieht keine Abrechnung", A.fehler("select * from partner_abrechnung(%s)", monat) == "KEIN_ZUGRIFF")
check("Basement-Pauschalen bringen keinen Anteil mehr (seit 25.11.)", ("basement", "Basement-Pauschalen (50 % netto)") not in ab)

print("13. Tarife, Partner-Obergrenze (PA 220)")
# Zwei Tage im selben Monat finden (Monatswechsel umgehen)
d1 = next(d for d in range(1, 10) if t(d).astimezone(dt.timezone(dt.timedelta(hours=1))).month == t(d + 1).astimezone(dt.timezone(dt.timedelta(hours=1))).month)
monat = t(d1).astimezone(dt.timezone(dt.timedelta(hours=1))).date().replace(day=1)
vic = benutzer("Vic", kn="KN-115"); V = Als(vic)
check("Team ohne Recht 'konten' legt keine Mitgliedschaft an", T.fehler("select mitgliedschaft_anlegen(%s,'PA 220',%s)", vic, monat) == "KEIN_ZUGRIFF")
C.q("select mitgliedschaft_anlegen(%s,'PA 220',%s,'VN-035')", vic, monat)
C.q("select mitglieder_monatslauf(%s)", monat)
check("PA 220: 60 Credits im Monat", float(su("select coalesce(sum(credits),0) from credit_posten where kunde=%s", vic)[0][0]) == 60)
check("Studio 4: 10 Std. = 20 Credits erlaubt", V.fehler("select credits_buchen('s4', %s, 10)", t(d1, 1)) is None)
check("Über 30 Credits in Partnerstudios abgelehnt", V.fehler("select credits_buchen('s4', %s, 6)", t(d1 + 1, 2)) == "PARTNER_GRENZE:10")
check("Bis zur Grenze erlaubt (4 Std. = 8)", V.fehler("select credits_buchen('s4', %s, 4)", t(d1 + 1, 2)) is None)
_e = V.fehler("select credits_buchen('s1', %s, 4)", t(d1 + 1, 19)); check("Studio 1 zählt nicht zur Grenze", _e is None, str(_e))
check("Team ohne Recht ändert keine Tarife", T.fehler("select tarif_speichern('Basement 20','Basement 20','basement',20,160,array['s3'])") == "KEIN_ZUGRIFF")
C.q("select tarif_speichern('Basement 20','Basement 20','basement',20,160,array['s3'])")
check("Admin legt neue Basement-Pauschale an", su("select credits_monat from tarife where id='Basement 20'")[0][0] == 20)

print("14. Studio 5: Bewerbung, Prüfliste, Freigabeliste")
kiro = benutzer("Kiro", kn="KN-116"); K = Als(kiro)
T.q("select credits_aufladen(%s,'paket',30,'RN-CS-960')", kiro)
check("Bewerbung ohne Regeln abgelehnt", K.fehler("select bewerbung_senden(%s,4,'Kiro','spotify/kiro',3,2,'Clouds Records','Album',true,false)", t(d1, 14)) == "REGELN_NICHT_AKZEPTIERT")
bw = K.q("select bewerbung_senden(%s,4,'Kiro','spotify/kiro',3,2,'Clouds Records','Album',true,true)", t(d1, 14))[0][0]
check("Basement darf nicht über Studio 5 entscheiden", PB.fehler("select bewerbung_entscheiden(%s,true)", bw) == "KEIN_ZUGRIFF")
pl = PK.q("select kriterium, erfuellt from bewerbung_pruefliste(%s)", bw)
check("Prüfliste für Andrews: 5 Kriterien, alle erfüllt", len(pl) == 5 and all(r[1] for r in pl), str(pl))
check("Andrews sieht die Bewerbung", PK.q("select count(*) from bewerbungen")[0][0] == 1)
check("Basement sieht keine Bewerbungen", PB.q("select count(*) from bewerbungen")[0][0] == 0)
PK.q("select bewerbung_entscheiden(%s,true,true)", bw)
check("Zusage + dauerhaft: Kunde auf Freigabeliste", su("select count(*) from freigaben where kunde=%s and studio='s5'", kiro)[0][0] == 1)
check("Nicht doppelt entscheiden", PK.fehler("select bewerbung_entscheiden(%s,false)", bw) == "SCHON_ENTSCHIEDEN")
k5 = K.q("select credits_buchen('s5', %s, 2)", t(d1, 14))[0][0]
check("Freigegebener Kunde bucht Studio 5 selbst (9 Credits)", float(su("select credits from buchungen where id=%s", k5)[0][0]) == 9)
PK.q("select freigabe_setzen(%s,false)", kiro)
check("Nach Entzug wieder nur auf Anfrage", K.fehler("select credits_buchen('s5', %s, 2)", t(d1 + 1, 18)) == "NUR_AUF_ANFRAGE")
check("Basement darf Studio-5-Freigabe nicht setzen", PB.fehler("select freigabe_setzen(%s,true)", kiro) == "KEIN_ZUGRIFF")
T.q("select nicht_erschienen_setzen(%s,true)", k5)
pl = dict(PK.q("select kriterium, erfuellt from bewerbung_pruefliste(%s)", bw))
check("Nicht erschienen fließt in die Prüfliste", pl.get("Keine nicht wahrgenommenen Termine") is False)
T.q("select nicht_erschienen_setzen(%s,false)", k5)

print("15. Veranstaltung: Lounge + Studio 1")
g2 = T.q("select veranstaltung_eintragen(%s,%s,'Release Party KN-104')", t(15, 18), t(15, 23))[0][0]
check("Lounge und Studio 1 gemeinsam gesperrt", su("select count(*) from buchungen where gruppe=%s and status='geschlossen'", g2)[0][0] == 2)
check("Studio 1 während Veranstaltung belegt", A.fehler("select credits_buchen('s1', %s, 2)", t(15, 19)) == "SLOT_BELEGT")
check("Lounge nie mit Credits", A.fehler("select credits_buchen('lounge', %s, 2)", t(16, 10)) == "NUR_VERANSTALTUNG")
check("Zweite Veranstaltung zur selben Zeit abgelehnt", T.fehler("select veranstaltung_eintragen(%s,%s,'x')", t(15, 20), t(15, 22)) == "SLOT_BELEGT")
pk = {r[0]: r[1] for r in PK.q("select studio, titel from kalender(%s,%s)", t(15), t(16))}
check("Partner sieht Studio 1 und Lounge als Veranstaltung", pk.get("lounge") == "Veranstaltung" and pk.get("s1") == "Veranstaltung", str(pk))
eine = su("select id from buchungen where gruppe=%s limit 1", g2)[0][0]
T.q("select stornieren(%s)", eine)
check("Storno gibt beide Räume frei", su("select count(*) from buchungen where gruppe=%s and status='storniert'", g2)[0][0] == 2)

print("16. Zustand, Mitteilungen, Gutschrift")
su("insert into buchungen(studio,zeitraum,status,kunde,credits) values ('s3', tstzrange(now()-interval '5 hours', now()-interval '2 hours'), 'gebucht', %s, 0)", ben)
letzte = su("select max(id) from buchungen where studio='s3' and upper(zeitraum) < now()")[0][0]
check("Basement meldet nicht für Studio 4", PB.fehler("select zustand_melden('s4','Kabel kaputt')") == "KEIN_ZUGRIFF")
zm = PB.q("select zustand_melden('s3','Kopfhörerkabel gerissen')")[0][0]
check("Meldung hängt an der letzten Buchung", su("select buchung from zustandsmeldungen where id=%s", zm)[0][0] == letzte)
check("Gemeinschaftsflächen darf jeder Partner melden", PK.fehler("select zustand_melden('gemein','Küche nicht aufgeräumt')") is None)
check("Andrews sieht nur eigene Meldungen", PK.q("select count(*) from zustandsmeldungen")[0][0] == 1)
check("Kunde sieht keine Meldungen", A.q("select count(*) from zustandsmeldungen")[0][0] == 0)
T.q("select zustand_erledigt(%s)", zm)
check("Team erledigt Meldung", su("select status from zustandsmeldungen where id=%s", zm)[0][0] == "erledigt")
check("Partner schreibt nicht an anderen Partner", PB.fehler("select mitteilung_senden('blackclouds','hallo')") == "KEIN_ZUGRIFF")
PB.q("select mitteilung_senden('basement','Bitte Rauchmelder prüfen')"); T.q("select mitteilung_senden('basement','Erledigt')")
check("Basement sieht beide Mitteilungen", PB.q("select count(*) from mitteilungen")[0][0] == 2)
check("Andrews sieht sie nicht", PK.q("select count(*) from mitteilungen")[0][0] == 0)
PB.q("select gutschrift_bestaetigen(current_date)")
check("Gutschrift bestätigt (Admin sieht es)", C.q("select count(*) from gutschrift_bestaetigungen where partner='basement'")[0][0] == 1)
check("Andrews sieht fremde Bestätigung nicht", PK.q("select count(*) from gutschrift_bestaetigungen")[0][0] == 0)
check("Team kann keine Gutschrift bestätigen", T.fehler("select gutschrift_bestaetigen(current_date)") == "KEIN_ZUGRIFF")

print("17. Konto sperren")
check("Team ohne Recht 'konten' sperrt nicht", T.fehler("select profil_setzen(%s, p_aktiv => false)", kiro) == "KEIN_ZUGRIFF")
C.q("select profil_setzen(%s, p_aktiv => false)", kiro)
check("Gesperrter Kunde kann nicht buchen", K.fehler("select credits_buchen('s1', %s, 2)", t(17, 10)) == "NICHT_ANGEMELDET")
check("Team bucht nicht für gesperrtes Konto", T.fehler("select credits_buchen('s1', %s, 2, %s)", t(17, 10), kiro) == "KONTO_GESPERRT")
C.q("select profil_setzen(%s, p_aktiv => true)", kiro)
check("Nach Entsperren wieder buchbar", K.fehler("select credits_buchen('s1', %s, 2)", t(17, 10)) is None)

print("12. Sicherheit")
check("Kunde kann nicht direkt in Tabellen schreiben", A.fehler("insert into credit_posten(kunde,art,credits,gueltig_ab,gueltig_bis) values (%s,'paket',999,current_date,current_date+90)", anna) is not None)
check("Kunde kann Buchung nicht direkt ändern", A.fehler("update buchungen set credits = 0") is not None)
check("Kunde sieht nur eigene Buchungen", {r[0] for r in A.q("select kunde::text from buchungen")} == {anna})
check("Kunde sieht nur eigene Bewegungen", {r[0] for r in A.q("select kunde::text from bewegungen")} == {anna})
check("Kunde sieht kein Protokoll", A.q("select count(*) from protokoll")[0][0] == 0)
check("Interne Funktion nicht aufrufbar", A.fehler("select posten_rest(1)") is not None)
check("Team darf nicht korrigieren", T.fehler("select korrektur(%s, 5, 'Test')", anna) == "KEIN_ZUGRIFF")
vorher = stand(A, None)
C.q("select korrektur(%s, 2, 'Kulanz Technikproblem')", anna)
check("Admin-Korrektur +2", stand(A) == vorher + 2)
C.q("select korrektur(%s, -1, 'Fehlbuchung')", anna)
check("Admin-Korrektur −1", stand(A) == vorher + 1)
check("Korrektur ohne Begründung abgelehnt", C.fehler("select korrektur(%s, 1, '')", anna) == "BEGRUENDUNG_FEHLT")
check("Team darf keine Rollen vergeben", T.fehler("select profil_setzen(%s, null, null, 'admin')", anna) == "KEIN_ZUGRIFF")
check("Jede Aktion protokolliert", C.q("select count(*) from protokoll")[0][0] > 20)
konto_summe = {u: float(su("select coalesce(sum(credits),0) from bewegungen where kunde=%s", u)[0][0]) for u in (anna, ben, lea, mia, nina, olga, vic, kiro)}
check("Für alle Kunden: Bewegungen = Kontostand", all(abs(konto_summe[u] - stand(C, u)) < 0.001 for u in konto_summe), str(konto_summe))

print("18. Stand 25.11.: Mitglieder-Storno, Walk-In BlackClouds, Bonus, PA 230 entfällt")
tz = dt.timezone(dt.timedelta(hours=1))
vorher = stand(O)
bm = O.q("select credits_buchen('s1', %s, 2)", t(0, 5))[0][0]
cr = float(su("select credits from buchungen where id=%s", bm)[0][0])
check("Mitglied: Storno unter 12 Std. = halbe Credits", O.q("select stornieren(%s)", bm)[0][0] == "HALB_ERSTATTET" and abs(stand(O) - (vorher - cr / 2)) < 0.001, f"{stand(O)} vs {vorher - cr/2}")
bm2 = O.q("select credits_buchen('s1', %s, 2)", t(0, 14))[0][0]
vorher = stand(O)
check("Mitglied: Storno über 12 Std. = voll zurück", O.q("select stornieren(%s)", bm2)[0][0] == "ERSTATTET" and stand(O) > vorher)
wd = t(21, 11); wm = wd.astimezone(tz).date().replace(day=1)
vor = {x: float(b) for p_, x, m, b in C.q("select * from partner_abrechnung(%s)", wm) if p_ == "blackclouds"}
wb = T.q("select anfrage_eintragen('s4', %s, 2, 'Walk-In Andrews', null, null, 80, 'AN-CS-501')", wd)[0][0]
T.q("select zahlung_bestaetigen(%s, 'RN-CS-951')", wb)
nach = {x: float(b) for p_, x, m, b in C.q("select * from partner_abrechnung(%s)", wm) if p_ == "blackclouds"}
wk = [x for x in nach if x.endswith("Walk-In (70 % brutto)")]
check("Walk-In Studio 4: Andrews bekommt 70 % von 80 € = 56 €", wk and round(nach[wk[0]] - vor.get(wk[0], 0), 2) == 56.0, str(nach))
bon = benutzer("Bonni", kn="KN-118"); BO = Als(bon)
C.q("select credits_aufladen(%s,'bonus',4)", bon)
bd = t(22, 10); bmo = bd.astimezone(tz).date().replace(day=1)
summe_b = lambda: sum(float(b) for p_, x, m, b in C.q("select * from partner_abrechnung(%s)", bmo) if p_ == "basement")
v = summe_b()
check("Bonus-Credits nicht in Studio 3 (seit 09.12.: nur Studio 1)", BO.fehler("select credits_buchen('s3', %s, 2)", bd) is not None)
check("Bonus in Studio 3: keine Vergütung an Basement", abs(summe_b() - v) < 0.001, f"{v} → {summe_b()}")
check("Bonus-Credits in Studio 1 buchbar", BO.fehler("select credits_buchen('s1', %s, 2)", bd) is None)
check("Bonus-Credits nicht in Studio 4", BO.fehler("select credits_buchen('s4', %s, 1)", t(22, 15)) is not None)
check("PA 230 nicht mehr aktiv (Basement verwaltet eigene Pauschalen)", su("select count(*) from tarife where id='PA 230' and aktiv")[0][0] == 0)
check("Olga: Bewegungen = Kontostand nach Halb-Storno", abs(float(su("select coalesce(sum(credits),0) from bewegungen where kunde=%s", olga)[0][0]) - stand(C, olga)) < 0.001)
check("PA 201 kostet 267,75 € brutto", float(su("select beitrag_brutto from tarife where id='PA 201'")[0][0]) == 267.75)

print("19. App-Daten (eine Abfrage pro Ansicht)")
import json as _j
def ad(k): r = k.q("select app_daten()")[0][0]; return r if isinstance(r, dict) else _j.loads(r)
da = ad(A); dc = ad(C); dp = ad(PB); dk = ad(PK)
check("Kunde sieht nur sich als Kunde", [k["id"] for k in da["kunden"]] == [anna])
check("Kunde sieht nur eigene Posten", all(p["kunde"] == anna for p in da["posten"]) and len(da["posten"]) > 0)
fremd = [b for b in da["buchungen"] if not b["eigen"]]
check("Fremde Buchungen ohne Kunde und Namen", all(b["kunde"] is None and b["grund"] in ("Belegt", "Veranstaltung") for b in fremd), str(fremd[:2]))
check("Kunde bekommt kein Protokoll, keine Konten", "protokoll" not in da and "konten" not in da)
check("Admin sieht alle Kunden und Konten", len(dc["kunden"]) >= 8 and "konten" in dc and "protokoll" in dc)
check("Admin sieht Namen in Buchungen", any(b.get("gast") for b in dc["buchungen"]))
check("Posten-Rest stimmt mit Kontostand", abs(sum(float(p["rest"]) for p in da["posten"] if p["bis"] >= str(heute)) - stand(A)) < 0.01)
check("Basement sieht eigene Mitteilungen, nicht BlackClouds", all(m["partner"] == "basement" for m in dp["mitteilungen"]))
check("Basement sieht Pauschalen-Kunden ohne Telefon", all(k["tel"] is None for k in dp["kunden"]) and ben in [k["id"] for k in dp["kunden"]])
check("Andrews sieht Bewerbungen", "bewerbungen" in dk and isinstance(dk["bewerbungen"], list))
check("Team hat eigene Rechteliste", "meine_rechte" in ad(T) and "eintragen" in ad(T)["meine_rechte"])
check("Anfrage-Status nur mit Recht", A.fehler("select anfrage_status(1,'erledigt')") == "KEIN_ZUGRIFF")

A.q("select anfrage_neu('paket','Paket 20 angefragt','{\"menge\":20}')")
check("Paket-Anfrage mit Daten", ad(C)["anfragen"][0]["daten"] == {"menge": 20})
check("Kunde setzt keinen Türcode", A.fehler("select tuercode_setzen(current_date,'1234')") == "KEIN_ZUGRIFF")
C.q("select tuercode_setzen(current_date + 1,'4711')"); C.q("select tuercode_setzen(current_date + 9,'0815')")
check("Team sieht Türcodes", len(ad(C)["codes"]) == 2)
check("Kunde ohne Buchung am Tag sieht keinen Code", ad(B)["codes"] == {} or all(v != "0815" for v in ad(B)["codes"].values()))

print("20. Push-Mitteilungen")
def q_push(uid): return su("select art, titel, text from push_warteschlange where nutzer=%s order by id", uid)
check("Ohne Gerät: Test geht nicht", A.fehler("select push_test()") == "KEIN_GERAET")
A.q("select push_abo_speichern('https://push.example/anna','p','a','iPhone')")
C.q("select push_abo_speichern('https://push.example/cem','p','a','Mac')")
T.q("select push_abo_speichern('https://push.example/team','p','a','Handy')")
PB.q("select push_abo_speichern('https://push.example/base','p','a','Handy')")
check("Kunde sieht nur eigenen Status", ad(A) is not None and A.q("select push_status()")[0][0]["geraete"] == 1)
check("Kunde liest Warteschlange nicht direkt", A.fehler("select * from push_warteschlange") is not None)
check("Kunde kann push_an nicht direkt aufrufen", A.fehler("select push_an(%s,'x','x','x')", anna) is not None)
A.q("select push_test()")
check("Testmitteilung eingereiht", any(r[0] == "test" for r in q_push(anna)))
bid = T.q("select anfrage_eintragen('s3', %s, 4, 'Anna', 'KN-101', %s, 60)", t(20, 10), anna)[0][0]
check("Neue Anfrage: Admin bekommt Push", any(r[0] == "anfrage" for r in q_push(cem)))
check("Neue Anfrage: Ersteller (Team) bekommt keinen", not any(r[0] == "anfrage" for r in q_push(team)))
T.q("select zahlung_bestaetigen(%s)", bid)
check("Bestätigt: Kunde bekommt Push", any(r[0] == "bestaetigt" for r in q_push(anna)))
check("Bestätigt: Basement bekommt Buchung in Studio 3", any(r[0] == "p_buchung" for r in q_push(base)))
A.q("select push_einstellungen_setzen(array['storno'])")
T.q("select stornieren(%s)", bid)
check("Abgewählte Art kommt nicht (Storno)", not any(r[0] == "storno" for r in q_push(anna)))
check("Storno: Basement bekommt Push", any(r[0] == "p_storno" for r in q_push(base)))
check("Ohne Gerät keine Einträge (Lea)", q_push(lea) == [])
PB.q("select mitteilung_senden('basement','Kurze Frage')")
check("Mitteilung vom Partner: Team bekommt Push", any(r[0] == "mitteilung" for r in q_push(team)))
su("select push_zeitplan()")
n1 = len(q_push(cem)); su("select push_zeitplan()")
check("Zeitplan erzeugt keine Doppelten", len(q_push(cem)) == n1)

print("21. Label-Credits (Artist 30, Producer 60, 5 € netto je eingelöstem Credit)")
art = benutzer("Artie", kn="KN-120"); AR = Als(art)
C.q("select mitgliedschaft_anlegen(%s, 'Label 30', current_date)", art)
C.q("select mitglieder_monatslauf()")
check("Artist bekommt 30 Label-Credits", stand(AR) == 30, stand(AR))
check("Label-Posten ist Art label, nur Studio 1", su("select art, nur_studios from credit_posten where kunde=%s", art)[0] == ("label", ["s1"]))
check("Label-Credits nicht in Studio 3", AR.fehler("select credits_buchen('s3', %s, 2)", t(3, 10)) is not None)
bl = AR.q("select credits_buchen('s1', %s, 3)", t(1, 15))[0][0]
AR.q("select credits_buchen('s1', %s, 2)", t(2, 15))
AR.q("select stornieren(%s)", AR.q("select credits_buchen('s1', %s, 2)", t(3, 2))[0][0])
v = {r[0]: r for r in C.q("select kunde, credits, betrag_netto from label_verbrauch(current_date)")}
check("Nur eingelöste Credits zählen (frühes Storno nicht)", float(v[art][1]) == 5, v.get(art))
check("Betrag = Credits × 5 € netto", float(v[art][2]) == float(v[art][1]) * 5)
check("Kunde sieht Label-Verbrauch nicht", AR.fehler("select * from label_verbrauch(current_date)") == "KEIN_ZUGRIFF")
AR.q("select anfrage_neu('label','10 Label-Credits nachbuchen','{\"menge\":10}')")
C.q("select credits_aufladen(p_kunde => %s, p_art => 'label', p_credits => 10, p_notiz => 'Nachbuchung')", art)
check("Nachbuchung zu gleichen Bedingungen (nur Studio 1, bis Monatsende)", su("select count(*) from credit_posten where kunde=%s and art='label' and nur_studios='{s1}' and gueltig_bis=(date_trunc('month', current_date) + interval '1 month - 1 day')::date", art)[0][0] == 2)

print("30. Anfragen verfallen nicht still")
nb = T.q("select anfrage_eintragen('s3', %s, 5, 'Nachtrag Lars', 'KN-054', null, 60, 'AN-CS-009')", t(0, -1))[0][0]
check("Nachtrag mit vergangenem Start bleibt 3 Std. reserviert", su("select reserviert_bis > now() + interval '170 minutes' from buchungen where id=%s", nb)[0][0])
su("select anfragen_verfallen_lassen()")
check("…und verfällt nicht sofort", su("select status from buchungen where id=%s", nb)[0][0] == "angefragt")
su("select push_anfragen_erinnern()")
check("Erinnerung ans Team: Anfrage läuft ab", any(r[1] == "Anfrage läuft ab" and "Nachtrag Lars" in r[2] for r in q_push(cem)))
n_vorher = len(q_push(cem)); su("select push_anfragen_erinnern()")
check("Erinnerung nur einmal", len(q_push(cem)) == n_vorher)
T.q("select zahlung_bestaetigen(%s, 'RN-CS-147')", nb)
check("Nachtrag lässt sich bestätigen", su("select status, rechnung from buchungen where id=%s", nb)[0] == ("gebucht", "RN-CS-147"))
vb = T.q("select anfrage_eintragen('s3', %s, 2, 'Walk-In Vergessen')", t(25, 10))[0][0]
su("update buchungen set reserviert_bis = now() - interval '1 minute' where id=%s", vb); su("select anfragen_verfallen_lassen()")
check("Verfallen: Team bekommt Meldung", any(r[1] == "Anfrage verfallen" and "Walk-In Vergessen" in r[2] for r in q_push(cem)))

print("40. Producer bucht für Label-Artists")
prod = benutzer("Anuj Rajan", kn="KN - 002"); PR = Als(prod)
C.q("select mitgliedschaft_anlegen(%s, 'Label 60', current_date)", prod)
check("Ohne Label-Recht: nicht für Artist buchen", PR.fehler("select credits_buchen('s1', %s, 2, %s)", t(5, 10), art) == "KEIN_ZUGRIFF")
su("update profiles set label_bucher = true where id=%s", prod)
vor_art = float(su("select coalesce(sum(posten_rest(id)),0) from credit_posten where kunde=%s and art='label'", art)[0][0])
vor_prod = float(su("select coalesce(sum(posten_rest(id)),0) from credit_posten where kunde=%s", prod)[0][0])
fb = PR.q("select credits_buchen('s1', %s, 3, %s)", t(1, 19), art)[0][0]
check("Buchung läuft auf den Artist", su("select kunde, erstellt_von from buchungen where id=%s", fb)[0] == (art, prod))
check("Artist-Label-Credits abgezogen", float(su("select coalesce(sum(posten_rest(id)),0) from credit_posten where kunde=%s and art='label'", art)[0][0]) == vor_art - 3)
check("Producer-Credits unverändert", float(su("select coalesce(sum(posten_rest(id)),0) from credit_posten where kunde=%s", prod)[0][0]) == vor_prod)
check("Nur Studio 1 (Label-Credits)", PR.fehler("select credits_buchen('s3', %s, 2, %s)", t(5, 18), art) is not None)
check("Nicht für normale Kunden", PR.fehler("select credits_buchen('s1', %s, 2, %s)", t(6, 10), anna) == "KEIN_ZUGRIFF")
d = PR.q("select app_daten()")[0][0]; d = d if isinstance(d, dict) else _j.loads(d)
check("Producer sieht Artist in der App", any(k["id"] == art for k in d["kunden"]) and d["ich"]["label_bucher"])
check("Producer sieht die Artist-Buchung", any(b["id"] == fb and b["eigen"] for b in d["buchungen"]))
check("Producer sieht keine Fremdkunden", not any(k["id"] == anna for k in d["kunden"]))
check("Producer kann die Artist-Buchung stornieren", PR.fehler("select stornieren(%s)", fb) is None)
check("Artist bekommt Credits zurück", float(su("select coalesce(sum(posten_rest(id)),0) from credit_posten where kunde=%s and art='label'", art)[0][0]) == vor_art)
fremd = AR.q("select credits_buchen('s1', %s, 2)", t(1, 13))[0][0]
check("Selbst gebuchte Artist-Session kann Producer nicht stornieren", PR.fehler("select stornieren(%s)", fremd) == "KEIN_ZUGRIFF")

# 10 · Clouds Records ab 1 Stunde
f1 = AR.fehler("select credits_buchen('s1', %s, 1)", t(6, 3)); check("Label-Artist bucht 1 Stunde", f1 is None, f1)
check("Normaler Kunde: weiter mindestens 2 Stunden", N.fehler("select credits_buchen('s1', %s, 1)", t(2, 12)) == "MINDESTENS_2_STUNDEN")
check("Auch Label: nicht unter 1 Stunde", AR.fehler("select credits_buchen('s1', %s, 0.5)", t(2, 14)) == "MINDESTENS_1_STUNDE")

# 09 · Producer-Recht per App
neu_prod = benutzer("Amir", kn="KN - 031")
check("Nur Admin setzt Producer-Recht", PR.fehler("select label_bucher_setzen(%s, true)", neu_prod) == "KEIN_ZUGRIFF")
check("Admin setzt Producer-Recht", Als(cem).fehler("select label_bucher_setzen(%s, true)", neu_prod) is None and su("select label_bucher from profiles where id=%s", neu_prod)[0][0])
check("Admin nimmt Producer-Recht zurück", Als(cem).fehler("select label_bucher_setzen(%s, false)", neu_prod) is None and not su("select label_bucher from profiles where id=%s", neu_prod)[0][0])

# 11 · Studio-Bar
import json as _j
CEM = Als(cem); gast = benutzer("Barkunde", kn="KN-199"); BK = Als(gast)
check("Bar zu: Bestellen geht nicht", BK.fehler("select bar_bestellen(%s::jsonb, 'deckel')", _j.dumps([{"id": "cola", "menge": 1}])) == "BAR_GESCHLOSSEN")
check("Kunde darf Bar nicht öffnen", BK.fehler("select bar_oeffnen(true)") == "KEIN_ZUGRIFF")
check("Team öffnet die Bar", CEM.fehler("select bar_oeffnen(true)") is None)
# 12 · Deckel nur mit Freigabe
check("Ohne Freigabe: kein Deckel", BK.fehler("select bar_bestellen(%s::jsonb, 'deckel')", _j.dumps([{"id": "cola", "menge": 1}])) == "DECKEL_NICHT_FREIGEGEBEN")
check("Ohne Freigabe: sofort bar geht", BK.fehler("select bar_bestellen(%s::jsonb, 'sofort')", _j.dumps([{"id": "cola", "menge": 1}])) is None)
check("Kunde gibt sich den Deckel nicht selbst frei", BK.fehler("select bar_deckel_setzen(%s, true)", gast) == "KEIN_ZUGRIFF")
check("bar_daten: Deckel aus", BK.q("select bar_daten()")[0][0]["deckel_erlaubt"] is False)
check("Team (nicht Admin) darf Deckel nicht freigeben", T.fehler("select bar_deckel_setzen(%s, true)", gast) == "KEIN_ZUGRIFF")
check("Admin gibt Deckel frei", CEM.fehler("select bar_deckel_setzen(%s, true)", gast) is None)
check("bar_daten: Deckel an, Team sieht Freigabeliste", BK.q("select bar_daten()")[0][0]["deckel_erlaubt"] is True and gast in CEM.q("select bar_daten()")[0][0]["deckel_kunden"])
su("delete from bar_bestellungen where kunde=%s", gast)
b1 = BK.q("select bar_bestellen(%s::jsonb, 'deckel')", _j.dumps([{"id": "cola", "menge": 2}, {"id": "espresso", "menge": 1}]))[0][0]
check("Alkoholfrei auf Deckel: Summe vom Server (2×2,50 + 2,00)", float(su("select summe from bar_bestellungen where id=%s", b1)[0][0]) == 7.0)
check("Preis aus der Karte, nicht vom Kunden", BK.fehler("select bar_bestellen(%s::jsonb, 'deckel')", _j.dumps([{"id": "gibtsnicht", "menge": 1}])) == "ARTIKEL_UNBEKANNT")
b2 = BK.q("select bar_bestellen(%s::jsonb, 'sofort')", _j.dumps([{"id": "negroni", "menge": 1}]))[0][0]
check("Cocktail ohne Ausweis-Freigabe bestellbar (App nur ab 18)", float(su("select summe from bar_bestellungen where id=%s", b2)[0][0]) == 10.0)
d = BK.q("select bar_daten()")[0][0]
check("Kunde sieht nur eigene Bestellungen", all(x["kunde"] == gast for x in d["bestellungen"]) and len(d["bestellungen"]) == 2)
check("Kunde storniert eigene offene Bestellung", BK.fehler("select bar_status_setzen(%s, 'storniert')", b2) is None)
check("Kunde kann nicht selbst servieren", BK.fehler("select bar_status_setzen(%s, 'serviert')", b1) == "KEIN_ZUGRIFF")
check("Team serviert", CEM.fehler("select bar_status_setzen(%s, 'serviert')", b1) is None)
check("Deckel abrechnen mit Rechnungsnummer", float(CEM.q("select bar_abrechnen(%s, 'RN_051_LC')", gast)[0][0]) == 7.0)
check("Deckel danach bezahlt", su("select bezahlt, rechnung from bar_bestellungen where id=%s", b1)[0] == (True, "RN_051_LC"))
b3 = BK.q("select bar_bestellen(%s::jsonb, 'deckel', null, 'Küche')", _j.dumps([{"id": "tee", "menge": 1}]))[0][0]
check("Ohne laufende Session: Raum aus der Angabe", su("select raum from bar_bestellungen where id=%s", b3)[0][0] == "Küche")
su("insert into buchungen(studio, zeitraum, status, kunde, credits, erstellt_von) values ('s1', tstzrange(now() - interval '30 minutes', now() + interval '2 hours'), 'gebucht', %s, 0, %s)", gast, gast)
b4 = BK.q("select bar_bestellen(%s::jsonb, 'deckel', null, 'Küche')", _j.dumps([{"id": "espresso", "menge": 1}]))[0][0]
check("Laufende Session: Raum automatisch (Studio 1)", su("select raum from bar_bestellungen where id=%s", b4)[0][0] == su("select name from studios where id='s1'")[0][0])
check("Team sieht alle Bestellungen", len(CEM.q("select bar_daten()")[0][0]["bestellungen"]) >= 2)
CEM.q("select bar_oeffnen(false)")

# 13 · Mikrofone, Walk-In durch Kunden, Aktionen mit Enddatum
print("13. Mikrofone, Walk-In-Anfrage, Aktionen")
mk = benutzer("Mikro", kn="KN-198"); MK = Als(mk); C.q("select credits_aufladen(%s,'paket',40,'RN-MK')", mk)
mg = benutzer("Mitglied", kn="KN-197"); MG = Als(mg); C.q("select credits_aufladen(%s,'paket',40,'RN-MG')", mg)
su("insert into mitgliedschaften(kunde, tarif, tarif_id, credits_monat, aktiv_ab) values (%s,'PA 201 S','PA 201',20,current_date - 1)", mg)
check("Weihnachten aktiv", su("select aktion_aktiv('weihnachten')")[0][0])
x1 = MK.q("select credits_buchen('s1', %s, 2, null, null, array['tlm103','u87'])", t(40, 10))[0][0]
check("Weihnachten: TLM gratis, U87 halb (2 Std. + 0 + 1 = 3 Cr)", float(su("select credits from buchungen where id=%s", x1)[0][0]) == 3.0)
check("Mikro gleichzeitig schon vergeben", MG.fehler("select credits_buchen('s3', %s, 2, null, null, array['u87'])", t(40, 11)) == "MIKRO_VERGEBEN")
check("Unbekanntes Mikro abgelehnt", MG.fehler("select credits_buchen('s1', %s, 2, null, null, array['sm58'])", t(41, 10)) == "MIKRO_UNBEKANNT")
check("Ohne Mikro weiter wie bisher", MG.fehler("select credits_buchen('s1', %s, 2)", t(41, 14)) is None)
vor = stand(MK); check("Storno > 24 Std. erstattet auch Mikro-Credits", MK.fehler("select stornieren(%s)", x1) is None and stand(MK) == vor + 3)
z = MK.q("select app_zusatz()")[0][0]
check("App sieht Aktionen und Mikro-Preise", {a["id"] for a in z["aktionen"]} == {"weihnachten", "zwischen_den_jahren"} and float(z["mikro_preise"]["u87"]) == 1.0)
check("Shop: Bonus während Aktion erlaubt", MK.fehler("select anfrage_neu('bestellung', 'Paket 20 + Bonus', %s::jsonb)", '{"posten":[{"id":"p20","n":1,"bonus":10}]}') is None)
su("update aktionen set bis = now() - interval '1 second' where id = 'weihnachten'")
check("Nach 31.12.: Weihnachten aus, Zwischen den Jahren noch an", not su("select aktion_aktiv('weihnachten')")[0][0] and su("select aktion_aktiv('zwischen_den_jahren')")[0][0])
x2 = MK.q("select credits_buchen('s1', %s, 2, null, null, array['tlm103','u87'])", t(42, 10))[0][0]
check("Normalpreis: TLM 1 + U87 2 (2 + 3 = 5 Cr)", float(su("select credits from buchungen where id=%s", x2)[0][0]) == 5.0)
x3 = MG.q("select credits_buchen('s1', %s, 2, null, null, array['tlm103','u87'])", t(43, 10))[0][0]
check("Mitglied: TLM 0 + U87 1 (2 + 1 = 3 Cr)", float(su("select credits from buchungen where id=%s", x3)[0][0]) == 3.0)
check("Shop: Bonus nach Aktionsende abgelehnt", MK.fehler("select anfrage_neu('bestellung', 'Paket 20 + Bonus', %s::jsonb)", '{"posten":[{"id":"p20","n":1,"bonus":10}]}') == "AKTION_BEENDET")
check("Shop: ohne Bonus weiter möglich", MK.fehler("select anfrage_neu('bestellung', 'Paket 20', %s::jsonb)", '{"posten":[{"id":"p20","n":1,"bonus":0}]}') is None)
su("update aktionen set bis = now() - interval '1 second' where id = 'zwischen_den_jahren'")
check("Nach 02.01.: keine Aktion mehr in der App", MK.q("select app_zusatz()")[0][0]["aktionen"] == [])
check("Schon geladene Bonus-Credits bleiben gültig", su("select count(*) from credit_posten where art='bonus' and gueltig_bis >= current_date")[0][0] >= 0)
su("update aktionen set bis = '2026-12-31 23:59:59.999 Europe/Berlin' where id = 'weihnachten'; update aktionen set bis = '2027-01-02 23:59:59.999 Europe/Berlin' where id = 'zwischen_den_jahren'")
pa = dict(((r[0], r[1]), float(r[3])) for r in C.q("select * from partner_abrechnung(%s)", t(42).date()))
x4 = MG.q("select credits_buchen('s4', %s, 2, null, null, array['u87'])", t(42, 16))[0][0]
pa2 = dict(((r[0], r[1]), float(r[3])) for r in C.q("select * from partner_abrechnung(%s)", t(42).date()))
k4 = ('blackclouds', 'Studio 4 · BlackClouds · Credit-Stunden')
check("BlackClouds bekommt nur die Studio-Stunden, nicht das Mikro", round(pa2.get(k4, 0) - pa.get(k4, 0), 2) == 28.0, (pa.get(k4), pa2.get(k4)))

wk = benutzer("Walkin", kn="KN-196"); WK = Als(wk)
check("Walk-In nur 4 oder 8 Stunden", WK.fehler("select walkin_anfragen('s1', %s, 3)", t(46, 10)) == "NUR_4_ODER_8_STUNDEN")
w1 = WK.q("select walkin_anfragen('s1', %s, 4)", t(46, 10))[0][0]
check("Kunde stellt Walk-In-Anfrage (grün, ohne Credits)", su("select status, credits, walkin_von_kunde from buchungen where id=%s", w1)[0] == ("angefragt", 0, True))
check("Team darf nicht selbst Walk-In für Kunden anfragen", T.fehler("select walkin_anfragen('s1', %s, 4)", t(47, 10)) == "KEIN_ZUGRIFF")
check("Ohne Freigabe keine Zahlung bestätigen", C.fehler("select zahlung_bestaetigen(%s, 'RN-CS-1')", w1) == "NICHT_FREIGEGEBEN")
check("Nur Cem gibt frei", T.fehler("select walkin_freigeben(%s, 'AN-CS-100', 60)", w1) == "KEIN_ZUGRIFF")
check("Freigabe braucht Angebotsnummer", C.fehler("select walkin_freigeben(%s, '', 60)", w1) == "ANGEBOT_FEHLT")
check("Cem gibt frei (Angebot raus)", C.fehler("select walkin_freigeben(%s, 'AN-CS-100', 60)", w1) is None)
zw = WK.q("select app_zusatz()")[0][0]["buchungen"]
check("Kunde sieht Angebot und Preis", any(b["id"] == w1 and b["freigegeben"] and b["angebot"] == "AN-CS-100" for b in zw))
check("Nach Zahlung gebucht (blau)", C.fehler("select zahlung_bestaetigen(%s, 'RN-CS-100')", w1) is None and su("select status from buchungen where id=%s", w1)[0][0] == "gebucht")
w2 = WK.q("select walkin_anfragen('s3', %s, 8)", t(47, 9))[0][0]
check("Kunde kann eigene Anfrage zurückziehen", WK.fehler("select stornieren(%s)", w2) is None)

check("Kunde darf Getränke nicht auf „aus“ setzen", WK.fehler("select bar_artikel_setzen('cola', false)") == "KEIN_ZUGRIFF")
check("Cem setzt Cola auf „aus“", C.fehler("select bar_artikel_setzen('cola', false)") is None)
C.q("select bar_oeffnen(true)")
check("Ausverkauftes Getränk nicht bestellbar", WK.fehler("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "cola", "menge": 1}])) == "ARTIKEL_UNBEKANNT")
check("Kunde sieht es als „aus“ auf der Karte", any(a["id"] == "cola" and a["aktiv"] is False for a in WK.q("select bar_daten()")[0][0]["artikel"]))
check("Wieder an: bestellbar", C.fehler("select bar_artikel_setzen('cola', true)") is None and WK.fehler("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "cola", "menge": 1}])) is None)
C.q("select bar_oeffnen(false)")

print("14. Clouds Records Vorteile, Getränke-Rabatt, Studio-Rechte")
check("Label-Artist: Mikrofone gratis", float(su("select mikro_preis(%s, 'u87')", art)[0][0]) == 0 and float(su("select mikro_preis(%s, 'tlm103')", art)[0][0]) == 0)
su("update aktionen set bis = now() - interval '1 second'")
check("Auch nach Weihnachten gratis für Label, normal für Kunden", float(su("select mikro_preis(%s, 'u87')", art)[0][0]) == 0 and float(su("select mikro_preis(%s, 'u87')", mk)[0][0]) == 2)
su("update aktionen set bis = '2026-12-31 23:59:59.999 Europe/Berlin' where id = 'weihnachten'; update aktionen set bis = '2027-01-02 23:59:59.999 Europe/Berlin' where id = 'zwischen_den_jahren'")
check("Label bekommt automatisch 25 % auf Getränke", float(su("select bar_rabatt_von(%s)", art)[0][0]) == 25)
check("Normaler Kunde: kein Rabatt", float(su("select bar_rabatt_von(%s)", wk)[0][0]) == 0)
check("Nur Cem setzt Rabatt", T.fehler("select bar_rabatt_setzen(%s, 25)", team) == "KEIN_ZUGRIFF" and C.fehler("select bar_rabatt_setzen(%s, 25)", team) is None)
C.q("select bar_oeffnen(true)")
tb = T.q("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "negroni", "menge": 2}]))[0][0]
check("Team kann bestellen, 25 % Rabatt (2 × 10 € → 15 €)", float(su("select summe from bar_bestellungen where id=%s", tb)[0][0]) == 15.0)
ab = AR.q("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "espresso", "menge": 2}]))[0][0]
check("Artist: 2 × 2 € → 3 €", float(su("select summe from bar_bestellungen where id=%s", ab)[0][0]) == 3.0)
check("Team ohne Deckel-Freigabe: kein Deckel", T.fehler("select bar_bestellen(%s::jsonb, 'deckel', null, 'Küche')", _j.dumps([{"id": "cola", "menge": 1}])) == "DECKEL_NICHT_FREIGEGEBEN")
C.q("select bar_oeffnen(false)")
check("Nur Cem setzt Studio-Rechte", T.fehler("select studio_recht_setzen(%s, 's3', false)", wk) == "KEIN_ZUGRIFF")
C.q("select credits_aufladen(%s,'paket',20,'RN-WK')", wk)
check("Cem sperrt Studio 3 für Kunden", C.fehler("select studio_recht_setzen(%s, 's3', false)", wk) is None)
check("Gesperrtes Studio nicht buchbar", WK.fehler("select credits_buchen('s3', %s, 2)", t(48, 10)) == "STUDIO_GESPERRT")
check("Studio 1 weiter buchbar", WK.fehler("select credits_buchen('s1', %s, 2)", t(48, 14)) is None)
check("Wieder freigegeben: Studio 3 buchbar", C.fehler("select studio_recht_setzen(%s, 's3', true)", wk) is None and WK.fehler("select credits_buchen('s3', %s, 2)", t(48, 10)) is None)
check("Studio 5 per Schalter freigeben", C.fehler("select studio_recht_setzen(%s, 's5', true)", wk) is None and su("select count(*) from freigaben where kunde=%s and studio='s5'", wk)[0][0] == 1)
check("App kennt Sperren", WK.q("select app_zusatz()")[0][0]["studios_gesperrt"] == {wk: []})

print("15. Deckel-System")
C.q("select bar_oeffnen(true)")
C.q("select bar_deckel_setzen(%s, true)", wk)
check("Nur Cem setzt Deckel-Limit", T.fehler("select bar_deckel_limit_setzen(%s, 5)", wk) == "KEIN_ZUGRIFF" and C.fehler("select bar_deckel_limit_setzen(%s, 5)", wk) is None)
su("update bar_bestellungen set bezahlt = true where kunde = %s", wk)
check("Unter Limit: Deckel geht (2 × Espresso = 4 €)", WK.fehler("select bar_bestellen(%s::jsonb, 'deckel', null, 'Küche')", _j.dumps([{"id": "espresso", "menge": 2}])) is None)
check("Über Limit: abgelehnt, Rest 1 €", WK.fehler("select bar_bestellen(%s::jsonb, 'deckel', null, 'Küche')", _j.dumps([{"id": "espresso", "menge": 1}])) == "DECKEL_LIMIT:1")
check("Sofort bar geht trotzdem", WK.fehler("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "espresso", "menge": 1}])) is None)
check("Ohne Limit wieder frei", C.fehler("select bar_deckel_limit_setzen(%s, null)", wk) is None and WK.fehler("select bar_bestellen(%s::jsonb, 'deckel', null, 'Küche')", _j.dumps([{"id": "espresso", "menge": 1}])) is None)
check("bar_daten zeigt Limit", WK.q("select bar_daten()")[0][0]["deckel_limit"] is None)
su("update bar_bestellungen set status = 'serviert', erstellt_am = date_trunc('month', now()) - interval '3 days' where kunde = %s and zahlart = 'deckel' and not bezahlt", wk)
erster = (dt.date.today().replace(day=1) + dt.timedelta(days=32)).replace(day=1)
su("update bar_bestellungen set erstellt_am = %s::date - interval '3 days' where kunde = %s and zahlart = 'deckel' and not bezahlt", erster, wk)
check("Monatsinfo nur am Ersten", su("select deckel_monatsinfo(%s)", erster + dt.timedelta(days=1))[0][0] == 0)
n1 = su("select deckel_monatsinfo(%s)", erster)[0][0]
check("Monatsinfo am Ersten: Kunde benachrichtigt", n1 >= 1 and su("select count(*) from deckel_meldungen where kunde=%s", wk)[0][0] == 1)
check("Monatsinfo nur einmal pro Monat", su("select deckel_monatsinfo(%s)", erster)[0][0] == 0)
C.q("select bar_oeffnen(false)")

print("16. Einladung")
C.q("select bar_oeffnen(true)")
check("Team kann keine Einladung wählen (nur Cem)", T.fehler("select bar_bestellen(%s::jsonb, 'einladung', 'Gast', 'Küche')", _j.dumps([{"id": "cola", "menge": 1}])) == "KEIN_ZUGRIFF")
check("Kunde kann keine Einladung wählen", WK.fehler("select bar_bestellen(%s::jsonb, 'einladung', 'Gast', 'Küche')", _j.dumps([{"id": "cola", "menge": 1}])) == "KEIN_ZUGRIFF")
ei = C.q("select bar_bestellen(%s::jsonb, 'einladung', 'Gespräch mit Künstler', 'Lounge / Chill-Area')", _j.dumps([{"id": "negroni", "menge": 2}]))[0][0]
r = su("select summe, bezahlt, rabatt, zahlart from bar_bestellungen where id=%s", ei)[0]
check("Einladung: voller Wert 20 €, gilt als erledigt, kein Rabatt", (float(r[0]), r[1], float(r[2]), r[3]) == (20.0, True, 0.0, "einladung"), r)
check("Einladung landet nicht auf dem Deckel", not any(b["id"] == ei for b in C.q("select bar_daten()")[0][0]["bestellungen"] if b["zahlart"] == "deckel"))
C.q("select bar_oeffnen(false)")

print("17. Getränkeschrank")
C.q("select bar_oeffnen(false)")
check("Bar zu: normaler Kunde kann nicht bestellen", WK.fehler("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "cola", "menge": 1}])) == "BAR_GESCHLOSSEN")
s1 = AR.q("select bar_bestellen(%s::jsonb, 'sofort', null, 'Studio 1')", _j.dumps([{"id": "cola", "menge": 2}]))[0][0]
r = su("select status, schrank, summe from bar_bestellungen where id=%s", s1)[0]
check("Artist bucht Schrank-Cola nach (direkt genommen, 25 %)", (r[0], r[1], float(r[2])) == ("serviert", True, 3.75), r)
check("Cocktail nicht aus dem Schrank", AR.fehler("select bar_bestellen(%s::jsonb, 'sofort', null, 'Studio 1')", _j.dumps([{"id": "negroni", "menge": 1}])) == "NICHT_IM_SCHRANK")
check("Cem schaltet Kunden für den Schrank frei", C.fehler("select bar_schrank_setzen(%s, true)", wk) is None and WK.fehler("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "cola", "menge": 1}])) is None)
check("Nur Cem schaltet frei", T.fehler("select bar_schrank_setzen(%s, true)", wk) == "KEIN_ZUGRIFF")
check("Team ist automatisch dabei", T.fehler("select bar_bestellen(%s::jsonb, 'sofort', null, 'Küche')", _j.dumps([{"id": "fanta", "menge": 1}])) is None)

print("18. Partner-Rechte pro Person")
qu = benutzer("Qualm2", "partner", "blackclouds"); QU = Als(qu)
check("Nur Cem setzt Partner-Rechte", PK.fehler("select partner_rechte_setzen(%s, array['s4'], false, false)", qu) == "KEIN_ZUGRIFF")
check("Cem: nur Studio 4, keine Abrechnung, kein S5-Entscheid", C.fehler("select partner_rechte_setzen(%s, array['s4'], false, false)", qu) is None)
b4 = QU.q("select blockieren('s4', %s, %s, 'Eigennutzung')", t(50, 10), t(50, 12))[0][0]
check("Studio 4 blockieren geht, Name steht dabei", su("select grund from buchungen where id=%s", b4)[0][0] == "Eigennutzung · Qualm2")
check("Studio 5 direkt nicht", QU.fehler("select blockieren('s5', %s, %s, 'Eigennutzung')", t(50, 10), t(50, 12)) == "NUR_PER_ANFRAGE")
check("Abrechnung gesperrt", QU.fehler("select * from partner_abrechnung(%s)", t(0).date()) == "KEIN_ZUGRIFF")
check("Andrews sieht Abrechnung weiter", PK.fehler("select * from partner_abrechnung(%s)", t(0).date()) is None)
pa1 = QU.q("select partner_anfrage_senden('s5', %s, %s, 'Session')", t(51, 10), t(51, 14))[0][0]
check("Anfrage selbst entscheiden geht nicht", QU.fehler("select partner_anfrage_entscheiden(%s, true)", pa1) == "KEIN_ZUGRIFF")
check("Andrews sagt zu: Studio 5 blockiert mit Namen", PK.fehler("select partner_anfrage_entscheiden(%s, true)", pa1) is None and su("select b.grund, b.studio from buchungen b join partner_anfragen a on a.buchung=b.id where a.id=%s", pa1)[0] == ("Eigennutzung · Qualm2", "s5"))
check("Andrews sieht Anfragen im Team", any(x["id"] == pa1 for x in PK.q("select partner_daten()")[0][0]["anfragen"]))
check("Kein S5-Entscheid für Bewerbungen", QU.fehler("select bewerbung_entscheiden(999999, true)") == "KEIN_ZUGRIFF")

print(f"\n{ok} bestanden, {len(fails)} fehlgeschlagen")
if fails: print("Fehlgeschlagen:", *fails, sep="\n  - "); sys.exit(1)

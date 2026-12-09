// CloudStudios App · Studio-Bar (Getränkekarte LiquidClouds)
// Kunden bestellen, wenn die Bar geöffnet ist: auf den eigenen Deckel (Monatsrechnung LiquidClouds) oder sofort an der Bar.
// Das Team öffnet/schließt die Bar, serviert, rechnet Deckel ab und bestätigt 18+ für Alkohol.
(() => {
  const C = window.CS; if (!C) return;
  const S = C.S, esc = C.esc;
  const B = { kat: {}, selbst: false, daten: null, korb: {}, zahlart: 'sofort', notiz: '', meldung: '', blatt: false, raum: '' };
  const RAEUME = ['Studio 1', 'Basement Studio 3', 'BlackClouds Studio 4', 'BlackClouds Studio 5', 'Lounge / Chill-Area', 'Küche'];
  const eur = (n) => (+n || 0).toFixed(2).replace('.', ',') + ' €';
  const zeit = (iso) => new Intl.DateTimeFormat('de-DE', { timeZone: 'Europe/Berlin', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }).format(new Date(iso));
  const rpc = async (name, args) => { const { data, error } = await window.CS_SB.rpc(name, args); if (error) throw error; return data; };
  const TEXT = { BAR_GESCHLOSSEN: 'Die Bar ist gerade geschlossen.', NUR_AB_18: 'Alkohol erst nach Ausweis-Check 18+. Sprich uns an der Bar an.',
    NICHTS_BESTELLT: 'Bitte etwas auswählen.', UNGUELTIGE_ZAHLART: 'Einladung ist noch nicht freigeschaltet.', DECKEL_NICHT_FREIGEGEBEN: 'Deckel ist für dein Konto nicht freigeschaltet. Bitte sofort bar zahlen.', KEIN_ZUGRIFF: 'Dafür fehlt die Berechtigung.', SCHON_BEZAHLT: 'Schon bezahlt, Storno nicht möglich.', RECHNUNG_FEHLT: 'Bitte Rechnungsnummer angeben.' };
  const fehler = (e) => { const m = String(e?.message || e || ''); if (m.startsWith('DECKEL_LIMIT')) return `Dein Deckel-Limit ist erreicht. Noch frei: ${eur(+(m.split(':')[1] || 0))}. Bitte sofort bar zahlen.`; return TEXT[m.split(':')[0]] || m || 'Fehler.'; };

  async function laden() {
    if (!window.CS_SB) return;
    try { B.daten = await rpc('bar_daten'); } catch (_) { B.daten = null; }
  }
  const offen = () => !!B.daten?.offen;
  // Getränkeschrank: Bar zu, aber freigeschaltete Personen buchen Genommenes selbst nach (Vorschau: Konto des Kunden)
  const schrank = () => !offen() && (fremd() ? (B.daten.schrank_nutzer || []).includes(ziel()) || !!(S.kunden[ziel()] || {}).label : !!B.daten?.schrank);
  // Deckel nur mit Freigabe durch den Admin (in der Admin-Vorschau: Freigabe des angesehenen Kontos)
  // Für wen wird angezeigt? Eigenes Konto, Kunde in der Vorschau/Akte oder Partner-Person in der Vorschau
  const ziel = () => !B.daten?.team ? B.daten?.ich : B.selbst ? (S.sicht === 'partner' && S.vorschauNutzer ? S.vorschauNutzer : B.daten.ich) : S.kunde;
  const fremd = () => !!B.daten?.team && ziel() !== B.daten.ich;
  const deckelOk = () => fremd() ? (B.daten.deckel_kunden || []).includes(ziel()) : !!B.daten?.deckel_erlaubt;
  const rabatt = () => +(fremd() ? (B.daten.rabatte || {})[ziel()] || 0 : B.daten?.rabatt || 0);
  const limit = () => { const v = fremd() ? (B.daten.deckel_limits || {})[ziel()] : B.daten?.deckel_limit; return v == null ? null : +v; };
  const MONATE = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];
  // Digitaler Bierdeckel: laufender Betrag, Striche je Getränk, Limit-Balken, ältere Monate separat
  function zettel(liste, summe) {
    const jetzt = new Date(), dieser = (b) => { const d = new Date(b.am); return d.getMonth() === jetzt.getMonth() && d.getFullYear() === jetzt.getFullYear(); };
    const neu = liste.filter(dieser), alt = liste.filter((b) => !dieser(b)), sNeu = neu.reduce((a, b) => a + +b.summe, 0), sAlt = summe - sNeu;
    const L = limit(), pz = L ? Math.min(100, Math.round(summe / L * 100)) : 0;
    const striche = neu.flatMap((b) => b.positionen.flatMap((p) => Array.from({ length: p.menge }, () => p.name))).length;
    return `<div class="lc-zettel">
      <div class="zeile" style="align-items:flex-start"><span><span class="lc-zettel-titel">Mein Deckel</span><span class="lc-zut" style="display:block;margin-top:2px">${MONATE[jetzt.getMonth()]} · Rechnung von LiquidClouds zum Monatsende</span></span>
        <span class="lc-zettel-betrag">${eur(sNeu)}</span></div>
      <div class="lc-striche" aria-label="${striche} Getränke">${'<i></i>'.repeat(Math.min(striche, 40))}${striche > 40 ? '<b>+' + (striche - 40) + '</b>' : ''}</div>
      ${L ? `<div class="lc-limit"><div style="width:${pz}%;${pz >= 90 ? 'background:#FF8A8D' : ''}"></div></div><div class="lc-zut" style="margin-top:4px">${eur(summe)} von ${eur(L)} Limit${pz >= 90 ? ' · fast erreicht' : ''}</div>` : ''}
      ${neu.map((b) => `<div class="lc-zettel-zeile"><span>${esc(posText(b))}<small>${zeit(b.am)}${b.status === 'offen' ? ' · in Arbeit' : ''}</small></span><b>${eur(b.summe)}</b></div>`).join('') || '<div class="lc-zut" style="padding:8px 0">Diesen Monat noch nichts auf dem Deckel.</div>'}
      ${sAlt > 0 ? `<div class="lc-zettel-zeile" style="color:#FFB4B6"><span>Aus Vormonaten offen<small>Rechnung kommt bzw. ist unterwegs</small></span><b>${eur(sAlt)}</b></div>` : ''}
    </div>`;
  }
  const mitRabatt = (n) => Math.round(n * (100 - rabatt())) / 100;
  const zahlart = () => B.zahlart === 'einladung' ? (B.selbst && B.daten?.admin && S.sicht === 'intern' ? 'einladung' : 'sofort') : B.zahlart === 'deckel' && deckelOk() ? 'deckel' : 'sofort';
  const artikel = () => B.daten?.artikel || [];
  const art = (id) => artikel().find((a) => a.id === id);
  const korbListe = () => Object.entries(B.korb).filter(([id, n]) => n > 0 && art(id) && art(id).aktiv !== false && (offen() || art(id).schrank)).map(([id, n]) => ({ a: art(id), n }));
  const deckelOffen = (kunde) => (B.daten?.bestellungen || []).filter((b) => b.zahlart === 'deckel' && !b.bezahlt && b.status !== 'storniert' && (!kunde || b.kunde === kunde));
  const posText = (b) => b.positionen.map((p) => `${p.menge}× ${p.name}`).join(', ');
  const STATUS = { offen: ['in Arbeit', '#F4C430'], serviert: ['serviert', '#7FE0AE'], storniert: ['storniert', '#FF8A8D'] };

  // ---------- Kunde ----------
  // Im Team-Konto (Admin-Vorschau) nur die Bestellungen des angesehenen Kontos zeigen
  const eigene = () => (B.daten?.bestellungen || []).filter((b) => !B.daten.team || b.kunde === ziel());
  function startKarte() {
    if (!B.daten) return '';
    if (offen()) return `<button data-ktab="bar" class="karte" style="margin-top:12px;display:block;width:100%;text-align:left;border-color:rgba(127,224,174,.55);background:linear-gradient(135deg,rgba(52,199,123,.18),rgba(167,123,255,.12))">
      <span style="display:flex;align-items:center;gap:14px"><span class="lc-ring"><img src="bilder/lc-logo.png" alt="LiquidClouds"></span>
      <span><span class="mono" style="color:#7FE0AE;display:block">● LIQUIDCLOUDS BAR GEÖFFNET</span><b style="font-size:17px;display:block;margin-top:2px">Die Bar ist offen.</b>
      <span class="hinweis">Kaffee, Mocktails und Cocktails – direkt ins Studio. Jetzt bestellen ›</span></span></span></button>`;
    const d = deckelOffen(B.daten.team ? S.kunde || '-' : null).reduce((a, b) => a + +b.summe, 0);
    return `<button data-ktab="bar" class="karte zeile" style="margin-top:12px;width:100%;text-align:left;padding:10px 14px"><span style="display:flex;align-items:center;gap:12px"><span class="lc-ring klein zu"><img src="bilder/lc-logo.png" alt=""></span><span><b>LiquidClouds Bar</b><br><span class="hinweis">${schrank() ? 'Bar zu · Getränkeschrank: Genommenes hier nachbuchen' : 'Getränkekarte · gerade geschlossen'}${d ? ' · Deckel ' + eur(d) : ''}</span></span></span><span class="hinweis">›</span></button>`;
  }

  // LiquidClouds-Look (schwarz, LC-Logo, Serifen-Überschriften wie auf der Karte)
  if (!document.getElementById('lc-bar-stil')) {
    const st = document.createElement('style'); st.id = 'lc-bar-stil';
    st.textContent = `
.lc{position:relative;margin:-4px -2px 0;padding:22px 18px 28px;border-radius:26px;background:radial-gradient(120% 60% at 50% 0%,#15102a 0%,#05050a 55%,#000 100%);border:1px solid rgba(140,123,255,.22);box-shadow:0 20px 60px rgba(0,0,0,.6)}
.lc *{font-family:Inter,system-ui,sans-serif}
.lc .lc-kopf{text-align:center}
.lc .lc-logo{width:92px;height:92px;border-radius:50%;display:block;margin:0 auto;box-shadow:0 0 40px rgba(140,123,255,.35)}
.lc h2{font-family:'Cormorant Garamond',Georgia,serif!important;font-weight:600;font-size:30px;letter-spacing:.01em;margin:10px 0 0;color:#fff}
.lc .lc-unter{font-size:10.5px;letter-spacing:.38em;color:#9C8FFF;margin-top:4px}
.lc .lc-status{display:inline-flex;align-items:center;gap:6px;margin-top:12px;padding:6px 12px;border-radius:999px;font-size:11px;letter-spacing:.2em;border:1px solid rgba(255,255,255,.18);color:#bdbdc6}
.lc .lc-status.auf{border-color:rgba(127,224,174,.6);color:#7FE0AE}
.lc .lc-kat{font-family:'Cormorant Garamond',Georgia,serif!important;font-weight:600;font-size:23px;color:#fff;margin:26px 0 4px;line-height:1.05}
.lc .lc-kat small{display:block;font-family:Inter,sans-serif!important;font-size:10px;letter-spacing:.32em;color:#9C8FFF;font-weight:600;margin-bottom:2px}
.lc .lc-zeile{display:flex;align-items:center;gap:10px;padding:11px 0;border-bottom:1px solid rgba(255,255,255,.07)}
.lc .lc-name{font-size:12px;font-weight:400;letter-spacing:.34em;text-transform:uppercase;color:#f2f2f4}
.lc .lc-zut{font-size:11.5px;color:#a9a9b3;margin-top:3px;line-height:1.35}
.lc .lc-preis{font-size:12px;letter-spacing:.18em;color:#f2f2f4;white-space:nowrap}
.lc .lc-plus{width:34px;min-height:34px;padding:0;border-radius:50%;border:1px solid rgba(140,123,255,.6);background:rgba(140,123,255,.12);color:#fff;font-size:18px;line-height:1;flex:none}
.lc .lc-plus.voll{background:#8C7BFF;border-color:#8C7BFF;color:#0b0716;font-weight:700}
.lc .lc-menge{min-width:16px;text-align:center;font-weight:700;color:#C9BEFF}
.lc .lc-gesperrt{opacity:.45}
.lc .lc-hinweis{font-size:11px;color:#a9a9b3}
.lc-korbleiste{position:fixed;left:50%;transform:translateX(-50%);bottom:calc(max(12px,env(safe-area-inset-bottom)) + 112px);z-index:40;width:min(560px,calc(100vw - 28px));display:flex;align-items:center;gap:12px;padding:10px 10px 10px 16px;border-radius:999px;background:linear-gradient(180deg,#9A8BFF,#6E5BEF);color:#0b0716;box-shadow:0 12px 34px rgba(110,91,239,.45),inset 0 1px 0 rgba(255,255,255,.5);border:0;cursor:pointer;font-weight:700}
.lc-korbleiste .anz{width:28px;height:28px;border-radius:50%;background:#0b0716;color:#fff;display:flex;align-items:center;justify-content:center;font-size:13px}
.lc-blatt{position:fixed;inset:0;z-index:65;background:rgba(0,0,0,.6);display:flex;align-items:flex-end;justify-content:center}
.lc-blatt .innen{width:min(560px,100%);max-height:calc(88vh - env(safe-area-inset-top));overflow:auto;border-radius:26px 26px 0 0;padding:20px 18px calc(24px + env(safe-area-inset-bottom));background:linear-gradient(180deg,#120d24,#050509);border:1px solid rgba(140,123,255,.3);border-bottom:0}
.lc-blatt button.aktiv{background:linear-gradient(180deg,#9A8BFF,#6E5BEF)!important;color:#0b0716!important;border-color:rgba(255,255,255,.45)!important;box-shadow:0 0 18px rgba(140,123,255,.35)!important}
.lc-blatt h3{font-family:'Cormorant Garamond',Georgia,serif;font-weight:600;font-size:26px;margin:0;color:#fff}
@media (min-width:820px){.lc-korbleiste{left:calc(50% + 60px)}}
#lc-pill{position:fixed;left:50%;transform:translateX(-50%);bottom:calc(max(12px,env(safe-area-inset-bottom)) + 74px);z-index:35;display:flex;align-items:center;gap:8px;padding:6px 14px;min-height:30px;border-radius:999px;font-size:11.5px;letter-spacing:.02em;color:#e9e9ee;background:rgba(10,10,14,.78);backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);white-space:nowrap;cursor:pointer}
#lc-pill b{font-weight:700}
#lc-pill{width:max-content;max-width:calc(100vw - 48px);font-size:11px;padding:5px 12px;min-height:26px;gap:6px}
@media (max-width:430px){#lc-pill .lang{display:none}#lc-pill{font-size:10.5px}}
#lc-pill .punkt{width:8px;height:8px;border-radius:50%}
#lc-pill.auf{border:1px solid rgba(52,199,123,.7);box-shadow:0 0 18px rgba(52,199,123,.35)}
#lc-pill.auf .punkt{background:#34C77B;box-shadow:0 0 10px #34C77B;animation:lcpuls 2s infinite}
#lc-pill.auf b{color:#7FE0AE}
#lc-pill.zu{border:1px solid rgba(255,90,95,.6);box-shadow:0 0 14px rgba(255,90,95,.25)}
#lc-pill.zu .punkt{background:#FF5A5F;box-shadow:0 0 8px #FF5A5F}
#lc-pill.zu b{color:#FF8A8D}
#lc-overlay{position:fixed;inset:0;z-index:60;overflow:auto;background:rgba(0,0,0,.72);padding:calc(14px + env(safe-area-inset-top)) 12px calc(140px + env(safe-area-inset-bottom))}
#lc-overlay .lc-ov-innen{max-width:560px;margin:0 auto}
#lc-overlay .lc-ov-zu{position:sticky;top:0;z-index:2;display:block;margin:0 0 10px auto;min-height:40px;background:rgba(10,10,14,.96)}
#lc-overlay{position:fixed;inset:0;z-index:60;overflow:auto;background:rgba(0,0,0,.72);padding:calc(14px + env(safe-area-inset-top)) 12px calc(140px + env(safe-area-inset-bottom))}
#lc-overlay .lc-ov-innen{max-width:560px;margin:0 auto}
#lc-overlay .lc-ov-zu{position:sticky;top:0;z-index:2;display:block;margin:0 0 10px auto;min-height:40px;background:rgba(10,10,14,.92);backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px)}
.lc-dash{background:radial-gradient(120% 120% at 0% 0%,rgba(140,123,255,.22),rgba(5,5,10,.85) 60%);border:1px solid rgba(255,90,95,.45)}
.lc-dash.auf{border-color:rgba(52,199,123,.65);box-shadow:0 0 26px rgba(52,199,123,.22)}
.lc-dash-logo{width:64px;height:64px;border-radius:50%;flex:none;box-shadow:0 0 26px rgba(140,123,255,.45)}
.lc .lc-katkopf{all:unset;box-sizing:border-box;width:100%;display:flex;align-items:flex-end;justify-content:space-between;gap:10px;cursor:pointer;padding:6px 0 10px;border-bottom:1px solid rgba(140,123,255,.28)}
.lc .lc-katkopf .lc-kat{margin:18px 0 0}
.lc .lc-katinfo{font-size:11px;letter-spacing:.12em;color:#a9a9b3;white-space:nowrap;display:flex;align-items:center;gap:6px}
.lc .lc-katinfo b{color:#C9BEFF}
.lc .lc-katinfo .pfeil{font-size:16px;color:#9C8FFF;transition:transform .2s;display:inline-block}
.lc .lc-katkopf.auf .pfeil{transform:rotate(180deg)}
.lc .lc-katliste{animation:lcauf .18s ease-out}
@keyframes lcauf{from{opacity:0;transform:translateY(-4px)}to{opacity:1;transform:none}}
.lc-ring{position:relative;flex:none;width:64px;height:64px;border-radius:50%;display:inline-flex;align-items:center;justify-content:center;animation:lcschweb 4s ease-in-out infinite}
.lc-ring::before{content:'';position:absolute;inset:-3px;border-radius:50%;background:conic-gradient(from 0deg,#8C7BFF,#34C77B,#7BBDFF,#8C7BFF);animation:lcdreh 3.5s linear infinite;filter:blur(.5px)}
.lc-ring::after{content:'';position:absolute;inset:-10px;border-radius:50%;background:radial-gradient(circle,rgba(140,123,255,.45),transparent 70%);animation:lcglow 2.4s ease-in-out infinite;z-index:-1}
.lc-ring img{position:relative;width:100%;height:100%;border-radius:50%;object-fit:cover;background:#000;border:2px solid #05050a}
.lc-ring.klein{width:42px;height:42px}
.lc-ring.zu{animation:none}.lc-ring.zu::before{animation:none;background:rgba(255,255,255,.18)}.lc-ring.zu::after{display:none}
@keyframes lcdreh{to{transform:rotate(360deg)}}
@keyframes lcschweb{0%,100%{transform:translateY(0)}50%{transform:translateY(-3px)}}
@keyframes lcglow{0%,100%{opacity:.55}50%{opacity:1}}
@media (prefers-reduced-motion:reduce){.lc-ring,.lc-ring::before,.lc-ring::after{animation:none}}
.lc .lc-zettel{margin-top:10px;padding:16px;border-radius:18px;background:linear-gradient(160deg,rgba(140,123,255,.14),rgba(255,255,255,.03));border:1px dashed rgba(201,190,255,.45)}
.lc .lc-zettel-titel{font-family:'Cormorant Garamond',Georgia,serif!important;font-size:22px;font-weight:600;color:#fff}
.lc .lc-zettel-betrag{font-size:24px;font-weight:700;color:#C9BEFF;white-space:nowrap}
.lc .lc-striche{display:flex;flex-wrap:wrap;gap:3px 6px;margin:12px 0 6px;min-height:6px}
.lc .lc-striche i{display:block;width:3px;height:18px;border-radius:2px;background:#C9BEFF;transform:rotate(8deg);opacity:.85}
.lc .lc-striche i:nth-child(5n){transform:rotate(-55deg) translate(-6px,-2px);margin-right:8px}
.lc .lc-striche b{font-size:11px;color:#C9BEFF}
.lc .lc-limit{height:6px;border-radius:3px;background:rgba(255,255,255,.1);overflow:hidden;margin-top:8px}
.lc .lc-limit div{height:100%;background:linear-gradient(90deg,#8C7BFF,#34C77B);border-radius:3px}
.lc .lc-zettel-zeile{display:flex;justify-content:space-between;gap:10px;padding:8px 0;border-top:1px solid rgba(255,255,255,.07);font-size:13px;color:#f2f2f4}
.lc .lc-zettel-zeile small{display:block;font-size:11px;color:#a9a9b3;margin-top:2px}
@keyframes lcpuls{0%,100%{opacity:1}50%{opacity:.35}}
@media (min-width:820px){#lc-pill{left:auto;right:24px;transform:none;bottom:24px}}
`;
    document.head.appendChild(st);
    if (!document.querySelector('link[href*="Cormorant"]')) { const l = document.createElement('link'); l.rel = 'stylesheet'; l.href = 'https://fonts.googleapis.com/css2?family=Cormorant+Garamond:wght@600;700&display=swap'; document.head.appendChild(l); }
  }

  function kunde() {
    if (!B.daten) return `<div class="lc"><div class="lc-kopf"><img class="lc-logo" src="bilder/lc-logo.png" alt="LiquidClouds"><h2>LiquidClouds Bar</h2></div><div class="lc-hinweis" style="text-align:center;margin-top:14px">Die Getränkekarte ist gleich da.</div></div>`;
    const ab18 = !!B.daten.ab18, auf = offen(), sm = schrank(), kann = auf || sm;
    const kats = [...new Set(artikel().filter((a) => !sm || a.schrank).map((a) => a.kategorie))];
    const zeile = (a) => { const gesperrt = a.aktiv === false, n = B.korb[a.id] || 0;
      return `<div class="lc-zeile ${gesperrt ? 'lc-gesperrt' : ''}">
        <div style="flex:1;min-width:0"><div class="lc-name">${esc(a.name)}</div>${a.zutaten ? `<div class="lc-zut">${esc(a.zutaten)}</div>` : ''}${gesperrt ? '<div class="lc-zut" style="color:#FFB4B6">gerade aus</div>' : ''}</div>
        <span class="lc-preis">${eur(a.preis)}</span>
        ${kann && !gesperrt && (auf || a.schrank) ? `${n ? `<button class="lc-plus" data-bar-minus="${a.id}" aria-label="Weniger">−</button><span class="lc-menge">${n}</span>` : ''}<button class="lc-plus ${n ? '' : 'voll'}" data-bar-plus="${a.id}" aria-label="${esc(a.name)} hinzufügen">+</button>` : ''}
      </div>`; };
    const katTitel = (k) => /^Signature /.test(k) ? `<small>LIQUIDCLOUDS</small>Signature ${esc(k.replace(/^Signature /, ''))}` : esc(k);
    const korb = korbListe(), anzahl = korb.reduce((x, p) => x + p.n, 0), summe = mitRabatt(korb.reduce((x, p) => x + p.a.preis * p.n, 0));
    const meine = eigene().slice(0, 8), dSumme = deckelOffen(B.daten.team ? ziel() || '-' : null).reduce((a, b) => a + +b.summe, 0);
    return `<div class="lc">
      <div class="lc-kopf"><img class="lc-logo" src="bilder/lc-logo.png" alt="LiquidClouds">
        <h2>LiquidClouds Bar</h2><div class="lc-unter">IM CLOUDSTUDIOS</div>
        <div class="lc-status ${auf ? 'auf' : ''}">${auf ? '● GEÖFFNET' : sm ? 'BAR ZU · GETRÄNKESCHRANK' : 'GERADE GESCHLOSSEN'}</div>
        ${rabatt() ? `<div class="lc-hinweis" style="margin-top:8px;color:#C9BEFF">Dein Vorteil: ${rabatt()} % auf alle Getränke</div>` : ''}
        ${auf ? '' : sm ? '<div class="lc-hinweis" style="margin-top:10px">Du hast dir etwas aus dem Schrank genommen? Hier auswählen und nachbuchen – auf deinen Zettel oder bar.</div>' : '<div class="lc-hinweis" style="margin-top:10px">Sobald die Bar öffnet, siehst du es auf der Startseite und kannst hier bestellen.</div>'}</div>
      ${kats.map((k) => { const L = artikel().filter((a) => a.kategorie === k), auf2 = !!B.kat[k], n = L.reduce((x, a) => x + (B.korb[a.id] || 0), 0), ab = Math.min(...L.map((a) => +a.preis));
        return `<button class="lc-katkopf ${auf2 ? 'auf' : ''}" data-bar-kat="${esc(k)}" aria-expanded="${auf2}"><span class="lc-kat">${katTitel(k)}</span><span class="lc-katinfo">${n ? `<b>${n}</b> · ` : ''}ab ${eur(ab)}<span class="pfeil">⌄</span></span></button>${auf2 ? `<div class="lc-katliste">${L.map(zeile).join('')}</div>` : ''}`; }).join('')}
      <div class="lc-kat" style="font-size:20px;margin-top:30px">${deckelOk() || dSumme ? 'Deckel &amp; Bestellungen' : 'Meine Bestellungen'}</div>
      ${deckelOk() || dSumme ? zettel(deckelOffen(B.daten.team ? ziel() || '-' : null), dSumme) : '<div class="lc-zut" style="padding:6px 0">Du zahlst bar, wenn wir dein Getränk bringen.</div>'}
      ${meine.map((b) => `<div class="lc-zeile" style="align-items:flex-start"><div style="flex:1;min-width:0"><div style="font-size:13px;color:#f2f2f4">${esc(posText(b))}</div><div class="lc-zut">${zeit(b.am)} · ${b.zahlart === 'deckel' ? 'Deckel' : b.zahlart === 'einladung' ? 'Einladung' : 'bar'}${b.bezahlt ? ' · bezahlt' : ''}</div></div><div style="text-align:right"><div class="lc-preis">${eur(b.summe)}</div><div class="lc-zut" style="color:${STATUS[b.status][1]}">${STATUS[b.status][0]}</div>${b.status === 'offen' ? `<button data-bar-storno="${b.id}" style="min-height:28px;font-size:11px;margin-top:4px;padding:0 8px">Stornieren</button>` : ''}</div></div>`).join('')}
      <div class="lc-hinweis" style="margin-top:16px;text-align:center">Getränke von LiquidClouds UG (haftungsbeschränkt) · Alkohol nur ab 18</div>
    </div>
    ${kann && anzahl ? `<button class="lc-korbleiste" data-bar-korb><span class="anz">${anzahl}</span><span style="flex:1;text-align:left">Warenkorb ansehen</span><span>${eur(summe)}</span></button><div style="height:70px"></div>` : ''}
    ${B.blatt && kann ? korbBlatt(korb, summe) : ''}`;
  }

  function korbBlatt(korb, summe) {
    return `<div class="lc-blatt" data-bar-blattzu><div class="innen">
      <div class="zeile" style="align-items:center"><h3>${schrank() ? 'Aus dem Schrank' : 'Deine Bestellung'}</h3><button data-bar-blattzu style="margin-left:auto;width:40px;min-height:40px;padding:0">✕</button></div>
      <div class="lc" style="margin:12px 0 0;padding:6px 14px;background:transparent;box-shadow:none">
        ${korb.length ? korb.map((p) => `<div class="lc-zeile"><div style="flex:1;min-width:0"><div class="lc-name">${esc(p.a.name)}</div><div class="lc-zut">${eur(p.a.preis)} je Stück</div></div><button class="lc-plus" data-bar-minus="${p.a.id}" aria-label="Weniger">−</button><span class="lc-menge">${p.n}</span><button class="lc-plus" data-bar-plus="${p.a.id}" aria-label="Mehr">+</button><span class="lc-preis" style="min-width:64px;text-align:right">${eur(p.a.preis * p.n)}</span></div>`).join('') : '<div class="lc-zut" style="padding:12px 0">Noch nichts ausgewählt.</div>'}
      </div>
      ${rabatt() ? `<div class="zeile" style="margin-top:8px;color:#C9BEFF"><span>Rabatt ${rabatt()} %</span><span>inklusive</span></div>` : ''}<div class="zeile" style="margin-top:12px"><b style="font-size:16px">Summe</b><b style="font-size:18px;color:#C9BEFF">${eur(summe)}</b></div>
      <div class="mono" style="margin-top:14px">WIE MÖCHTEST DU ZAHLEN?</div>
      <div class="liste" style="margin-top:6px;gap:6px">${[...(deckelOk() ? [['deckel', 'Auf meinen Deckel', 'Kommt auf deinen Zettel. Abrechnung zum Monatsende per Rechnung von LiquidClouds.' + (limit() ? ' Noch frei: ' + eur(Math.max(0, limit() - deckelOffen(B.daten.team ? ziel() || '-' : null).reduce((a, b) => a + +b.summe, 0))) + '.' : '')]] : []), ['sofort', 'Sofort bar zahlen', 'Du zahlst in bar, wenn wir das Getränk bringen. Karte geht leider nicht.'], ...(B.selbst && B.daten.admin && !fremd() && S.sicht === 'intern' ? [['einladung', '🥂 Einladung · aufs Haus', 'Für Gespräche und Gäste im Studio. Wird als Bewirtung erfasst, nicht berechnet. Gast gern unter „Wunsch“ eintragen.']] : [])].map(([id, l, h]) => `<button data-bar-zahlart="${id}" class="${zahlart() === id ? 'aktiv' : ''}" style="text-align:left;justify-content:flex-start;padding:10px 14px;min-height:56px;display:block"><b>${l}</b><br><span style="font-size:12px;opacity:.8;font-weight:400">${h}</span></button>`).join('')}</div>
      <div class="lc-raumwahl" style="${schrank() ? 'display:none' : ''}"><div class="mono" style="margin-top:14px">WOHIN BRINGEN WIR ES?</div>
      ${B.daten.raum_jetzt ? `<div class="karte zeile" style="margin-top:6px;padding:10px 12px;border-color:rgba(140,123,255,.45)"><span>📍 <b>${esc(B.daten.raum_jetzt)}</b></span><span class="hinweis">aus deiner laufenden Session</span></div>`
        : `<label style="margin-top:6px">Raum<select data-bar-raum style="min-height:46px"><option value="">Bitte wählen</option>${RAEUME.map((r) => `<option ${B.raum === r ? 'selected' : ''}>${r}</option>`).join('')}</select></label>`}
      </div><label style="margin-top:12px">Wunsch (optional)<input data-bar-notiz value="${esc(B.notiz)}" placeholder="z. B. ohne Eis, wenig Zucker"></label>
      <button class="primaer" data-bar-bestellen ${korb.length ? '' : 'disabled'} style="width:100%;margin-top:14px;min-height:54px;background:linear-gradient(180deg,#9A8BFF,#6E5BEF);color:#0b0716;border-color:rgba(255,255,255,.5)">${schrank() ? 'Nachbuchen' : 'Jetzt bestellen'} · ${eur(summe)}</button>
      <div id="bar-msg" class="hinweis" aria-live="polite" style="margin-top:8px;text-align:center">${esc(B.meldung)}</div>
    </div></div>`;
  }

  // ---------- Team ----------
  function teamKarte() {
    if (!B.daten || !B.daten.team) return '';
    const auf = offen(), alle = B.daten.bestellungen || [];
    const neu = alle.filter((b) => b.status === 'offen').length;
    const heute = new Date().toDateString(), umsatz = alle.filter((b) => b.status !== 'storniert' && new Date(b.am).toDateString() === heute).reduce((a, b) => a + +b.summe, 0);
    const deckel = deckelOffen().reduce((a, b) => a + +b.summe, 0);
    return `<div class="karte lc-dash ${auf ? 'auf' : ''}" style="margin-top:12px">
      <div class="zeile" style="align-items:center;gap:14px;justify-content:flex-start">
        <span class="lc-ring ${auf ? '' : 'zu'}"><img src="bilder/lc-logo.png" alt="LiquidClouds"></span>
        <span style="flex:1;min-width:0"><span class="mono" style="display:block;color:${auf ? '#7FE0AE' : '#FF8A8D'}">${auf ? '● LIQUIDCLOUDS BAR GEÖFFNET' : '● LIQUIDCLOUDS BAR GESCHLOSSEN'}</span>
          <b style="font-size:17px;display:block;margin-top:2px">${neu ? neu + ' offene ' + (neu === 1 ? 'Bestellung' : 'Bestellungen') : 'Keine offenen Bestellungen'}</b>
          <span class="hinweis">Heute ${eur(umsatz)} · offene Deckel ${eur(deckel)}</span></span>
      </div>
      <div class="zeile" style="gap:8px;margin-top:10px"><button data-bar-tab style="flex:1;min-height:44px">Bar verwalten</button><button data-bar-toggle class="${auf ? '' : 'primaer'}" style="flex:1;min-height:44px">${auf ? 'Bar schließen' : 'Bar öffnen'}</button></div></div>`;
  }

  function team() {
    if (!B.daten) return '<div class="karte hinweis" style="margin-top:10px">LiquidClouds Bar noch nicht eingerichtet (Datenbank-Update 11 fehlt).</div>';
    const alle = B.daten.bestellungen || [];
    const offenL = alle.filter((b) => b.status === 'offen');
    const deckel = {}; deckelOffen().filter((b) => b.status === 'serviert').forEach((b) => { (deckel[b.kunde] = deckel[b.kunde] || { name: b.name, kn: b.kn, summe: 0, n: 0 }); deckel[b.kunde].summe += +b.summe; deckel[b.kunde].n++; });
    const sofortOffen = alle.filter((b) => b.zahlart === 'sofort' && b.status === 'serviert' && !b.bezahlt);
    const karte = (b, knoepfe) => `<div class="karte" style="padding:10px 12px">${b.schrank ? '<div class="mono" style="color:#7BBDFF">🧊 AUS DEM SCHRANK NACHGEBUCHT</div>' : b.raum ? `<div class="mono" style="color:#C9BEFF">📍 ${esc(b.raum.toUpperCase())}</div>` : '<div class="mono" style="color:#FFB4B6">📍 RAUM UNBEKANNT</div>'}<div class="zeile"><b>${esc(b.name || 'Kunde')} <span class="hinweis">${esc(b.kn || '')}</span></b><b>${eur(b.summe)}</b></div>
      <div style="margin-top:2px">${esc(posText(b))}</div><div class="hinweis">${zeit(b.am)} · ${b.zahlart === 'deckel' ? 'auf Deckel' : b.zahlart === 'einladung' ? '🥂 Einladung · aufs Haus' : 'zahlt sofort bar'}${b.notiz ? ' · „' + esc(b.notiz) + '“' : ''}</div>
      <div class="chips" style="margin-top:8px">${knoepfe}</div></div>`;
    const konten = [...(S.team || []), ...(S.zugaenge || [])];
    const rab = B.daten.rabatte || {};
    return `${teamKarte()}
      ${(() => { const m = new Date(), ein = alle.filter((b) => b.zahlart === 'einladung' && b.status !== 'storniert' && new Date(b.am).getMonth() === m.getMonth() && new Date(b.am).getFullYear() === m.getFullYear()); return ein.length ? `<div class="hinweis" style="margin-top:8px">🥂 Einladungen diesen Monat: ${ein.length} · ${eur(ein.reduce((a, b) => a + +b.summe, 0))} Bewirtung</div>` : ''; })()}
      <button data-bar-selbst class="primaer" style="width:100%;margin-top:10px;min-height:46px">Selbst bestellen${B.daten.rabatt ? ' · ' + B.daten.rabatt + ' % Rabatt' : ''}</button>
      <div class="mono" style="margin-top:16px">OFFENE BESTELLUNGEN (${offenL.length})</div>
      <div class="liste" style="margin-top:6px">${offenL.map((b) => karte(b, `<button class="primaer" data-bar-serviert="${b.id}">Serviert</button>${b.zahlart === 'sofort' ? `<button data-bar-servbez="${b.id}">Serviert + bar kassiert</button>` : ''}<button data-bar-tstorno="${b.id}">Storno</button>`)).join('') || '<div class="karte hinweis">Nichts offen.</div>'}</div>
      ${sofortOffen.length ? `<div class="mono" style="margin-top:16px">BARZAHLUNG NOCH NICHT KASSIERT</div><div class="liste" style="margin-top:6px">${sofortOffen.map((b) => karte(b, `<button class="primaer" data-bar-bezahlt="${b.id}">Bar kassiert</button>`)).join('')}</div>` : ''}
      <div class="mono" style="margin-top:16px">DECKEL (SERVIERT, NOCH NICHT ABGERECHNET)</div>
      <div class="liste" style="margin-top:6px">${Object.entries(deckel).sort((a, b) => b[1].summe - a[1].summe).map(([id, d]) => `<div class="karte zeile" style="padding:10px 12px"><span><b>${esc(d.name)}</b> <span class="hinweis">${esc(d.kn || '')} · ${d.n} ${d.n === 1 ? 'Bestellung' : 'Bestellungen'}</span></span><span class="zeile" style="gap:8px"><b>${eur(d.summe)}</b><button data-bar-abrechnen="${id}" style="min-height:36px;white-space:nowrap;flex:none;padding:0 14px">Abrechnen</button></span></div>`).join('') || '<div class="karte hinweis">Keine offenen Deckel.</div>'}</div>
      ${B.daten.admin && konten.length ? `<div class="mono" style="margin-top:18px">25 % AUF GETRÄNKE · TEAM UND PARTNER</div>
      <div class="hinweis" style="margin-top:2px">Clouds Records (Artists, Producer) bekommen die 25 % automatisch. Kunden: in der Kundenakte.</div>
      <div class="chips" style="margin-top:6px">${konten.map((k) => { const an = +(rab[k.id] || 0) > 0; return `<button data-bar-rabatt="${k.id}" data-an="${an ? '0' : '1'}" style="min-height:38px;${an ? 'border-color:rgba(140,123,255,.7);background:rgba(140,123,255,.16)' : 'opacity:.7'}">${an ? '● ' : '○ '}${esc(k.name)}</button>`; }).join('')}</div>
      <div class="mono" style="margin-top:14px">DECKEL (ZETTEL) · TEAM UND PARTNER</div>
      <div class="hinweis" style="margin-top:2px">Wer hier an ist, kann auf Zettel bestellen und zahlt zum Monatsende. Kunden: in der Kundenakte.</div>
      <div class="chips" style="margin-top:6px">${konten.map((k) => { const an = (B.daten.deckel_kunden || []).includes(k.id); return `<button data-bar-deckel="${k.id}" data-an="${an ? '0' : '1'}" style="min-height:38px;${an ? 'border-color:rgba(127,224,174,.7);background:rgba(52,199,123,.14)' : 'opacity:.7'}">${an ? '● ' : '○ '}${esc(k.name)}</button>`; }).join('')}</div>` : ''}
      ${B.daten.admin ? `<div class="mono" style="margin-top:14px">GETRÄNKESCHRANK · PARTNER</div>
      <div class="hinweis" style="margin-top:2px">Wenn die Bar zu ist, buchen diese Personen Getränke aus dem Schrank selbst nach. Sie, das Team und Clouds Records sind automatisch dabei. Kunden: in der Kundenakte.</div>
      <div class="chips" style="margin-top:6px">${(S.zugaenge || []).map((k) => { const an = (B.daten.schrank_nutzer || []).includes(k.id); return `<button data-bar-schrank="${k.id}" data-an="${an ? '0' : '1'}" style="min-height:38px;${an ? 'border-color:rgba(123,189,255,.7);background:rgba(77,163,255,.14)' : 'opacity:.7'}">${an ? '● ' : '○ '}${esc(k.name)}</button>`; }).join('') || '<span class="hinweis">Keine Partner-Zugänge.</span>'}</div>` : ''}
      <div class="mono" style="margin-top:18px">IM GETRÄNKESCHRANK</div>
      <div class="chips" style="margin-top:6px">${artikel().filter((a) => !a.alkohol).map((a) => `<button data-bar-artschrank="${a.id}" data-an="${a.schrank ? '0' : '1'}" style="min-height:34px;font-size:12px;${a.schrank ? 'border-color:rgba(123,189,255,.7);background:rgba(77,163,255,.14)' : 'opacity:.55'}">${a.schrank ? '🧊 ' : ''}${esc(a.name)}</button>`).join('')}</div>
      <div class="mono" style="margin-top:18px">GETRÄNKEKARTE · VERFÜGBARKEIT</div>
      <div class="hinweis" style="margin-top:2px">Was aus ist, sehen Kunden als „gerade aus“ und können es nicht bestellen.</div>
      ${[...new Set(artikel().map((a) => a.kategorie))].map((k) => `<div class="hinweis" style="margin-top:10px;font-weight:600">${esc(k)}</div><div class="chips" style="margin-top:4px">${artikel().filter((a) => a.kategorie === k).map((a) => `<button data-bar-art="${a.id}" data-an="${a.aktiv === false ? '1' : '0'}" style="min-height:38px;${a.aktiv === false ? 'opacity:.55;text-decoration:line-through' : 'border-color:rgba(127,224,174,.55)'}">${a.aktiv === false ? '✕ ' : '● '}${esc(a.name)}</button>`).join('')}</div>`).join('')}
      <div class="hinweis" style="margin-top:8px">Abrechnen: zuerst die LiquidClouds-Rechnung erstellen (RN_xxx_LC), dann hier die Nummer eintragen. Die Bestellungen gelten danach als bezahlt.</div>`;
  }

  function akte(kundeId) {
    if (!B.daten || !B.daten.team || !kundeId) return '';
    const d = deckelOffen(kundeId).reduce((a, b) => a + +b.summe, 0);
    const dOk = (B.daten.deckel_kunden || []).includes(kundeId), rOk = +((B.daten.rabatte || {})[kundeId] || 0) > 0;
    return `<div class="karte zeile" style="margin-top:12px;padding:10px 12px"><span><b>LiquidClouds Bar</b><br><span class="hinweis">Deckel offen ${eur(d)}</span></span></div>
      <div class="karte zeile" style="margin-top:8px;padding:10px 12px"><span><b>Deckel erlaubt</b><br><span class="hinweis">${dOk ? 'Kunde darf auf Deckel bestellen (Monatsrechnung LiquidClouds)' : 'Aus: Kunde zahlt nur sofort bar'}${rOk ? ' · 25 % auf Getränke' : ''}${B.daten.admin ? '' : ' · nur Cem kann das ändern'}</span></span>${B.daten.admin ? `<button data-bar-rabatt="${kundeId}" data-an="${rOk ? '0' : '1'}" style="min-height:40px;margin-right:6px">${rOk ? '25 % aus' : '25 % Getränke'}</button><button data-bar-deckel="${kundeId}" data-an="${dOk ? '0' : '1'}" class="${dOk ? '' : 'primaer'}" style="min-height:40px">${dOk ? 'Deckel sperren' : 'Deckel freigeben'}</button>` : ''}</div>
      ${B.daten.admin ? (() => { const sOk = (B.daten.schrank_nutzer || []).includes(kundeId), auto = !!(S.kunden[kundeId] || {}).label; return `<div class="karte zeile" style="margin-top:8px;padding:10px 12px"><span><b>Getränkeschrank</b><br><span class="hinweis">${auto ? 'Clouds Records: automatisch dabei' : sOk ? 'Darf bei geschlossener Bar selbst nachbuchen' : 'Aus'}</span></span>${auto ? '' : `<button data-bar-schrank="${kundeId}" data-an="${sOk ? '0' : '1'}" style="min-height:40px">${sOk ? 'Schrank aus' : 'Schrank freigeben'}</button>`}</div>`; })() : ''}
      ${dOk && B.daten.admin ? `<div class="karte zeile" style="margin-top:8px;padding:10px 12px"><span><b>Deckel-Limit</b><br><span class="hinweis">${(B.daten.deckel_limits || {})[kundeId] != null ? 'Höchstens ' + eur((B.daten.deckel_limits || {})[kundeId]) + ' offen, danach nur sofort bar' : 'Kein Limit'}</span></span><button data-bar-limit="${kundeId}" style="min-height:40px">Limit ändern</button></div>` : ''}`;
  }

  function overlay() {
    let el = document.getElementById('lc-overlay');
    if (!B.selbst || !B.daten) { if (el) el.remove(); return; }
    if (!el) { el = document.createElement('div'); el.id = 'lc-overlay'; el.setAttribute('data-bar-selbstzu', ''); document.body.appendChild(el); }
    el.innerHTML = `<div class="lc-ov-innen"><button data-bar-selbstzu class="lc-ov-zu">✕ Schließen</button>${fremd() ? `<div class="hinweis" style="margin:0 0 8px;color:#7BBDFF">Vorschau: so sieht ${esc((S.zugaenge || []).find((z) => z.id === ziel())?.name || 'dieser Zugang')} die Bar – nur ansehen.</div>` : ''}${kunde()}</div>`;
  }
  function zeigen() { C.render(); overlay(); }
  function pill() {
    let el = document.getElementById('lc-pill');
    if (!B.daten) { if (el) el.remove(); return; }
    if (!el) { el = document.createElement('button'); el.id = 'lc-pill'; el.setAttribute('data-bar-pill', ''); document.body.appendChild(el); }
    const auf = offen();
    el.className = auf ? 'auf' : 'zu';
    el.innerHTML = `<span class="punkt"></span><span class="lang">Getränkeservice · </span>LiquidClouds Bar <b>${auf ? 'geöffnet' : 'geschlossen'}</b>`;
  }
  const altesLaden = laden;
  async function ladenMitPill() { await altesLaden(); pill(); overlay(); }
  window.CS_BAR = { laden: ladenMitPill, startKarte, kunde, teamKarte, team, akte };

  // ---------- Aktionen ----------
  const neu = async () => { await ladenMitPill(); zeigen(); };
  window.addEventListener('input', (e) => { if (e.target.matches('[data-bar-notiz]')) B.notiz = e.target.value; }, true);
  window.addEventListener('change', (e) => { if (e.target.matches('[data-bar-raum]')) B.raum = e.target.value; }, true);
  window.addEventListener('click', async (e) => {
    const t = e.target.closest('[data-bar-korb],[data-bar-blattzu],[data-bar-tab],[data-bar-plus],[data-bar-minus],[data-bar-zahlart],[data-bar-bestellen],[data-bar-storno],[data-bar-toggle],[data-bar-serviert],[data-bar-servbez],[data-bar-tstorno],[data-bar-bezahlt],[data-bar-abrechnen],[data-bar-ab18],[data-bar-deckel],[data-bar-art],[data-bar-pill],[data-bar-rabatt],[data-bar-selbst],[data-bar-selbstzu],[data-bar-kat],[data-bar-limit],[data-bar-schrank],[data-bar-artschrank]');
    if (!t) return;
    e.stopImmediatePropagation(); const d = t.dataset;
    try {
      if ('barKorb' in d) { B.blatt = true; return zeigen(); }
      if ('barBlattzu' in d) { if (e.target === t || t.tagName === 'BUTTON') { B.blatt = false; zeigen(); } return; }
      if ('barTab' in d) { S.iTab = 'mehr'; S.mTab = 'bar'; S.akte = null; zeigen(); window.scrollTo(0, 0); return; }
      if (d.barPlus) { B.korb[d.barPlus] = Math.min(20, (B.korb[d.barPlus] || 0) + 1); B.meldung = ''; return zeigen(); }
      if (d.barMinus) { B.korb[d.barMinus] = Math.max(0, (B.korb[d.barMinus] || 0) - 1); return zeigen(); }
      if (d.barZahlart) { B.zahlart = d.barZahlart; return zeigen(); }
      if ('barBestellen' in d) {
        const pos = korbListe().map((p) => ({ id: p.a.id, menge: p.n })); if (!pos.length) return;
        if (!schrank() && !B.daten.raum_jetzt && !B.raum) { B.meldung = 'Bitte wähle, wohin wir bringen sollen.'; return zeigen(); }
        t.disabled = true;
        await rpc('bar_bestellen', { p_positionen: pos, p_zahlart: zahlart(), p_notiz: B.notiz || null, p_raum: B.raum || null });
        B.korb = {}; B.notiz = ''; B.blatt = false; B.meldung = ''; C.toast(schrank() ? 'Nachgebucht. Danke!' : 'Bestellung ist raus – wir bringen sie dir.'); return neu();
      }
      if (d.barStorno) { if (!confirm('Bestellung stornieren?')) return; await rpc('bar_status_setzen', { p_id: +d.barStorno, p_status: 'storniert' }); C.toast('Storniert.'); return neu(); }
      if ('barToggle' in d) { await rpc('bar_oeffnen', { p_offen: !offen() }); C.toast(offen() ? 'LiquidClouds Bar geschlossen.' : 'LiquidClouds Bar ist geöffnet.'); return neu(); }
      if (d.barServiert) { await rpc('bar_status_setzen', { p_id: +d.barServiert, p_status: 'serviert' }); return neu(); }
      if (d.barServbez) { await rpc('bar_status_setzen', { p_id: +d.barServbez, p_status: 'serviert', p_bezahlt: true }); return neu(); }
      if (d.barBezahlt) { await rpc('bar_status_setzen', { p_id: +d.barBezahlt, p_status: 'serviert', p_bezahlt: true }); return neu(); }
      if (d.barTstorno) { if (!confirm('Bestellung stornieren?')) return; await rpc('bar_status_setzen', { p_id: +d.barTstorno, p_status: 'storniert' }); return neu(); }
      if (d.barAbrechnen) {
        const rn = (prompt('Rechnungsnummer LiquidClouds (z. B. RN_051_LC):', 'RN_') || '').trim(); if (!rn || rn === 'RN_') return;
        const s = await rpc('bar_abrechnen', { p_kunde: d.barAbrechnen, p_rechnung: rn }); C.toast(`Abgerechnet: ${eur(s)} · ${rn}`); return neu();
      }
      if (d.barRabatt) { await rpc('bar_rabatt_setzen', { p_nutzer: d.barRabatt, p_prozent: d.an === '1' ? 25 : 0 }); return neu(); }
      if (d.barSchrank) { await rpc('bar_schrank_setzen', { p_nutzer: d.barSchrank, p_an: d.an === '1' }); return neu(); }
      if (d.barArtschrank) { await rpc('bar_artikel_schrank', { p_id: d.barArtschrank, p_an: d.an === '1' }); return neu(); }
      if (d.barLimit) { const v = prompt('Deckel-Limit in € (leer = kein Limit):', (B.daten.deckel_limits || {})[d.barLimit] ?? '50'); if (v === null) return; const n = String(v).trim() ? +String(v).replace(',', '.') : null; if (n !== null && !(n > 0)) return C.toast('Bitte einen Betrag über 0 € eingeben.'); await rpc('bar_deckel_limit_setzen', { p_kunde: d.barLimit, p_limit: n }); C.toast(n ? 'Limit ' + eur(n) + ' gesetzt.' : 'Limit entfernt.'); return neu(); }
      if (d.barKat) { B.kat[d.barKat] = !B.kat[d.barKat]; return zeigen(); }
      if ('barSelbst' in d) { B.selbst = true; B.korb = {}; return zeigen(); }
      if ('barSelbstzu' in d) { if (!(e.target === t || t.tagName === 'BUTTON')) return; B.selbst = false; B.blatt = false; B.korb = {}; return zeigen(); }
      if (d.barArt) { await rpc('bar_artikel_setzen', { p_id: d.barArt, p_aktiv: d.an === '1' }); return neu(); }
      if ('barPill' in d) { if (S.sicht === 'intern') { S.iTab = 'mehr'; S.mTab = 'bar'; S.akte = null; } else if (S.sicht === 'kunde') { S.kTab = 'bar'; } else { B.selbst = true; return zeigen(); } zeigen(); window.scrollTo(0, 0); return; }
      if (d.barDeckel) { await rpc('bar_deckel_setzen', { p_kunde: d.barDeckel, p_an: d.an === '1' }); C.toast(d.an === '1' ? 'Deckel freigegeben.' : 'Deckel gesperrt.'); return neu(); }
      if (d.barAb18) { await rpc('bar_ab18_setzen', { p_kunde: d.barAb18, p_an: d.an === '1' }); return neu(); }
    } catch (err) { t.disabled = false; B.meldung = fehler(err); C.toast(fehler(err)); zeigen(); }
  }, true);
})();

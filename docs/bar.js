// CloudStudios App · Studio-Bar (Getränkekarte LiquidClouds)
// Kunden bestellen, wenn die Bar geöffnet ist: auf den eigenen Deckel (Monatsrechnung LiquidClouds) oder sofort an der Bar.
// Das Team öffnet/schließt die Bar, serviert, rechnet Deckel ab und bestätigt 18+ für Alkohol.
(() => {
  const C = window.CS; if (!C) return;
  const S = C.S, esc = C.esc;
  const B = { daten: null, korb: {}, zahlart: 'deckel', notiz: '', meldung: '' };
  const eur = (n) => (+n || 0).toFixed(2).replace('.', ',') + ' €';
  const zeit = (iso) => new Intl.DateTimeFormat('de-DE', { timeZone: 'Europe/Berlin', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }).format(new Date(iso));
  const rpc = async (name, args) => { const { data, error } = await window.CS_SB.rpc(name, args); if (error) throw error; return data; };
  const TEXT = { BAR_GESCHLOSSEN: 'Die Bar ist gerade geschlossen.', NUR_AB_18: 'Alkohol erst nach Ausweis-Check 18+. Sprich uns an der Bar an.',
    NICHTS_BESTELLT: 'Bitte etwas auswählen.', KEIN_ZUGRIFF: 'Dafür fehlt die Berechtigung.', SCHON_BEZAHLT: 'Schon bezahlt, Storno nicht möglich.', RECHNUNG_FEHLT: 'Bitte Rechnungsnummer angeben.' };
  const fehler = (e) => { const m = String(e?.message || e || ''); return TEXT[m.split(':')[0]] || m || 'Fehler.'; };

  async function laden() {
    if (!window.CS_SB) return;
    try { B.daten = await rpc('bar_daten'); } catch (_) { B.daten = null; }
  }
  const offen = () => !!B.daten?.offen;
  const artikel = () => B.daten?.artikel || [];
  const art = (id) => artikel().find((a) => a.id === id);
  const korbListe = () => Object.entries(B.korb).filter(([id, n]) => n > 0 && art(id)).map(([id, n]) => ({ a: art(id), n }));
  const deckelOffen = (kunde) => (B.daten?.bestellungen || []).filter((b) => b.zahlart === 'deckel' && !b.bezahlt && b.status !== 'storniert' && (!kunde || b.kunde === kunde));
  const posText = (b) => b.positionen.map((p) => `${p.menge}× ${p.name}`).join(', ');
  const STATUS = { offen: ['in Arbeit', '#F4C430'], serviert: ['serviert', '#7FE0AE'], storniert: ['storniert', '#FF8A8D'] };

  // ---------- Kunde ----------
  function startKarte() {
    if (!B.daten || B.daten.team) return '';
    if (offen()) return `<button data-ktab="bar" class="karte" style="margin-top:12px;display:block;width:100%;text-align:left;border-color:rgba(127,224,174,.55);background:linear-gradient(135deg,rgba(52,199,123,.18),rgba(167,123,255,.12))">
      <div class="mono" style="color:#7FE0AE">● LIQUIDCLOUDS BAR GEÖFFNET</div><b style="font-size:17px;display:block;margin-top:2px">In der Küche ist Betrieb.</b>
      <span class="hinweis">Kaffee, Mocktails, Cocktails von LiquidClouds – jetzt bestellen ›</span></button>`;
    const d = deckelOffen().reduce((a, b) => a + +b.summe, 0);
    return `<button data-ktab="bar" class="karte zeile" style="margin-top:12px;width:100%;text-align:left;padding:10px 14px"><span><b>LiquidClouds Bar</b><br><span class="hinweis">Getränkekarte · gerade geschlossen${d ? ' · Deckel ' + eur(d) : ''}</span></span><span class="hinweis">›</span></button>`;
  }

  function kunde() {
    if (!B.daten) return `<h2 style="font-size:22px">LiquidClouds Bar</h2><div class="karte hinweis" style="margin-top:12px">Die Getränkekarte ist gleich da.</div>`;
    const ab18 = !!B.daten.ab18, auf = offen();
    const kats = [...new Set(artikel().map((a) => a.kategorie))];
    const zeile = (a) => { const gesperrt = a.alkohol && !ab18, n = B.korb[a.id] || 0;
      return `<div class="zeile" style="padding:10px 0;border-bottom:1px solid rgba(255,255,255,.06);align-items:center;${gesperrt ? 'opacity:.5' : ''}">
        <div style="flex:1;min-width:0"><b style="display:block;font-size:14px;letter-spacing:.04em">${esc(a.name)}</b>${a.zutaten ? `<div class="hinweis" style="font-size:12px;line-height:1.3">${esc(a.zutaten)}</div>` : ''}${gesperrt ? '<div class="hinweis" style="font-size:11px;color:#FFB4B6">ab 18 · Ausweis-Check an der Bar</div>' : ''}</div>
        <span style="font-family:'Space Grotesk';font-weight:700;white-space:nowrap;margin:0 8px">${eur(a.preis)}</span>
        ${auf && !gesperrt ? `<div class="zeile" style="gap:4px;flex:none">${n ? `<button data-bar-minus="${a.id}" aria-label="Weniger" style="width:36px;min-height:36px;padding:0">−</button><b style="min-width:12px;text-align:center">${n}</b>` : ''}<button data-bar-plus="${a.id}" aria-label="${esc(a.name)} hinzufügen" class="${n ? '' : 'primaer'}" style="width:36px;min-height:36px;padding:0">+</button></div>` : ''}
      </div>`; };
    const korb = korbListe(), summe = korb.reduce((x, p) => x + p.a.preis * p.n, 0);
    const meine = (B.daten.bestellungen || []).slice(0, 8), deckel = deckelOffen(), dSumme = deckel.reduce((a, b) => a + +b.summe, 0);
    return `<div class="zeile" style="align-items:flex-end"><div><div class="mono">IM CLOUDSTUDIOS</div><h2 style="font-size:24px;margin-top:2px">LiquidClouds Bar</h2></div>
      <span class="mono" style="padding:6px 10px;border-radius:999px;border:1px solid ${auf ? 'rgba(127,224,174,.6);color:#7FE0AE' : 'rgba(255,255,255,.2)'}">${auf ? '● GEÖFFNET' : 'GESCHLOSSEN'}</span></div>
      ${auf ? '' : '<div class="karte hinweis" style="margin-top:12px">Die Bar ist gerade zu. Sobald sie öffnet, siehst du es auf der Startseite und kannst hier bestellen.</div>'}
      ${kats.map((k) => `<div class="mono" style="margin-top:18px;color:${/Signature/.test(k) ? '#B9A6FF' : 'var(--leise)'}">${esc(k.toUpperCase())}</div><div class="karte" style="margin-top:6px;padding:2px 14px">${artikel().filter((a) => a.kategorie === k).map(zeile).join('')}</div>`).join('')}
      ${auf ? `<div class="karte" style="margin-top:16px;border-color:rgba(77,163,255,.4);position:sticky;bottom:96px;background:rgba(10,14,24,.92);backdrop-filter:blur(14px)">
        <div class="mono">DEINE BESTELLUNG</div>
        ${korb.length ? korb.map((p) => `<div class="zeile pruef" style="margin-top:4px"><span>${p.n}× ${esc(p.a.name)}</span><span>${eur(p.a.preis * p.n)}</span></div>`).join('') + `
        <div class="zeile" style="border-top:1px solid var(--rand);margin-top:6px;padding-top:6px"><b>Summe</b><b style="color:var(--gelb)">${eur(summe)}</b></div>
        <div class="chips" style="margin-top:10px">${[['deckel', 'Auf meinen Deckel'], ['sofort', 'Sofort zahlen (bar/Karte)']].map(([id, l]) => `<button data-bar-zahlart="${id}" class="${B.zahlart === id ? 'aktiv' : ''}">${l}</button>`).join('')}</div>
        <div class="hinweis" style="margin-top:6px">${B.zahlart === 'deckel' ? 'Kommt auf deinen Zettel. Abrechnung zum Monatsende per Rechnung von LiquidClouds.' : 'Du zahlst direkt an der Bar, wenn wir bringen.'}</div>
        <input data-bar-notiz value="${esc(B.notiz)}" placeholder="Wunsch, z. B. ohne Eis, Studio 1" style="width:100%;margin-top:8px">
        <button class="primaer" data-bar-bestellen style="width:100%;margin-top:10px;min-height:50px">Bestellen · ${eur(summe)}</button>` : '<div class="hinweis" style="margin-top:4px">Noch nichts ausgewählt.</div>'}
        <div id="bar-msg" class="hinweis" aria-live="polite" style="margin-top:6px">${esc(B.meldung)}</div></div>` : ''}
      <div class="mono" style="margin-top:18px">MEIN DECKEL</div>
      <div class="karte" style="margin-top:6px"><div class="zeile"><span>Offen (Monatsrechnung LiquidClouds)</span><b style="color:var(--gelb)">${eur(dSumme)}</b></div></div>
      ${meine.length ? `<div class="mono" style="margin-top:14px">LETZTE BESTELLUNGEN</div><div class="liste" style="margin-top:6px">${meine.map((b) => `<div class="karte zeile" style="padding:10px 12px;align-items:flex-start"><span style="flex:1;min-width:0"><b style="font-size:13px">${esc(posText(b))}</b><br><span class="hinweis">${zeit(b.am)} · ${b.zahlart === 'deckel' ? 'Deckel' : 'sofort'}${b.bezahlt ? ' · bezahlt' : ''}</span></span><span style="text-align:right"><b>${eur(b.summe)}</b><br><span class="hinweis" style="color:${STATUS[b.status][1]}">${STATUS[b.status][0]}</span>${b.status === 'offen' ? `<br><button data-bar-storno="${b.id}" style="min-height:30px;font-size:11px;margin-top:4px;padding:0 8px">Stornieren</button>` : ''}</span></div>`).join('')}</div>` : ''}
      <div class="hinweis" style="margin-top:12px">Getränke von LiquidClouds UG (haftungsbeschränkt). Alkohol nur ab 18.</div>`;
  }

  // ---------- Team ----------
  function teamKarte() {
    if (!B.daten || !B.daten.team) return '';
    const neu = (B.daten.bestellungen || []).filter((b) => b.status === 'offen').length;
    return `<div class="karte zeile" style="margin-top:12px;align-items:center;border-color:${offen() ? 'rgba(127,224,174,.55)' : 'rgba(255,255,255,.17)'}">
      <span><div class="mono" style="color:${offen() ? '#7FE0AE' : 'var(--leise)'}">${offen() ? '● LIQUIDCLOUDS BAR GEÖFFNET' : 'LIQUIDCLOUDS BAR GESCHLOSSEN'}</div><b>${neu ? neu + ' offene ' + (neu === 1 ? 'Bestellung' : 'Bestellungen') : 'Keine offenen Bestellungen'}</b></span>
      <span class="zeile" style="gap:6px"><button data-bar-tab style="min-height:40px">Bar</button><button data-bar-toggle class="${offen() ? '' : 'primaer'}" style="min-height:40px">${offen() ? 'Schließen' : 'Öffnen'}</button></span></div>`;
  }

  function team() {
    if (!B.daten) return '<div class="karte hinweis" style="margin-top:10px">LiquidClouds Bar noch nicht eingerichtet (Datenbank-Update 11 fehlt).</div>';
    const alle = B.daten.bestellungen || [];
    const offenL = alle.filter((b) => b.status === 'offen');
    const deckel = {}; deckelOffen().filter((b) => b.status === 'serviert').forEach((b) => { (deckel[b.kunde] = deckel[b.kunde] || { name: b.name, kn: b.kn, summe: 0, n: 0 }); deckel[b.kunde].summe += +b.summe; deckel[b.kunde].n++; });
    const sofortOffen = alle.filter((b) => b.zahlart === 'sofort' && b.status === 'serviert' && !b.bezahlt);
    const karte = (b, knoepfe) => `<div class="karte" style="padding:10px 12px"><div class="zeile"><b>${esc(b.name || 'Kunde')} <span class="hinweis">${esc(b.kn || '')}</span></b><b>${eur(b.summe)}</b></div>
      <div style="margin-top:2px">${esc(posText(b))}</div><div class="hinweis">${zeit(b.am)} · ${b.zahlart === 'deckel' ? 'auf Deckel' : 'zahlt sofort'}${b.notiz ? ' · „' + esc(b.notiz) + '“' : ''}</div>
      <div class="chips" style="margin-top:8px">${knoepfe}</div></div>`;
    return `${teamKarte()}
      <div class="mono" style="margin-top:16px">OFFENE BESTELLUNGEN (${offenL.length})</div>
      <div class="liste" style="margin-top:6px">${offenL.map((b) => karte(b, `<button class="primaer" data-bar-serviert="${b.id}">Serviert</button>${b.zahlart === 'sofort' ? `<button data-bar-servbez="${b.id}">Serviert + bezahlt</button>` : ''}<button data-bar-tstorno="${b.id}">Storno</button>`)).join('') || '<div class="karte hinweis">Nichts offen.</div>'}</div>
      ${sofortOffen.length ? `<div class="mono" style="margin-top:16px">SOFORTZAHLUNG NOCH NICHT KASSIERT</div><div class="liste" style="margin-top:6px">${sofortOffen.map((b) => karte(b, `<button class="primaer" data-bar-bezahlt="${b.id}">Bezahlt</button>`)).join('')}</div>` : ''}
      <div class="mono" style="margin-top:16px">DECKEL (SERVIERT, NOCH NICHT ABGERECHNET)</div>
      <div class="liste" style="margin-top:6px">${Object.entries(deckel).map(([id, d]) => `<div class="karte zeile" style="padding:10px 12px"><span><b>${esc(d.name)}</b> <span class="hinweis">${esc(d.kn || '')} · ${d.n} ${d.n === 1 ? 'Bestellung' : 'Bestellungen'}</span></span><span class="zeile" style="gap:8px"><b>${eur(d.summe)}</b><button data-bar-abrechnen="${id}" style="min-height:36px">Abrechnen</button></span></div>`).join('') || '<div class="karte hinweis">Keine offenen Deckel.</div>'}</div>
      <div class="hinweis" style="margin-top:8px">Abrechnen: zuerst die LiquidClouds-Rechnung erstellen (RN_xxx_LC), dann hier die Nummer eintragen. Die Bestellungen gelten danach als bezahlt.</div>`;
  }

  function akte(kundeId) {
    if (!B.daten || !B.daten.team || !kundeId) return '';
    const an = (B.daten.ab18_kunden || []).includes(kundeId);
    const d = deckelOffen(kundeId).reduce((a, b) => a + +b.summe, 0);
    return `<div class="karte zeile" style="margin-top:12px;padding:10px 12px"><span><b>LiquidClouds Bar</b><br><span class="hinweis">Deckel offen ${eur(d)} · Alkohol ${an ? 'freigegeben (18+)' : 'gesperrt'}</span></span><button data-bar-ab18="${kundeId}" data-an="${an ? '0' : '1'}" style="min-height:40px">${an ? '18+ zurücknehmen' : 'Ausweis 18+ geprüft'}</button></div>`;
  }

  window.CS_BAR = { laden, startKarte, kunde, teamKarte, team, akte };

  // ---------- Aktionen ----------
  const neu = async () => { await laden(); C.render(); };
  window.addEventListener('input', (e) => { if (e.target.matches('[data-bar-notiz]')) B.notiz = e.target.value; }, true);
  window.addEventListener('click', async (e) => {
    const t = e.target.closest('[data-bar-tab],[data-bar-plus],[data-bar-minus],[data-bar-zahlart],[data-bar-bestellen],[data-bar-storno],[data-bar-toggle],[data-bar-serviert],[data-bar-servbez],[data-bar-tstorno],[data-bar-bezahlt],[data-bar-abrechnen],[data-bar-ab18]');
    if (!t) return;
    e.stopImmediatePropagation(); const d = t.dataset;
    try {
      if ('barTab' in d) { S.iTab = 'mehr'; S.mTab = 'bar'; S.akte = null; C.render(); window.scrollTo(0, 0); return; }
      if (d.barPlus) { B.korb[d.barPlus] = Math.min(20, (B.korb[d.barPlus] || 0) + 1); B.meldung = ''; return C.render(); }
      if (d.barMinus) { B.korb[d.barMinus] = Math.max(0, (B.korb[d.barMinus] || 0) - 1); return C.render(); }
      if (d.barZahlart) { B.zahlart = d.barZahlart; return C.render(); }
      if ('barBestellen' in d) {
        const pos = korbListe().map((p) => ({ id: p.a.id, menge: p.n })); if (!pos.length) return;
        t.disabled = true;
        await rpc('bar_bestellen', { p_positionen: pos, p_zahlart: B.zahlart, p_notiz: B.notiz || null });
        B.korb = {}; B.notiz = ''; B.meldung = 'Bestellung ist raus. Wir bringen sie dir.'; C.toast('Bestellung ist raus.'); return neu();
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
      if (d.barAb18) { await rpc('bar_ab18_setzen', { p_kunde: d.barAb18, p_an: d.an === '1' }); return neu(); }
    } catch (err) { t.disabled = false; B.meldung = fehler(err); C.toast(fehler(err)); C.render(); }
  }, true);
})();

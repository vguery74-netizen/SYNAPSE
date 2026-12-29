// Les mails de commande, de livraison ou de facture reçus ces derniers jours, lus dans Mail sans rien y changer.
// Seuls l'expéditeur, l'objet et la date sont lus pour trier ; le contenu n'est lu que pour les mails retenus, une seule fois.
(() => {
  const P = __PARAMS__, start = Date.now(), seen = new Set(P.seen), box = Application("Mail").inbox;
  const wanted = new RegExp(P.subjects, "i"), carriers = new RegExp(P.senders, "i");
  const recent = box.messages.whose({ dateReceived: { _greaterThan: new Date(start - P.days * 864e5) } });
  const read = () => [recent.id(), recent.messageId(), recent.subject(), recent.sender(), recent.dateReceived()];
  // Un mail peut arriver entre deux lectures : les colonnes ne correspondraient plus.
  const same = (c) => c.every((x) => x.length === c[0].length);
  let c = read();
  if (!same(c)) c = read();
  if (!same(c)) return JSON.stringify({ messages: [], seen: [], more: true });
  const plain = (s) => String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "");
  const rows = c[0].map((id, i) => ({ id, key: String(c[1][i] || ""), subject: String(c[2][i] || ""), from: String(c[3][i] || ""), date: Math.floor(new Date(c[4][i]).getTime() / 1000) }))
    .filter((r) => r.key && !seen.has(r.key)).sort((a, b) => b.date - a.date);
  const messages = [], passed = [];
  let more = false, failed = 0;
  // Deux façons de désigner un mail : selon la version de Mail, l'une peut être refusée.
  const pick = (r) => { try { const m = box.messages.byId(r.id); if (String(m.messageId()) === r.key) return m; } catch (e) {} return recent.whose({ messageId: r.key })[0]; };
  for (const r of rows) {
    if (!wanted.test(plain(r.subject)) && !carriers.test(r.from)) { passed.push([r.key, r.date]); continue; }
    if (messages.length >= P.limit || Date.now() - start > P.seconds * 1000) { more = true; continue; }
    try {
      const m = pick(r);
      const text = String(m.content() || "").slice(0, 20000);
      const files = P.files ? m.mailAttachments().map((a) => String(a.name() || "").slice(0, 200)) : [];
      const source = !P.files && m.messageSize() < 1500000 ? String(m.source() || "").slice(0, 600000) : "";
      messages.push({ key: r.key.slice(0, 400), subject: r.subject.slice(0, 300), from: r.from.slice(0, 300), date: r.date, text, source, files });
    } catch (e) { failed++; /* un mail illisible est retenté la fois suivante */ }
  }
  return JSON.stringify({ messages, seen: passed, more, failed });
})()

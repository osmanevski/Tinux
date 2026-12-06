// Tinux tarayıcısı: sayfada çalışan JavaScript.
//
// İki parça:
// - `sayfaKancasi`: sayfanın kendi dünyasında, belge başında; console/hata/ağ sayacını Tinux'a
//   iletir. Sayfa bunu bozabilir (bilinen; yalnız tanı amaçlı).
// - `kutuphane`: Tinux'un ayrı içerik dünyasında ("tinux"); snapshot, ref'ler, tıklama, yazma.
//   Sayfanın betikleri bu dünyanın değişkenlerini göremez/değiştiremez; DOM ortaktır.
// Olaylar JS ile üretilir (isTrusted=false). Klavye odağı terminalden çalınmasın diye gerçek
// NSEvent gönderilmez; bunun sınırları TINUX.md'de.
// Kod Tinux'a özgüdür; agent-browser'dan (Apache-2.0) yalnız komut adları ve ref biçimi
// (`[ref=e1]`, `@e1`) örnek alındı, kod alınmadı.
import Foundation

enum TarayiciJS {
    static let sayfaKancasi = #"""
(function(){
  if (window.__tinuxKanca) return; window.__tinuxKanca = 1;
  var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.tinuxKonsol;
  function post(m){ try { h && h.postMessage(m); } catch(e){} }
  function fmt(a){
    try {
      if (typeof a === 'string') return a;
      if (a instanceof Error) return a.stack || String(a);
      if (a instanceof Node) return '<' + (a.nodeName||'').toLowerCase() + '>';
      var s = JSON.stringify(a); return s === undefined ? String(a) : s;
    } catch(e){ return String(a); }
  }
  ['log','info','warn','error','debug'].forEach(function(l){
    var o = console[l];
    console[l] = function(){
      var a = Array.prototype.slice.call(arguments);
      post({t:'konsol', l:l, m:a.map(fmt).join(' ').slice(0, 4000)});
      return o.apply(this, arguments);
    };
  });
  addEventListener('error', function(e){
    var t = e.target;
    if (t && t !== window && (t.src || t.href)) { post({t:'hata', m:'Resource failed to load: ' + (t.src || t.href)}); return; }
    post({t:'hata', m:(e.message || 'Hata') + (e.filename ? ' (' + e.filename + ':' + e.lineno + ')' : '')});
  }, true);
  addEventListener('unhandledrejection', function(e){ post({t:'hata', m:'Unhandled rejection: ' + fmt(e.reason)}); });
  var n = 0; function ch(d){ n = Math.max(0, n + d); post({t:'ag', n:n}); }
  var of = window.fetch;
  if (of) window.fetch = function(){ ch(1); var p = of.apply(this, arguments); p.then(function(){ch(-1)}, function(){ch(-1)}); return p; };
  var os = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function(){ ch(1); this.addEventListener('loadend', function(){ch(-1)}, {once:true}); return os.apply(this, arguments); };
})();
"""#

    /// `callAsyncJavaScript` gövdesi: kütüphaneyi (yoksa) kurar ve `komut(ad, a)`yı çağırır.
    static func cagri() -> String {
        kutuphane + "\nreturn await globalThis.__tinux.calistir(ad, a);"
    }

    static let kutuphane = #"""
if (!globalThis.__tinux) globalThis.__tinux = (function(){
  var refs = new Map(), sira = 0;
  var ETKILESIMLI = new Set(['link','button','textbox','searchbox','checkbox','radio','combobox','listbox','option',
    'slider','spinbutton','switch','tab','menuitem','menuitemcheckbox','menuitemradio','treeitem']);
  var YAPRAK = new Set(['link','button','textbox','searchbox','checkbox','radio','combobox','option','slider',
    'spinbutton','switch','tab','menuitem','menuitemcheckbox','menuitemradio','heading','img','treeitem']);
  var ICERIKTEN = new Set(['button','link','heading','tab','menuitem','menuitemcheckbox','menuitemradio','option',
    'switch','checkbox','radio','treeitem','cell','columnheader','rowheader','tooltip','generic']);
  var ATLA = new Set(['SCRIPT','STYLE','NOSCRIPT','TEMPLATE','HEAD','META','LINK','BR','WBR']);

  function H(m){ var e = new Error(m); e.tinux = true; return e; }
  function bosluk(s){ return (s || '').replace(/\s+/g, ' ').trim(); }
  function kisalt(s, n){ s = bosluk(s); return s.length > n ? s.slice(0, n - 1) + '…' : s; }
  function metin(el){ return bosluk(el.innerText !== undefined ? el.innerText : el.textContent); }

  function stil(el){ try { return getComputedStyle(el); } catch(e){ return null; } }
  function gorunur(el){
    if (!el || !el.isConnected) return false;
    var s = stil(el); if (!s) return false;
    if (s.display === 'none' || s.visibility === 'hidden' || s.visibility === 'collapse') return false;
    if (el.checkVisibility && !el.checkVisibility({opacityProperty: false, visibilityProperty: true})) return false;
    var r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }

  function rol(el){
    var r = el.getAttribute('role');
    if (r) { r = r.trim().split(/\s+/)[0]; if (r && r !== 'presentation' && r !== 'none') return r; return null; }
    var t = el.tagName.toLowerCase();
    switch (t) {
      case 'a': case 'area': return el.hasAttribute('href') ? 'link' : null;
      case 'button': case 'summary': return 'button';
      case 'select': return (el.multiple || el.size > 1) ? 'listbox' : 'combobox';
      case 'option': return 'option';
      case 'textarea': return 'textbox';
      case 'input': {
        var ty = (el.getAttribute('type') || 'text').toLowerCase();
        if (ty === 'hidden') return null;
        if (ty === 'button' || ty === 'submit' || ty === 'reset' || ty === 'image' || ty === 'file') return 'button';
        if (ty === 'checkbox') return el.getAttribute('switch') !== null ? 'switch' : 'checkbox';
        if (ty === 'radio') return 'radio';
        if (ty === 'range') return 'slider';
        if (ty === 'number') return 'spinbutton';
        if (ty === 'search') return 'searchbox';
        return 'textbox';
      }
      case 'h1': case 'h2': case 'h3': case 'h4': case 'h5': case 'h6': return 'heading';
      case 'img': return el.getAttribute('alt') === '' ? null : 'img';
      case 'svg': return (el.getAttribute('aria-label') || el.querySelector(':scope > title')) ? 'img' : null;
      case 'nav': return 'navigation';
      case 'main': return 'main';
      case 'header': return el.closest('article,aside,main,nav,section') ? null : 'banner';
      case 'footer': return el.closest('article,aside,main,nav,section') ? null : 'contentinfo';
      case 'aside': return 'complementary';
      case 'form': return 'form';
      case 'dialog': return 'dialog';
      case 'ul': case 'ol': case 'menu': return 'list';
      case 'li': return 'listitem';
      case 'table': return 'table';
      case 'tr': return 'row';
      case 'th': return 'columnheader';
      case 'td': return 'cell';
      case 'p': return 'paragraph';
      case 'iframe': return 'iframe';
      case 'section': return (el.hasAttribute('aria-label') || el.hasAttribute('aria-labelledby')) ? 'region' : null;
      case 'article': return 'article';
    }
    if (el.isContentEditable && el.hasAttribute('contenteditable')) return 'textbox';
    if (el.hasAttribute('onclick') || (el.hasAttribute('tabindex') && el.tabIndex >= 0)) return 'generic';
    return null;
  }

  function ad(el, r){
    var al = el.getAttribute('aria-label'); if (al && al.trim()) return bosluk(al);
    var lb = el.getAttribute('aria-labelledby');
    if (lb) {
      var s = lb.split(/\s+/).map(function(i){ return document.getElementById(i); }).filter(Boolean)
        .map(metin).join(' ').trim();
      if (s) return s;
    }
    var t = el.tagName.toLowerCase();
    if (t === 'input' || t === 'textarea' || t === 'select') {
      if (el.labels && el.labels.length) {
        var l = Array.prototype.map.call(el.labels, metin).join(' ').trim(); if (l) return l;
      }
      if (t === 'input' && /^(button|submit|reset)$/.test(el.type)) return el.value || (el.type === 'submit' ? 'Submit' : el.type === 'reset' ? 'Reset' : '');
      if (t === 'input' && el.type === 'image') return el.alt || '';
      return el.getAttribute('placeholder') || el.getAttribute('title') || '';
    }
    if (t === 'img' || t === 'area') return el.getAttribute('alt') || el.getAttribute('title') || '';
    if (t === 'svg') { var ti = el.querySelector(':scope > title'); return ti ? metin(ti) : ''; }
    if (ICERIKTEN.has(r)) { var m = metin(el); if (m) return m; }
    if (t === 'iframe') return el.getAttribute('title') || el.getAttribute('name') || '';
    return el.getAttribute('title') || '';
  }

  function ozellikler(el, r){
    var p = [];
    if (r === 'heading') { var lv = el.getAttribute('aria-level') || (/^H(\d)$/.exec(el.tagName) || [])[1]; if (lv) p.push('level=' + lv); }
    if (r === 'checkbox' || r === 'radio' || r === 'switch' || r === 'menuitemcheckbox' || r === 'menuitemradio') {
      var c = el.getAttribute('aria-checked'); var ch = (el.checked !== undefined) ? el.checked : c === 'true';
      if (c === 'mixed' || el.indeterminate) p.push('checked=mixed'); else if (ch) p.push('checked');
    }
    if (el.disabled || el.getAttribute('aria-disabled') === 'true') p.push('disabled');
    var ex = el.getAttribute('aria-expanded'); if (ex) p.push('expanded=' + ex);
    if (el.getAttribute('aria-selected') === 'true' || (r === 'option' && el.selected)) p.push('selected');
    if (el.required || el.getAttribute('aria-required') === 'true') p.push('required');
    if (r === 'textbox' || r === 'searchbox' || r === 'spinbutton' || r === 'slider') {
      var v = el.isContentEditable ? metin(el) : el.value;
      if (el.type === 'password' && v) v = '•••';
      if (v) p.push('value=' + JSON.stringify(kisalt(v, 80)));
    }
    if (r === 'combobox' && el.tagName === 'SELECT') {
      var o = el.selectedOptions && el.selectedOptions[0]; if (o) p.push('value=' + JSON.stringify(kisalt(o.text, 60)));
    }
    if (r === 'link' && el.getAttribute('href')) {
      var h = el.getAttribute('href'); if (!/^javascript:/i.test(h)) p.push('url=' + kisalt(el.href, 100));
    }
    return p;
  }

  function cocuklar(el){
    if (el.shadowRoot) return Array.prototype.slice.call(el.shadowRoot.childNodes);
    if (el.tagName === 'SLOT') { var a = el.assignedNodes({flatten: true}); return a.length ? a : Array.prototype.slice.call(el.childNodes); }
    if (el.tagName === 'IFRAME') {
      try { var d = el.contentDocument; return d && d.body ? [d.body] : []; } catch(e){ return []; }
    }
    return Array.prototype.slice.call(el.childNodes);
  }

  function refVer(el){ sira += 1; var r = 'e' + sira; refs.set(r, el); return r; }

  // Ağaç: {rol, ad, ozellik, ref, cocuk[], metin}
  function agac(el, secenek, derinlik){
    var dugumler = [];
    var kids = cocuklar(el);
    for (var i = 0; i < kids.length; i++) {
      var n = kids[i];
      if (n.nodeType === 3) {
        if (!secenek.etkilesimli) { var tx = bosluk(n.textContent); if (tx) dugumler.push({metin: kisalt(tx, 300)}); }
        continue;
      }
      if (n.nodeType !== 1 || ATLA.has(n.tagName)) continue;
      if (n.getAttribute('aria-hidden') === 'true' || n.hidden) continue;
      var s = stil(n);
      if (s && s.display === 'contents') { dugumler = dugumler.concat(agac(n, secenek, derinlik)); continue; }
      if (!gorunur(n) && n.tagName !== 'BODY') continue;
      var r = rol(n);
      var etk = r && (ETKILESIMLI.has(r) || r === 'generic');
      if (r && (!secenek.etkilesimli || etk) && !(r === 'generic' && !etk)) {
        var d = {rol: r, ad: kisalt(ad(n, r), 150), ozellik: ozellikler(n, r), cocuk: []};
        if (etk || YAPRAK.has(r) || d.ad) d.ref = refVer(n);
        if (!YAPRAK.has(r) && derinlik < secenek.derinlik) d.cocuk = agac(n, secenek, derinlik + 1);
        dugumler.push(d);
      } else {
        dugumler = dugumler.concat(agac(n, secenek, derinlik));
      }
    }
    return dugumler;
  }

  var YAPI = new Set(['list','listitem','row','cell','table','form','region','article','navigation','main','banner',
    'contentinfo','complementary','paragraph','generic','group','dialog','columnheader','rowheader']);
  function sadelestir(ds){
    var out = [];
    ds.forEach(function(d){
      if (d.metin !== undefined) { out.push(d); return; }
      d.cocuk = sadelestir(d.cocuk);
      var bos = !d.ad && !d.ref && YAPI.has(d.rol);
      if (bos && d.cocuk.length === 0) return;
      if (bos && d.cocuk.length === 1) { out.push(d.cocuk[0]); return; }
      out.push(d);
    });
    return out;
  }

  function yaz(ds, girinti, satirlar, duz){
    ds.forEach(function(d){
      var g = duz ? '' : '  '.repeat(girinti);
      if (d.metin !== undefined) { satirlar.push(g + '- text: ' + JSON.stringify(d.metin)); return; }
      var s = g + '- ' + d.rol + (d.ad ? ' ' + JSON.stringify(d.ad) : '');
      if (d.ref) s += ' [ref=' + d.ref + ']';
      d.ozellik.forEach(function(p){ s += ' [' + p + ']'; });
      if (!duz && d.cocuk.length) s += ':';
      satirlar.push(s);
      yaz(d.cocuk, girinti + 1, satirlar, duz);
    });
  }

  function snapshot(a){
    refs = new Map(); sira = 0;
    var kok = document.body || document.documentElement;
    if (a.secici) kok = bul(a.secici);
    var secenek = {etkilesimli: !!a.etkilesimli, derinlik: a.derinlik || 1000};
    var ds = agac(kok, secenek, 0);
    if (a.sikistir || secenek.etkilesimli) ds = sadelestir(ds);
    var satirlar = [];
    yaz(ds, 0, satirlar, false);
    return {metin: satirlar.join('\n'), refSayisi: sira};
  }

  // ----- seçici çözme -----
  function bul(sec){
    if (sec === undefined || sec === null || sec === '') throw H('selector required (@e1, CSS, text=…, xpath=…)');
    sec = String(sec);
    var m = /^@?(e\d+)$/.exec(sec) || /^ref=(e\d+)$/.exec(sec);
    if (m) {
      var el = refs.get(m[1]);
      if (!el) throw H(sec + ': bu ref yok — yeni bir snapshot al');
      if (!el.isConnected) throw H(sec + ': element is no longer on the page — take a new snapshot');
      return el;
    }
    var l = hepsi(sec);
    if (!l.length) throw H('element not found: ' + sec);
    return l[0];
  }
  function hepsi(sec){
    sec = String(sec);
    if (/^@?e\d+$/.test(sec) || /^ref=e\d+$/.test(sec)) { try { return [bul(sec)]; } catch(e){ return []; } }
    if (sec.indexOf('text=') === 0) return metinle(sec.slice(5), false);
    if (sec.indexOf('xpath=') === 0 || sec.indexOf('//') === 0) {
      var x = sec.indexOf('xpath=') === 0 ? sec.slice(6) : sec, out = [];
      var it = document.evaluate(x, document, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null);
      for (var i = 0; i < it.snapshotLength; i++) out.push(it.snapshotItem(i));
      return out;
    }
    try { return Array.prototype.slice.call(document.querySelectorAll(sec)); }
    catch(e){ throw H('invalid selector: ' + sec); }
  }
  // Metni içeren en içteki görünür öğeler.
  function metinle(t, tam){
    t = bosluk(t); var tl = t.toLowerCase(), out = [];
    var w = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_ELEMENT);
    var n;
    while ((n = w.nextNode())) {
      if (ATLA.has(n.tagName)) continue;
      var m = metin(n);
      var ok = tam ? m === t : m.toLowerCase().indexOf(tl) >= 0;
      if (!ok || !gorunur(n)) continue;
      var icte = Array.prototype.some.call(n.children, function(c){
        var cm = metin(c); return tam ? cm === t : cm.toLowerCase().indexOf(tl) >= 0;
      });
      if (!icte) out.push(n);
    }
    return out;
  }

  function tanim(el){
    var r = rol(el), a = r ? ad(el, r) : '';
    if (r) return r + (a ? ' "' + kisalt(a, 40) + '"' : '');
    return '<' + el.tagName.toLowerCase() + (el.id ? '#' + el.id : '') + '>';
  }

  function hazirla(el){
    if (el.scrollIntoView) el.scrollIntoView({block: 'center', inline: 'center', behavior: 'instant'});
    if (!gorunur(el)) throw H(tanim(el) + ' is not visible');
    if (el.disabled || el.getAttribute('aria-disabled') === 'true') throw H(tanim(el) + ' is disabled');
  }

  function merkez(el){
    var r = el.getBoundingClientRect();
    return {x: r.left + r.width / 2, y: r.top + r.height / 2};
  }

  function fare(hedef, tip, p, ek){
    var o = {bubbles: true, cancelable: true, composed: true, clientX: p.x, clientY: p.y, view: hedef.ownerDocument.defaultView,
      button: 0, buttons: 0, detail: 1, pointerId: 1, pointerType: 'mouse', isPrimary: true};
    for (var k in (ek || {})) o[k] = ek[k];
    var C = tip.indexOf('pointer') === 0 ? PointerEvent : MouseEvent;
    return hedef.dispatchEvent(new C(tip, o));
  }

  function noktadaki(el){
    var p = merkez(el);
    if (el.ownerDocument !== document) return {hedef: el, p: p};
    var ust = document.elementFromPoint(p.x, p.y);
    while (ust && ust.shadowRoot) { var ic = ust.shadowRoot.elementFromPoint(p.x, p.y); if (!ic || ic === ust) break; ust = ic; }
    if (!ust || ust === el || el.contains(ust)) return {hedef: ust || el, p: p};
    if (ust.contains && ust.contains(el)) return {hedef: el, p: p};
    if (ust.tagName === 'LABEL' && ust.control === el) return {hedef: ust, p: p};
    throw H(tanim(el) + ' is covered by another element: ' + tanim(ust) + ' (close it first, then take a new snapshot)');
  }

  function odaklanir(el){
    return el.tabIndex >= 0 || /^(INPUT|SELECT|TEXTAREA|BUTTON|A)$/.test(el.tagName) || el.isContentEditable;
  }

  function tikla(el, cift){
    var ad0 = tanim(el);
    hazirla(el);
    var n = noktadaki(el), h = n.hedef, p = n.p;
    fare(h, 'pointerover', p); fare(h, 'mouseover', p);
    fare(h, 'pointermove', p); fare(h, 'mousemove', p);
    var adet = cift ? 2 : 1;
    for (var i = 1; i <= adet; i++) {
      fare(h, 'pointerdown', p, {buttons: 1, detail: i});
      var md = fare(h, 'mousedown', p, {buttons: 1, detail: i});
      if (i === 1 && md && odaklanir(el)) el.focus({preventScroll: true});
      fare(h, 'pointerup', p, {detail: i});
      fare(h, 'mouseup', p, {detail: i});
      fare(h, 'click', p, {detail: i});
    }
    if (cift) fare(h, 'dblclick', p, {detail: 2});
    return (cift ? 'double-clicked: ' : 'clicked: ') + ad0;
  }

  function uzerine(el){
    hazirla(el);
    var p = merkez(el);
    ['pointerover','pointerenter','mouseover','mouseenter','pointermove','mousemove'].forEach(function(t){
      fare(el, t, p, (t.indexOf('enter') > 0) ? {bubbles: false} : {});
    });
    return 'hovered: ' + tanim(el);
  }

  function degerAyarla(el, v){
    var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : el.tagName === 'SELECT' ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
    var d = Object.getOwnPropertyDescriptor(proto, 'value');
    if (d && d.set) d.set.call(el, v); else el.value = v;
  }
  function girdi(el, veri, tur){
    el.dispatchEvent(new InputEvent('input', {bubbles: true, composed: true, data: veri, inputType: tur || 'insertText'}));
  }

  function metinEkle(el, t){
    // Önce tarayıcının kendi düzenleme yolu (beforeinput/input olayları, geri alma); olmazsa değer.
    var once = el.isContentEditable ? metin(el) : el.value;
    var ok = false;
    try { ok = document.execCommand('insertText', false, t); } catch(e){}
    var simdi = el.isContentEditable ? metin(el) : el.value;
    if (!ok || simdi === once) {
      if (el.isContentEditable) { el.textContent = (el.textContent || '') + t; girdi(el, t); }
      else { degerAyarla(el, (el.value || '') + t); girdi(el, t); }
    }
  }

  function doldur(el, t, temizle){
    hazirla(el);
    if (el.tagName === 'SELECT') throw H('use `select` for a drop-down');
    var yazilir = el.isContentEditable || el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && !/^(checkbox|radio|button|submit|reset|file|image|range|color)$/.test(el.type));
    if (!yazilir) throw H(tanim(el) + ' is not an editable field');
    var zatenOdakta = aktif() === el;
    el.focus({preventScroll: true});
    if (temizle) {
      if (el.isContentEditable) {
        var r = document.createRange(); r.selectNodeContents(el);
        var s = getSelection(); s.removeAllRanges(); s.addRange(r);
        if (!t) { try { document.execCommand('delete'); } catch(e){ el.textContent = ''; } girdi(el, null, 'deleteContent'); }
      } else {
        try { el.select(); } catch(e){}
        if (!t || el.value) { degerAyarla(el, ''); girdi(el, null, 'deleteContent'); }
      }
    } else if (!el.isContentEditable && !zatenOdakta) {
      // Odakta değilse imleç sona; odaktaysa var olan seçim/imleç korunur (press Control+a + type gibi).
      try { var L = (el.value || '').length; el.setSelectionRange(L, L); } catch(e){}
    }
    return el;
  }

  function fill(el, t){
    doldur(el, t, true);
    if (t) metinEkle(el, t);
    var son = el.isContentEditable ? metin(el) : el.value;
    if (!el.isContentEditable && son !== t) { degerAyarla(el, t); girdi(el, t); }
    el.dispatchEvent(new Event('change', {bubbles: true}));
    return 'dolduruldu: ' + tanim(el);
  }

  function tus(h, tip, k){
    return h.dispatchEvent(new KeyboardEvent(tip, {key: k.key, code: k.code, keyCode: k.keyCode, which: k.keyCode,
      bubbles: true, cancelable: true, composed: true, ctrlKey: k.ctrl, shiftKey: k.shift, altKey: k.alt, metaKey: k.meta}));
  }

  var ADLAR = {enter: 'Enter', return: 'Enter', tab: 'Tab', escape: 'Escape', esc: 'Escape', backspace: 'Backspace',
    delete: 'Delete', space: ' ', arrowup: 'ArrowUp', arrowdown: 'ArrowDown', arrowleft: 'ArrowLeft', arrowright: 'ArrowRight',
    up: 'ArrowUp', down: 'ArrowDown', left: 'ArrowLeft', right: 'ArrowRight', home: 'Home', end: 'End',
    pageup: 'PageUp', pagedown: 'PageDown'};
  var KODLAR = {Enter: 13, Tab: 9, Escape: 27, Backspace: 8, Delete: 46, ' ': 32, ArrowUp: 38, ArrowDown: 40,
    ArrowLeft: 37, ArrowRight: 39, Home: 36, End: 35, PageUp: 33, PageDown: 34};

  function tusCoz(s){
    var parca = String(s).split('+'), k = {ctrl: false, shift: false, alt: false, meta: false};
    var son = parca.pop(); if (son === '' && parca.length) { parca.pop(); son = '+'; }
    parca.forEach(function(p){
      p = p.toLowerCase();
      if (p === 'control' || p === 'ctrl') k.ctrl = true;
      else if (p === 'shift') k.shift = true;
      else if (p === 'alt' || p === 'option') k.alt = true;
      else if (p === 'meta' || p === 'cmd' || p === 'command' || p === 'controlormeta') k.meta = true;
      else throw H('unknown modifier: ' + p);
    });
    var key = ADLAR[son.toLowerCase()] || son;
    if (key.length > 1 && !KODLAR[key]) throw H('unknown key: ' + son);
    if (key.length === 1 && k.shift) key = key.toUpperCase();
    k.key = key;
    k.keyCode = KODLAR[key] || key.toUpperCase().charCodeAt(0);
    k.code = key.length === 1 ? (/[a-z]/i.test(key) ? 'Key' + key.toUpperCase() : /\d/.test(key) ? 'Digit' + key : '') : (key === ' ' ? 'Space' : key);
    return k;
  }

  function aktif(){
    var a = document.activeElement;
    while (a && a.shadowRoot && a.shadowRoot.activeElement) a = a.shadowRoot.activeElement;
    try { while (a && a.tagName === 'IFRAME' && a.contentDocument && a.contentDocument.activeElement) a = a.contentDocument.activeElement; } catch(e){}
    return a || document.body;
  }

  function yazilabilir(el){
    return el && (el.isContentEditable || el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && !/^(checkbox|radio|button|submit|reset|file|image|range|color)$/.test(el.type)));
  }

  function odaklanabilirler(){
    return Array.prototype.filter.call(document.querySelectorAll('a[href],button,input,select,textarea,summary,[tabindex],[contenteditable=""],[contenteditable="true"]'),
      function(e){ return e.tabIndex >= 0 && !e.disabled && gorunur(e); });
  }

  // Tuşun varsayılan davranışı (olaylar sentetik olduğu için tarayıcı kendisi yapmaz).
  function varsayilan(h, k){
    var t = h.tagName;
    if (k.key === 'Enter') {
      if (t === 'INPUT' && h.form && yazilabilir(h)) { if (h.form.requestSubmit) h.form.requestSubmit(); else h.form.submit(); return; }
      if (t === 'TEXTAREA' || h.isContentEditable) { metinEkle(h, '\n'); return; }
      if (t === 'A' || t === 'BUTTON' || t === 'SUMMARY' || h.getAttribute('role') === 'button' || h.getAttribute('role') === 'link') { h.click(); return; }
      return;
    }
    if (k.key === ' ' && !yazilabilir(h)) {
      if (t === 'BUTTON' || t === 'SUMMARY' || (t === 'INPUT' && /^(checkbox|radio|button|submit|reset)$/.test(h.type)) || h.getAttribute('role') === 'button' || h.getAttribute('role') === 'checkbox') { h.click(); return; }
      scrollBy(0, innerHeight * 0.8); return;
    }
    if (k.key === 'Tab') {
      var l = odaklanabilirler(); if (!l.length) return;
      var i = l.indexOf(h), j = k.shift ? (i <= 0 ? l.length - 1 : i - 1) : (i + 1) % l.length;
      l[j].focus(); return;
    }
    if ((k.ctrl || k.meta) && k.key.toLowerCase() === 'a') {
      if (yazilabilir(h) && h.select) h.select(); else document.execCommand('selectAll'); return;
    }
    if (yazilabilir(h)) {
      if (k.key === 'Backspace') { if (!document.execCommand('delete')) { degerAyarla(h, (h.value || '').slice(0, -1)); girdi(h, null, 'deleteContentBackward'); } return; }
      if (k.key === 'Delete') { document.execCommand('forwardDelete'); return; }
      if ((k.key === 'ArrowLeft' || k.key === 'ArrowRight' || k.key === 'Home' || k.key === 'End') && h.setSelectionRange) {
        try { var p = h.selectionStart, L = (h.value || '').length;
          p = k.key === 'Home' ? 0 : k.key === 'End' ? L : Math.max(0, Math.min(L, p + (k.key === 'ArrowLeft' ? -1 : 1)));
          h.setSelectionRange(p, p); } catch(e){}
        return;
      }
      if (k.key.length === 1 && !k.ctrl && !k.meta) { metinEkle(h, k.key); return; }
      return;
    }
    if (t === 'SELECT' && (k.key === 'ArrowDown' || k.key === 'ArrowUp')) {
      h.selectedIndex = Math.max(0, Math.min(h.options.length - 1, h.selectedIndex + (k.key === 'ArrowDown' ? 1 : -1)));
      h.dispatchEvent(new Event('input', {bubbles: true})); h.dispatchEvent(new Event('change', {bubbles: true})); return;
    }
    var dy = {ArrowDown: 40, ArrowUp: -40, PageDown: innerHeight * 0.8, PageUp: -innerHeight * 0.8}[k.key];
    if (dy) scrollBy(0, dy);
    if (k.key === 'Home') scrollTo(0, 0);
    if (k.key === 'End') scrollTo(0, document.documentElement.scrollHeight);
  }

  function bas(k, h){
    h = h || aktif();
    var asagi = tus(h, 'keydown', k);
    if (asagi && k.key.length === 1 && !k.ctrl && !k.meta) tus(h, 'keypress', k);
    if (asagi) varsayilan(h, k);
    tus(h, 'keyup', k);
  }

  function press(a){
    var k = tusCoz(a.tus);
    var h = a.secici ? bul(a.secici) : aktif();
    if (a.secici && h.focus) h.focus({preventScroll: true});
    bas(k, h);
    return 'pressed: ' + a.tus + ' → ' + tanim(h);
  }

  function type(el, t){
    doldur(el, '', false);
    for (var i = 0; i < t.length; i++) {
      var c = t[i];
      if (c === '\n') { bas(tusCoz('Enter'), el); continue; }
      var k = {key: c, code: '', keyCode: c.toUpperCase().charCodeAt(0), ctrl: false, shift: c !== c.toLowerCase(), alt: false, meta: false};
      if (tus(el, 'keydown', k)) { tus(el, 'keypress', k); metinEkle(el, c); }
      tus(el, 'keyup', k);
    }
    el.dispatchEvent(new Event('change', {bubbles: true}));
    return 'typed: ' + tanim(el);
  }

  function sec(el, degerler, by){
    if (el.tagName !== 'SELECT') throw H(tanim(el) + ' is not a <select>');
    var bulunan = [];
    Array.prototype.forEach.call(el.options, function(o){
      var eslesir = degerler.some(function(v){
        return (by !== 'label' && o.value === v) || (by !== 'value' && bosluk(o.text) === bosluk(v));
      });
      if (el.multiple) o.selected = eslesir;
      else if (eslesir && !bulunan.length) o.selected = true;
      if (eslesir) bulunan.push(o.value);
    });
    if (!bulunan.length) throw H('no such option: ' + degerler.join(', ') + ' (values: ' + Array.prototype.map.call(el.options, function(o){ return o.value; }).slice(0, 20).join(', ') + ')');
    el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true}));
    return 'selected: ' + bulunan.join(', ');
  }

  function isaretle(el, istenen){
    var su = el.checked !== undefined ? el.checked : el.getAttribute('aria-checked') === 'true';
    if (su === istenen) return (istenen ? 'already checked: ' : 'already unchecked: ') + tanim(el);
    tikla(el, false);
    var simdi = el.checked !== undefined ? el.checked : el.getAttribute('aria-checked') === 'true';
    if (simdi !== istenen) throw H(tanim(el) + ' did not change state');
    return (istenen ? 'checked: ' : 'unchecked: ') + tanim(el);
  }

  function kaydir(a){
    var px = a.px || 300, dx = 0, dy = 0;
    if (a.yon === 'down') dy = px; else if (a.yon === 'up') dy = -px; else if (a.yon === 'right') dx = px; else if (a.yon === 'left') dx = -px;
    else throw H('direction: up|down|left|right');
    if (a.secici) {
      var el = bul(a.secici), x0 = el.scrollLeft, y0 = el.scrollTop;
      el.scrollBy(dx, dy);
      return {dx: el.scrollLeft - x0, dy: el.scrollTop - y0};
    }
    var X = scrollX, Y = scrollY; scrollBy(dx, dy);
    return {dx: scrollX - X, dy: scrollY - Y};
  }

  function get(a){
    switch (a.ne) {
      case 'text': return a.secici ? metin(bul(a.secici)) : metin(document.body);
      case 'html': return a.secici ? bul(a.secici).innerHTML : document.documentElement.outerHTML;
      case 'value': { var e = bul(a.secici); return e.isContentEditable ? metin(e) : e.value; }
      case 'attr': { if (!a.ozellik) throw H('get attr <selector> <name>'); return bul(a.secici).getAttribute(a.ozellik); }
      case 'count': return hepsi(a.secici).length;
      case 'box': { var r = bul(a.secici).getBoundingClientRect(); return {x: Math.round(r.x), y: Math.round(r.y), width: Math.round(r.width), height: Math.round(r.height)}; }
      case 'styles': { var s = getComputedStyle(bul(a.secici)), o = {};
        ['display','visibility','opacity','color','background-color','font-size','font-weight','position','z-index','width','height'].forEach(function(k){ o[k] = s.getPropertyValue(k); });
        return o; }
    }
    throw H('get: title|url|text|html|value|attr|count|box|styles');
  }

  function is(a){
    var el = hepsi(a.secici)[0];
    switch (a.ne) {
      case 'visible': return !!el && gorunur(el);
      case 'hidden': return !el || !gorunur(el);
      case 'enabled': if (!el) throw H('element not found: ' + a.secici); return !(el.disabled || el.getAttribute('aria-disabled') === 'true');
      case 'disabled': if (!el) throw H('element not found: ' + a.secici); return !!(el.disabled || el.getAttribute('aria-disabled') === 'true');
      case 'checked': if (!el) throw H('element not found: ' + a.secici); return el.checked !== undefined ? !!el.checked : el.getAttribute('aria-checked') === 'true';
      case 'editable': return !!el && yazilabilir(el) && !el.readOnly && !el.disabled;
    }
    throw H('is: visible|hidden|enabled|disabled|checked|editable');
  }

  function find(a){
    var l, v = a.deger, tam = !!a.tam;
    function eslesir(s){ s = bosluk(s); return tam ? s === v : s.toLowerCase().indexOf(String(v).toLowerCase()) >= 0; }
    var tum = function(){ return Array.prototype.slice.call(document.querySelectorAll('*')); };
    switch (a.tur) {
      case 'role': l = tum().filter(function(e){ return rol(e) === v && gorunur(e) && (!a.ad || (function(){ var n = bosluk(ad(e, v)); return tam ? n === a.ad : n.toLowerCase().indexOf(a.ad.toLowerCase()) >= 0; })()); }); break;
      case 'text': l = metinle(v, tam); break;
      case 'label': l = tum().filter(function(e){ return /^(INPUT|SELECT|TEXTAREA)$/.test(e.tagName) && eslesir(ad(e, rol(e))); }); break;
      case 'placeholder': l = hepsi('[placeholder]').filter(function(e){ return eslesir(e.getAttribute('placeholder')); }); break;
      case 'alt': l = hepsi('[alt]').filter(function(e){ return eslesir(e.getAttribute('alt')); }); break;
      case 'title': l = hepsi('[title]').filter(function(e){ return eslesir(e.getAttribute('title')); }); break;
      case 'testid': l = hepsi('[data-testid]').filter(function(e){ return tam ? e.getAttribute('data-testid') === v : e.getAttribute('data-testid') === v; }); break;
      case 'first': l = hepsi(v).slice(0, 1); break;
      case 'last': l = hepsi(v).slice(-1); break;
      case 'nth': { var n = parseInt(a.n, 10); l = hepsi(v); l = l.slice(n < 0 ? l.length + n : n).slice(0, 1); break; }
      default: throw H('find: role|text|label|placeholder|alt|title|testid|first|last|nth');
    }
    if (!l.length) throw H('not found: ' + a.tur + ' ' + v + (a.ad ? ' --name ' + a.ad : ''));
    var el = l[0], ref = null;
    refs.forEach(function(e, k){ if (e === el) ref = k; });
    if (!ref) ref = refVer(el);
    return {ref: ref, tanim: tanim(el), adet: l.length};
  }

  // wait koşulları
  function kosul(a){
    if (a.tip === 'secici') {
      var el = hepsi(a.secici)[0], g = !!el && gorunur(el);
      switch (a.durum || 'visible') {
        case 'visible': return g;
        case 'hidden': return !g;
        case 'attached': return !!el;
        case 'detached': return !el;
      }
      throw H('--state: visible|hidden|attached|detached');
    }
    if (a.tip === 'metin') return (document.body ? document.body.innerText : '').indexOf(a.metin) >= 0;
    if (a.tip === 'hazir') return document.readyState;
    return false;
  }

  var komutlar = {
    snapshot: snapshot,
    click: function(a){ return tikla(bul(a.secici), false); },
    dblclick: function(a){ return tikla(bul(a.secici), true); },
    hover: function(a){ return uzerine(bul(a.secici)); },
    focus: function(a){ var e = bul(a.secici); hazirla(e); e.focus(); return 'focused: ' + tanim(e); },
    fill: function(a){ return fill(bul(a.secici), a.metin || ''); },
    type: function(a){ return type(a.secici ? bul(a.secici) : aktif(), a.metin || ''); },
    press: press,
    select: function(a){ return sec(bul(a.secici), a.degerler, a.by); },
    check: function(a){ return isaretle(bul(a.secici), true); },
    uncheck: function(a){ return isaretle(bul(a.secici), false); },
    scroll: kaydir,
    get: get,
    is: is,
    find: find,
    kosul: kosul,
    boyut: function(){ return {w: Math.max(document.documentElement.scrollWidth, innerWidth), h: Math.max(document.documentElement.scrollHeight, innerHeight), vw: innerWidth, vh: innerHeight}; }
  };

  return {
    calistir: async function(ad, a){
      try {
        var f = komutlar[ad]; if (!f) throw H('bilinmeyen komut: ' + ad);
        var r = f(a || {});
        if (r && typeof r.then === 'function') r = await r;
        return {ok: true, sonuc: r === undefined ? null : r};
      } catch (e) {
        return {ok: false, hata: e && e.tinux ? e.message : String(e && e.message || e)};
      }
    }
  };
})();
"""#
}

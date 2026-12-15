// Built from the same catalog as tifyplus.com.
const tifyCatalog = /*__TIFY_CATALOG__*/ [];
const tifyBridgeKey = '__TIFY_BRIDGE_KEY__';
const tifyStyles = /*__TIFY_STYLES__*/ '';
const tifyReact = Spicetify.React;
const h = tifyReact.createElement;
function TifyStudio() {
  const [catalog, setCatalog] = tifyReact.useState(tifyCatalog);
  const [query, setQuery] = tifyReact.useState('');
  const [filter, setFilter] = tifyReact.useState('all');
  const [favorites, setFavorites] = tifyReact.useState(() => {
    try { return JSON.parse(localStorage.getItem('tifyplus:favorites:v1') || '[]'); } catch { return []; }
  });
  const [selected, setSelected] = tifyReact.useState(null);
  const [variant, setVariant] = tifyReact.useState(0);
  const [message, setMessage] = tifyReact.useState('');
  const [busy, setBusy] = tifyReact.useState(false);
  const [appearance, setAppearance] = tifyReact.useState(() => {
    try { return localStorage.getItem('tifyplus:appearance:v1') || 'default'; } catch { return 'default'; }
  });
  const lang = (navigator.language || '').toLowerCase().startsWith('tr') ? 'tr' : 'en';
  const tr = lang === 'tr';
  const t = (a, b) => tr ? a : b;
  tifyReact.useEffect(() => {
    const style = document.createElement('style');
    style.textContent = tifyStyles;
    document.head.appendChild(style);
    return () => style.remove();
  }, []);
  tifyReact.useEffect(() => {
    let mounted = true;
    fetch('http://127.0.0.1:47831/cached-catalog', {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Tify-Key': tifyBridgeKey }, body: '{}'
    }).then(response => response.ok ? response.json() : null).then(data => {
      if (mounted && Array.isArray(data?.themes) && data.themes.length) setCatalog(data.themes);
    }).catch(() => {});
    return () => { mounted = false; };
  }, []);
  function favorite(id) {
    const next = favorites.includes(id) ? favorites.filter(x => x !== id) : [...favorites, id];
    setFavorites(next);
    try { localStorage.setItem('tifyplus:favorites:v1', JSON.stringify(next)); } catch {}
  }
  function palette(value) {
    try { localStorage.setItem('tifyplus:appearance:v1', value); } catch {}
    window.dispatchEvent(new Event('tifyplus-appearance'));
    setAppearance(value);
    setMessage(t('Görünüm güncellendi.', 'Appearance updated.'));
  }
  async function apply() {
    if (!selected || busy) return;
    setBusy(true);
    setMessage(t('Yerel bağlantı kontrol ediliyor…', 'Checking local connection…'));
    try {
      const response = await fetch('http://127.0.0.1:47831/apply', {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Tify-Key': tifyBridgeKey },
        body: JSON.stringify({ id: selected.id, variant })
      });
      if (!response.ok) throw new Error('bridge');
      try {
        localStorage.setItem('tifyplus:appearance:v1', 'default');
        window.dispatchEvent(new Event('tifyplus-appearance'));
      } catch {}
      setMessage(t('İşlem başlatıldı. Spotify yeniden açılacak.', 'Applying. Spotify will reopen.'));
    } catch {
      setMessage(t('Yerel bağlantı kurulamadı. Tify Plus Windows uygulamasında otomatik onarımı kontrol et.',
        'Local connection unavailable. Check automatic repair in Tify Plus for Windows.'));
    } finally { setBusy(false); }
  }
  async function refreshCatalog() {
    if (busy) return;
    setBusy(true);
    setMessage(t('Katalog yenileniyor…', 'Refreshing catalog…'));
    try {
      const response = await fetch('http://127.0.0.1:47831/catalog', {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Tify-Key': tifyBridgeKey }, body: '{}'
      });
      if (!response.ok) throw new Error('bridge');
      const data = await response.json();
      if (!Array.isArray(data.themes) || !data.themes.length) throw new Error('catalog');
      setCatalog(data.themes);
      setSelected(null);
      setMessage(t('Katalog güncel.', 'Catalog is up to date.'));
    } catch {
      setMessage(t('Katalog yenilenemedi. Windows bağlantısını kontrol et.', 'Could not refresh. Check the Windows connection.'));
    } finally { setBusy(false); }
  }
  const items = catalog.filter(x =>
    (filter === 'all' || (filter === 'favorites' ? favorites.includes(x.id) : x.group === filter)) &&
    (x.name + ' ' + x.author + ' ' + x.variants.map(v => v.scheme).join(' ')).toLowerCase().includes(query.toLowerCase()));
  return h('section', { className: 'tify-studio' },
    h('header', { className: 'tify-head' },
      h('div', { className: 'tify-mark' }, 'T'),
      h('div', null, h('h1', null, 'Tify Plus'), h('p', null, t('Tema Stüdyosu', 'Theme Studio'))),
      h('a', { href: 'https://tifyplus.com/themes/', target: '_blank', rel: 'noreferrer' }, t('Web sitesi ↗', 'Website ↗'))),
    h('div', { className: 'tify-palette' },
      h('strong', null, t('Hızlı görünüm', 'Quick appearance')),
      ...[['default', t('Spotify', 'Spotify')], ['violet', 'Violet'], ['ocean', 'Ocean'], ['rose', 'Rose']].map(([id, label]) =>
        h('button', { key: id, 'aria-pressed': appearance === id, onClick: () => palette(id) }, label))),
    h('div', { className: 'tify-tools' },
      h('input', { type: 'search', placeholder: t('Tema veya geliştirici ara', 'Search themes or creators'),
        value: query, onChange: e => setQuery(e.target.value), 'aria-label': t('Tema ara', 'Search themes') }),
      h('select', { value: filter, onChange: e => setFilter(e.target.value), 'aria-label': t('Filtre', 'Filter') },
        ...[['all', t('Tümü', 'All')], ['favorites', t('Favoriler', 'Favorites')], ['minimal', 'Minimal'],
          ['dark', t('Koyu', 'Dark')], ['colorful', t('Renkli', 'Colorful')]].map(([id, label]) =>
          h('option', { key: id, value: id }, label))),
      h('button', { disabled: busy, onClick: refreshCatalog }, t('Yenile', 'Refresh'))),
    message && h('p', { role: 'status', className: 'tify-status' }, message),
    selected && h('article', { className: 'tify-detail' },
      h('img', { src: selected.variants[variant].image, alt: selected.name }),
      h('div', null, h('h2', null, selected.name), h('p', null, selected.author),
        h('p', null, t('Tema uyumluluğu doğrulanmadı.', 'Theme compatibility unverified.')),
        h('select', { value: variant, onChange: e => setVariant(Number(e.target.value)) },
          ...selected.variants.map((v, i) => h('option', { key: v.scheme, value: i }, v.scheme))),
        h('div', { className: 'tify-actions' },
          h('button', { disabled: busy || selected.compatibility === 'outdated', onClick: apply }, t('Uygula ve yeniden aç', 'Apply and restart')),
          h('a', { href: selected.source, target: '_blank', rel: 'noreferrer' }, 'GitHub'),
          h('button', { onClick: () => setSelected(null) }, t('Kapat', 'Close'))))),
    h('div', { className: 'tify-grid' }, ...items.map(item =>
      h('article', { key: item.id, className: 'tify-card' },
        h('button', { className: 'tify-cover', onClick: () => { setSelected(item); setVariant(0); setMessage(''); } },
          h('img', { src: item.variants[0].image, alt: '' }), h('strong', null, item.name)),
        h('div', { className: 'tify-card-meta' }, h('span', null, item.author),
          h('button', { 'aria-label': t('Favori', 'Favorite'), 'aria-pressed': favorites.includes(item.id),
            onClick: () => favorite(item.id) }, favorites.includes(item.id) ? '★' : '☆'))))),
    !items.length && h('p', null, t('Tema bulunamadı.', 'No themes found.')));
}
function render() { return h(TifyStudio); }

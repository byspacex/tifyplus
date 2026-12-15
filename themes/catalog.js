import '@fortawesome/fontawesome-free/css/all.min.css';
import '@fontsource-variable/noto-sans/wght.css';
import './catalog.css';

const dictionary = {
  tr: {
    title: 'Tema Stüdyosu',
    playlist: 'Çalma Listesi Stüdyosu',
    intro: 'Spotify masaüstünü kişiselleştir. Gerçek ekran görüntülerini ve renkleri keşfet, seçtiğin temayı Windows uygulamasından uygula.',
    download: 'Windows için indir', requirements: 'ZIP · Windows 10/11 · Spotify’ın web sürümü',
    catalog: 'Tema kataloğu', search: 'Tema, renk veya geliştirici', category: 'Kategori',
    browse: 'Kataloğu aç', collection: 'Koleksiyon', community: 'Topluluk', marketplace: 'Marketplace',
    marketplaceTitle: 'Marketplace ile birlikte', marketplaceSource: 'Spicetify Marketplace',
    marketplaceText: 'Tify Plus teması Spotify’ın temel görünümü olarak kalır. Marketplace’ten bir tema seçtiğinde onun görünümü devreye girer. Marketplace temasını kaldırdığında Tify Plus görünümü geri gelir.',
    all: 'Tümü', minimal: 'Minimal', dark: 'Koyu', colorful: 'Renkli', favorites: 'Favoriler',
    footer: 'Tify Plus bağımsız bir açık kaynak projesidir.', close: 'Kapat', color: 'Renk seçeneği',
    source: 'GitHub kaynağı', preview: 'Ön izle', retry: 'Tekrar dene',
    unverified: 'Tema uyumluluğu doğrulanmadı', outdated: 'Güncel değil · Yalnızca ön izleme',
    loading: 'Katalog yükleniyor…', unavailable: 'Katalog yüklenemedi.',
    cached: 'Yerel kopya gösteriliyor', empty: 'Eşleşen tema bulunamadı.',
    count: count => count + ' tema', colors: count => count + ' renk',
    image: (theme, scheme) => theme + ' · ' + scheme + ' ekran görüntüsü'
  },
  en: {
    title: 'Theme Studio', playlist: 'Playlist Studio',
    intro: 'Make Spotify desktop yours. Browse real screenshots and color schemes, then apply your chosen theme in the Windows app.',
    download: 'Download for Windows', requirements: 'ZIP · Windows 10/11 · Spotify from the web',
    catalog: 'Theme catalog', search: 'Theme, color, or creator', category: 'Category',
    browse: 'Browse catalog', collection: 'Collection', community: 'Community', marketplace: 'Marketplace',
    marketplaceTitle: 'Works with Marketplace', marketplaceSource: 'Spicetify Marketplace',
    marketplaceText: 'Your Tify Plus theme is the base look in Spotify. A theme selected in Marketplace takes over while it is active. Removing it in Marketplace brings back your Tify Plus theme.',
    all: 'All', minimal: 'Minimal', dark: 'Dark', colorful: 'Colorful', favorites: 'Favorites',
    footer: 'Tify Plus is an independent open-source project.', close: 'Close', color: 'Color scheme',
    source: 'GitHub source', preview: 'Preview', retry: 'Try again',
    unverified: 'Theme compatibility unverified', outdated: 'Outdated · Preview only',
    loading: 'Loading themes…', unavailable: 'The catalog could not be loaded.',
    cached: 'Showing cached catalog', empty: 'No themes match your filters.',
    count: count => count === 1 ? '1 theme' : count + ' themes',
    colors: count => count === 1 ? '1 color' : count + ' colors',
    image: (theme, scheme) => theme + ' · ' + scheme + ' screenshot'
  }
};
const requested = new URLSearchParams(location.search).get('lang');
const language = requested === 'tr' || requested === 'en'
  ? requested : navigator.language.startsWith('tr') ? 'tr' : 'en';
const copy = dictionary[language];
const get = id => document.getElementById(id);
const studioAnchor = language === 'tr' ? '#landingHeroSection' : '#landingHeroSectionEn';
const alternate = language === 'tr' ? 'en' : 'tr';
const grid = get('theme-grid');
const preview = get('preview');
const favoritesKey = 'tify_theme_favorites';
const favoriteFilter = get('favorites');
const catalogUrl = '/theme-catalog/catalog.json';
let themes = [];
let favoriteIds = new Set();
let selected;
let featured;
let cached = false;
let favoritesStorage;

document.documentElement.lang = language;
document.title = copy.title + ' · Tify Plus';
for (const element of document.querySelectorAll('[data-copy]')) element.textContent = copy[element.dataset.copy];
get('home').href = '/?lang=' + language;
get('playlist').href = '/?lang=' + language + studioAnchor;
const languageLink = get('language');
languageLink.href = '?lang=' + alternate;
languageLink.lang = languageLink.hreflang = alternate;
languageLink.textContent = alternate === 'tr' ? 'Türkçe' : 'English';

try {
  favoritesStorage = localStorage.getItem('tify_storage_consent_v1') === 'necessary' ? sessionStorage : localStorage;
  const saved = JSON.parse(favoritesStorage.getItem(favoritesKey) || '[]');
  if (Array.isArray(saved)) favoriteIds = new Set(saved);
} catch { /* The favorite controls still work for this visit. */ }

function create(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text) node.textContent = text;
  return node;
}

function render() {
  const query = get('search').value.trim().toLowerCase();
  const group = get('category').value;
  const collection = get('collection').value;
  const favoritesOnly = favoriteFilter.getAttribute('aria-pressed') === 'true';
  const matches = themes.filter(theme =>
    (!group || theme.group === group) &&
    (!collection || (theme.collection || 'community') === collection) &&
    (!favoritesOnly || favoriteIds.has(theme.id)) &&
    [theme.name, theme.author, ...theme.variants.map(variant => variant.scheme)]
      .some(value => value.toLowerCase().includes(query))
  );
  grid.replaceChildren(...matches.map(renderCard));
  get('catalog-status').textContent = (matches.length ? copy.count(matches.length) : copy.empty) +
    (cached ? ' · ' + copy.cached : '');
}

function renderCard(theme) {
  const card = create('li', 'theme-card');
  const body = create('div', 'theme-card-body');
  const image = create('img');
  image.src = '/theme-catalog/' + theme.variants[0].image;
  image.alt = copy.image(theme.name, theme.variants[0].scheme);
  image.loading = 'lazy';
  const heading = create('div');
  heading.append(create('h3', '', theme.name), create('p', '', theme.author));
  const publisher = theme.collection === 'tifyplus' ? 'Tify Plus' : copy[theme.collection || 'community'];
  const details = create('p', 'theme-meta', publisher + ' · ' + copy.colors(theme.variants.length));
  const compatibility = create('p', 'theme-meta', copy[theme.compatibility]);
  const actions = create('div', 'theme-card-actions');
  const open = create('button', 'catalog-button', copy.preview);
  open.type = 'button';
  open.setAttribute('aria-label', copy.preview + ' · ' + theme.name);
  open.addEventListener('click', () => openPreview(theme));
  const favorite = create('button', 'catalog-button');
  favorite.type = 'button';
  favorite.setAttribute('aria-label', copy.favorites + ' · ' + theme.name);
  favorite.append(create('i', 'fa-regular fa-bookmark'));
  favorite.firstChild.setAttribute('aria-hidden', 'true');
  favorite.setAttribute('aria-pressed', String(favoriteIds.has(theme.id)));
  favorite.addEventListener('click', () => {
    if (favoriteIds.has(theme.id)) favoriteIds.delete(theme.id);
    else favoriteIds.add(theme.id);
    try { favoritesStorage?.setItem(favoritesKey, JSON.stringify([...favoriteIds])); } catch { /* This visit only. */ }
    favorite.setAttribute('aria-pressed', String(favoriteIds.has(theme.id)));
    if (favoriteFilter.getAttribute('aria-pressed') === 'true') {
      render();
      favoriteFilter.focus();
    }
  });
  actions.append(open, favorite);
  body.append(heading, details, compatibility, actions);
  card.append(image, body);
  return card;
}

function showVariant() {
  const variant = selected.variants[get('variant').selectedIndex];
  const image = get('preview-image');
  image.src = '/theme-catalog/' + variant.image;
  image.alt = copy.image(selected.name, variant.scheme);
}

function openPreview(theme) {
  selected = theme;
  get('preview-title').textContent = theme.name;
  get('preview-author').textContent = theme.author;
  get('preview-description').textContent = theme.description[language];
  const note = get('preview-note');
  note.textContent = theme.previewNote?.[language] || '';
  note.hidden = !note.textContent;
  get('preview-compatibility').textContent = copy[theme.compatibility];
  get('variant').replaceChildren(...theme.variants.map(variant => new Option(variant.scheme)));
  get('source').href = theme.source;
  showVariant();
  preview.showModal();
}

async function loadCatalog() {
  const retry = get('retry');
  const error = get('catalog-error');
  retry.hidden = error.hidden = true;
  grid.setAttribute('aria-busy', 'true');
  get('catalog-status').textContent = copy.loading;
  const cache = await globalThis.caches?.open('tify-theme-catalog-v1').catch(() => null);
  try {
    let response;
    try {
      response = await fetch(catalogUrl, { cache: 'no-cache', signal: AbortSignal.timeout(8000) });
      if (!response.ok) throw new Error('Catalog unavailable');
      cached = false;
    } catch (error) {
      response = await cache?.match(catalogUrl);
      if (!response) throw error;
      cached = true;
    }
    const body = await response.clone().json();
    if (body.schema !== 1 || !Array.isArray(body.themes)) throw new Error('Unsupported catalog');
    if (!cached) cache?.put(catalogUrl, response).catch(() => {});
    themes = body.themes;
    get('collection').querySelector('[value="tifyplus"]').hidden = !themes.some(theme => theme.collection === 'tifyplus');
    featured = themes.find(theme => theme.id === 'flow') || themes[0];
    if (featured) {
      get('featured-image').src = '/theme-catalog/' + featured.variants[0].image;
      get('featured-image').alt = copy.image(featured.name, featured.variants[0].scheme);
      get('featured-caption').textContent = featured.name + ' / ' + featured.variants[0].scheme;
      get('featured-preview').hidden = false;
    }
    render();
  } catch {
    error.textContent = copy.unavailable;
    get('catalog-status').textContent = '';
    retry.hidden = error.hidden = false;
  } finally {
    grid.setAttribute('aria-busy', 'false');
  }
}

get('variant').addEventListener('change', showVariant);
get('search').addEventListener('input', render);
get('category').addEventListener('change', render);
get('collection').addEventListener('change', render);
get('featured-preview').addEventListener('click', () => openPreview(featured));
favoriteFilter.addEventListener('click', () => {
  favoriteFilter.setAttribute('aria-pressed', favoriteFilter.getAttribute('aria-pressed') === 'true' ? 'false' : 'true');
  render();
});
get('retry').addEventListener('click', loadCatalog);
loadCatalog();

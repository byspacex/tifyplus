// This extension runs at Spotify startup, including before the Tify Plus page opens.
(() => {
  function addShortcut(attempt = 0) {
    if (!globalThis.Spicetify?.Topbar?.Button || !globalThis.Spicetify?.Platform?.History) {
      if (attempt < 100) setTimeout(() => addShortcut(attempt + 1), 250);
      return;
    }
    try {
      new Spicetify.Topbar.Button('Tify Plus', '<svg viewBox="0 0 24 24" width="20" height="20" xmlns="http://www.w3.org/2000/svg"><path fill="currentColor" d="M3 5h18v3h-7v12h-4V8H3z"/></svg>',
        () => Spicetify.Platform.History.push('/tifyplus'), false, true);
    } catch { /* The sidebar entry remains available if the top bar changes. */ }
  }
  addShortcut();
  const key = 'tifyplus:appearance:v1';
  const id = 'tifyplus-appearance';
  const palettes = {
    violet: ['#a78bfa', '#171328', '#26203b'],
    ocean: ['#38bdf8', '#101d2b', '#183348'],
    rose: ['#fb7185', '#281821', '#402535']
  };
  function refresh() {
    let selection;
    try { selection = localStorage.getItem(key); } catch { return; }
    let style = document.getElementById(id);
    if (!palettes[selection]) { if (style) style.remove(); return; }
    if (!style) {
      style = document.createElement('style');
      style.id = id;
      document.head.appendChild(style);
    }
    const [accent, base, raised] = palettes[selection];
    style.textContent = ':root{--spice-button:' + accent + ' !important;--spice-button-active:' + accent +
      ' !important;--spice-highlight:' + raised + ' !important;--spice-main:' + base +
      ' !important;--spice-sidebar:' + base + ' !important;--spice-player:' + raised + ' !important;}';
  }
  refresh();
  window.addEventListener('tifyplus-appearance', refresh);
  window.addEventListener('storage', refresh);
})();

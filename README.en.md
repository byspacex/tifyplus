# Tify Plus

[Türkçe tanıtım](README.md) · [Global site](https://tifyplus.com/?lang=en) · [Turkish site](https://tifyplus.com/?lang=tr)

> Rediscover your playlists. Find repeated tracks, see how your playlists connect, and manage your music library on your own terms.

**Live app:** [tifyplus.com/?lang=en](https://tifyplus.com/?lang=en)

[Playlist Studio](https://tifyplus.com/?lang=en#landingHeroSectionEn) · [Theme Studio](https://tifyplus.com/themes/?lang=en) · [Windows ZIP](https://tifyplus.com/downloads/TifyPlus-Desktop.zip)

![Tify Plus global introduction](public/brand/tify-plus-social-en-1200x630.png)

## What it does

Tify Plus is an independent, open-source workspace for your Spotify library. Connect your Spotify account to inspect playlists you own or collaborate on. Public playlists from other accounts open in an official Spotify preview, separate from your personal library.

- Compare shared and playlist-specific tracks across fully loaded, accessible playlists.
- Merge playlists into a new playlist, optionally removing repeats and spacing artists while keeping the opening tracks fixed.
- Remove repeated recordings into a new clean playlist, choosing whether to keep the first or last occurrence.
- Exclude a selected Spotify artist ID from one or more source playlists into separate new copies.
- Split a playlist into duration-based sets or space out artists in a new copy.
- Use the rule-based Smart Assistant to review a paginated preview and approve every Spotify write.
- Review operation history, retry confirmed failures, and undo only when the target playlist snapshot is unchanged.
- Play through Spotify's supported playback options.
- Preview a public playlist without signing in.
- Use privacy controls for local preferences and cached data.

Spotify OAuth 2.0 with PKCE handles account authorization. Tify Plus never receives your Spotify password. Full in-browser playback may require Spotify Premium.

## Get started

1. Open [the global introduction](https://tifyplus.com/?lang=en).
2. Choose **Continue with Spotify** and review the permissions on Spotify's official screen.
3. Open a playlist in your personal workspace to explore or organize it.

## Theme Studio for Windows

Extract the ZIP and double-click **TifyPlus.exe**. The desktop app supports Windows 10/11 and the installer version of Spotify from its website. Run Spotify once, then close it before applying a theme. The app checks Spicetify’s published Windows compatibility range and shows each theme’s compatibility separately.

Refresh the catalog to download updates published on the website. Updating an installed theme preserves its active color scheme. You can back up settings from the app and opt into automatic repair through Windows Task Scheduler. Automatic repair waits while Spotify is open. Restoring the original appearance pauses repair.

## Local development

`npm run build` builds the site and writes the Windows package to `dist/downloads/TifyPlus-Desktop.zip`. The shared catalog lives in `public/theme-catalog/`. Increase the catalog serial and update file hashes when publishing catalog changes. Run `scripts/test-desktop.ps1` in Windows PowerShell 5.1 after building to check the package on isolated files.

```bash
git clone https://github.com/byspacex/tifyplus.git
cd tifyplus
npm ci
npm run dev
```

The local URL is `http://127.0.0.1:5173/`. To run the existing checks:

```bash
npm run test:spotify-player
npm run test:library-rules
npm run test:operation-executor
npm run build
```

The public site and the application are built with Vite, vanilla JavaScript, and the Spotify Web API. The standalone preview images are generated with `python scripts/generate-social-preview.py tr` and `python scripts/generate-social-preview.py en` using Pillow.

## Privacy and independence

Spotify access tokens stay in the active tab's session storage. Preferences and caches are saved in the browser only with functional-storage consent. Tify Plus does not create a server-side user account or run advertising analytics. Spotify is a separate service with its own terms.

Tify Plus is not made, sponsored, or endorsed by Spotify. The source code is available under the [MIT License](LICENSE).

# Tify Plus

[English introduction](README.en.md) · [Türkçe site](https://tifyplus.com/?lang=tr) · [Global site](https://tifyplus.com/?lang=en)

[![Canlı site](https://img.shields.io/badge/Canlı-tifyplus.com-78b900?style=for-the-badge)](https://tifyplus.com/)
[![MIT Lisansı](https://img.shields.io/badge/Lisans-MIT-008e9a?style=for-the-badge)](LICENSE)
[![Spotify Web API](https://img.shields.io/badge/Spotify-Web_API-1DB954?style=for-the-badge&logo=spotify&logoColor=white)](https://developer.spotify.com/documentation/web-api)

> Spotify çalma listelerini keşfetmek, analiz etmek, eşleştirmek ve düzenlemek için tarayıcı tabanlı açık kaynak müzik stüdyosu.

**Canlı uygulama:** [https://tifyplus.com/](https://tifyplus.com/)

[Çalma Listesi Stüdyosu](https://tifyplus.com/?lang=tr#landingHeroSection) · [Tema Stüdyosu](https://tifyplus.com/themes/?lang=tr) · [Windows ZIP](https://tifyplus.com/downloads/TifyPlus-Desktop.zip)

![Tify Plus Türkçe tanıtım görseli](public/brand/tify-plus-social-tr-1200x630.png)

## Ne işe yarar?

Tify Plus, Spotify müzik arşivini tek bir kişisel çalışma alanında daha anlaşılır ve yönetilebilir hâle getirir. İlk ziyaret tanıtım sayfasını gösterir; Spotify ile girişten sonra yalnızca bağlanan hesabın kütüphanesiyle hazırlanan özel dashboard açılır.

### Öne çıkan özellikler

- Spotify OAuth 2.0 + PKCE ile güvenli hesap bağlantısı
- Çalma listesi ve parça koleksiyonu görünümü
- Kullanılabilir Spotify metaverisiyle tekrar ve liste ilişkisi inceleme araçları
- Toplu düzenleme ve Spotify'a aktarma akışları
- Spotify Web Playback SDK ile tarayıcı içi oynatma
- Cihaz, ses, ileri/geri sarma ve karışık çalma kontrolleri
- Mobil ve masaüstü uyumlu arayüz
- Düşük parlamalı açık tema ve koyu tema
- Sunucu tarafında Tify Plus kullanıcı hesabı oluşturmayan gizlilik odaklı yapı
- Giriş yapmadan herkese açık playlist için resmî Spotify önizlemesi

## Hızlı kullanım

1. [tifyplus.com](https://tifyplus.com/) adresini açın.
2. **Spotify ile giriş** düğmesine basın.
3. Spotify'ın resmî izin ekranındaki erişimleri inceleyip onaylayın.
4. Kütüphaneniz yüklendiğinde bir çalma listesi seçin.
5. Analiz, eşleştirme, düzenleme veya oynatma araçlarını kullanın.

> Tam parça oynatma ve Web Playback SDK özellikleri için Spotify Premium gerekebilir. Desteklenmeyen tarayıcı veya hesaplarda uygulama Spotify'ın resmî gömülü oynatıcısını ya da Spotify uygulamasını kullanabilir.

## Windows Tema Stüdyosu

ZIP’i tamamen çıkarıp **TifyPlus.exe** dosyasına çift tıklayın. Windows 10/11’de Spotify’ın web sitesinden yüklenen masaüstü sürümü desteklenir. Spotify’ı en az bir kez açın ve tema uygulamadan önce kapatın. Uygulama Spicetify’ın resmî Windows uyumluluk aralığını kontrol eder. Tema için uyumluluk bilgisi ayrı gösterilir.

Windows paketini açıp TifyPlus.exe ile kurulumu başlatın. Kurulum ayarları yedekler, Marketplace ve Tify Plus’ı Spotify’a ekler, ardından otomatik onarımı etkinleştirir. Tema Stüdyosu’na Spotify içinden erişilir. Web kataloğu aynı tema ve renkleri gösterir.

Spotify içindeki Tify Plus kısayolundan arama, favoriler, önizleme ve renk seçeneklerine erişin. Tema uygulandığında ayarlar yedeklenir ve Spotify yeniden açılır. Otomatik onarım Windows oturumunda Görev Zamanlayıcı ile çalışır ve Spotify açıkken bekler. Yeni Spotify sürümünde Spicetify uyumluluğu doğrulanana kadar onarım ertelenir. Sürüm sabitlenmez.

## Yerel geliştirme

`npm run build` web sitesini ve iki ZIP’i `dist/` altında üretir. Windows paketi `dist/downloads/TifyPlus-Desktop.zip` yolundadır. Kaynak katalog `public/theme-catalog/` klasöründedir. Katalog değiştiğinde `catalog.json` içindeki seri numarasını artırın ve güncellenen dosyaların SHA-256 özetlerini kaydedin. Windows testini, paket üretildikten sonra Windows PowerShell 5.1 ile `scripts/test-desktop.ps1` üzerinden çalıştırabilirsiniz.

C# arayüzü değiştiğinde Windows’ta `scripts/build-windows-launcher.ps1` ile yürütülebilir dosyayı yeniden derleyin. `scripts/test-desktop-ui.ps1` paketlenen arayüzü test eder.

Gereksinimler: güncel Node.js ve npm.

```bash
git clone https://github.com/byspacex/tifyplus.git
cd tifyplus
npm install
npm run dev
```

Yerel adres: `http://127.0.0.1:5173/`

Üretim derlemesi:

```bash
npm run build
```

Çıktılar `dist/` klasörüne yazılır.

## Kendi Spotify uygulamanızla kullanma

1. Spotify Developer Dashboard'da bir uygulama oluşturun.
2. Yönlendirme adreslerine çalıştırdığınız sitenin tam adresini ekleyin. Canlı sürüm için `https://tifyplus.com/` kullanılır; sondaki `/` önemlidir.
3. Yalnızca herkese açık **Client ID** değerini Tify Plus içindeki “Kendi Spotify uygulamam” alanına girin.
4. **Client Secret** değerini tarayıcıya, repoya veya kaynak koda eklemeyin.

Uygulama Authorization Code + PKCE akışını kullanır.

## Gizlilik yaklaşımı

- Spotify erişim belirteçleri aktif sekmenin oturum depolamasında tutulur.
- Kişisel Spotify kütüphanesi ve parça önbelleği yalnızca aktif sekmenin oturumunda tutulur; başka hesapların çalışma alanına karışmaz.
- Dil ve tema gibi arayüz tercihleri yalnızca izin verildiğinde tarayıcıda kalıcı olarak saklanır.
- Reklam veya davranış analitiği kullanılmaz.
- Sunucu tarafında Tify Plus kullanıcı profili oluşturulmaz.
- Spotify parolanız uygulama tarafından görülmez veya saklanmaz.

## Test ve kalite kontrolü

```bash
npm run test:spotify-player
npm run build
npm audit --omit=dev --audit-level=high
```

Bu kontroller kaynak sözleşmesini, üretim derlemesini ve bilinen yüksek önem düzeyindeki paket açıklarını denetler. Gerçek Spotify sesi için ayrıca Premium hesapla, desteklenen tarayıcıda kullanıcı etkileşimli canlı test gerekir.

## Teknoloji

- Vite ve Vanilla JavaScript
- Spotify Web API
- Spotify Web Playback SDK
- Spotify Embed iFrame API
- Cloudflare Pages

## Katkı

Hata bildirimi veya iyileştirme önerisi için GitHub Issues kullanabilirsiniz. Değişiklik göndermeden önce testleri ve üretim derlemesini çalıştırın; erişim anahtarı, token, Client Secret veya kişisel veri eklemeyin.

## Marka ve lisans

Tify Plus bağımsız bir üründür; Spotify tarafından desteklenmez, sponsor edilmez veya Spotify'ın resmî ürünü değildir. Spotify®, Spotify AB'nin tescilli markasıdır.

Kaynak kod [MIT Lisansı](LICENSE) ile yayımlanır.

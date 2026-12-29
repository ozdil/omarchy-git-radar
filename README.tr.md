# Git Radar - Omarchy Linux İçin Canlı Git Deposu ve Commit Takip Eklentisi

[![Buy Me A Coffee](https://img.shields.io/badge/Buy_Me_A_Coffee-Support_Development-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/ozdil)

![Git Radar Preview](preview.png)

Omarchy Linux (Omarchy 4.6 / Qt 6.12 uyumlu) masaüstü ortamı için gerçek zamanlı çoklu Git deposu izleme, değişiklik (dirty state) tespiti ve geliştirici nabzı eklentisi.

- **Sürüm:** `1.4.0`
- **Geliştirici:** Ozan Özdil (ozdil)
- **Lisans:** MIT
- **Eklenti Kimliği:** `ozdil.git-radar`

---

## Yetenekler ve Özellikler

- **Geliştirici Nabzı:** Belirlenen çalışma dizinlerini (`~/Projects`, `~/src`, `~/Documents/antigravity`, `~/.gemini/antigravity/scratch`, `~/.config/omarchy/plugins`) 3 dizin derinliğine kadar tarar (en fazla 20 depo, 2.5s monotonik zaman sınırı).
- **Yatay ve Dikey Çubuk Desteği:** Yatay çubuklarda sayısal değişiklik rozeti, dikey (sol/sağ) çubuklarda `root.barSize` ve `root.vertical` ile uyumlu kompakt durum noktası gösterir.
- **İnteraktif İnceleme Menüsü:** Depo kayıtlarını genişleterek güncel dal, son commit özeti, yazar, göreceli zaman, upstream senkronizasyon (`ahead`/`behind`) ve depo yolunu görüntüler.
- **Dosya Düzeyinde İnceleme:** `git status --porcelain=v1 -z` çıktısını ayrıştırarak değiştirilen, izlenmeyen, silinen, stage edilmiş, yeniden adlandırılmış ve çakışmalı dosyaları (`[MOD]`, `[NEW]`, `[DEL]`, `[STG]`, `[REN]`, `[CNF]`) listeler.
- **Filtre ve Durum Ekranları:** Değişiklik içeren (Uncommitted) ve tüm depolar arasında geçiş yapar; yükleniyor, boş ve hata durumlarını açıkça gösterir.
- **Tek Tıkla Başlatıcılar:** Tercih edilen terminal öykünücüsünü (`xdg-terminal-exec`, `foot`, `alacritty`, `kitty`) veya dosya yöneticisini (`xdg-open --`) doğrulanmış depo kök dizininde açar.
- **Wayland Yerel Pano Desteği:** Depo yolunu argüman yerine `stdin` üzerinden `wl-copy` (yedek: `xclip -selection clipboard`) ile panoya kopyalar ve çıkış koduna göre toast bildirimi gösterir.
- **Klavye Odaklı Kullanım:** `j`/`k` veya ok tuşları (hareket), `Enter` (genişlet), `r` (yenile), `f` (filtre), `t` (terminal), `o` (dosyalar), `c` (yolu kopyala), `a` (hakkında) ve `Esc` (kapat).
- **Tema Entegrasyonu:** Kabuk panelinde nitelikli `Commons.Color.*` token'ları ve `Style`/`Util` yardımcıları (sabit kodlu yüzey/metin rengi yok); bağımsız QML penceresinde parlaklık tabanlı açık/koyu tema algılama ve `"JetBrainsMono Nerd Font"` kullanır.
- **Yüksek Performanslı Rust Motoru:** Kesin zaman aşımı ve bellek sınırı içinde, süreç grubu izolasyonu ve çıktı temizleme ile çalışan yerel motor.

---

## Gereksinimler

| Bağımlılık | Zorunlu | Açıklama |
| --- | --- | --- |
| `git` | Evet | Depo sorguları (`status`, `branch`, `rev-list`, `log`) |
| `cargo` / `rustc` | Derleme | `gitradar-engine` motorunu kaynaktan derlemek için |
| `wl-clipboard` | İsteğe bağlı | Wayland pano entegrasyonu (`wl-copy`) |
| `xclip` | İsteğe bağlı | X11 pano yedeği |
| `xdg-utils` | İsteğe bağlı | Dosya yöneticisini `xdg-open` ile açmak için |

---

## Kurulum ve Yapılandırma

### Omarchy Eklentisini Ekleme
```bash
omarchy plugin add https://github.com/ozdil/omarchy-git-radar.git
```

### Motoru Kaynaktan Derleme
```bash
cd ~/.config/omarchy/plugins/ozdil.git-radar
cargo build --release --locked
install -m 755 target/release/gitradar-engine ./gitradar-engine
```

### Omarchy Kabuğuna Ekleme
`~/.config/omarchy/shell.json` dosyasında `bar.layout.right` altına ekleyin:
```json
{
  "id": "ozdil.git-radar"
}
```

Kabuğu yeniden başlatın:
```bash
omarchy-restart-shell
```

---

## Komut Satırı Kullanımı

```bash
# Omarchy kabuk panelini aç/kapat (yoksa bağımsız Quickshell penceresi açılır)
./git-dashboard

# Bağımsız Quickshell penceresini doğrudan aç
./git-dashboard --standalone

# CLI tablo görünümünü çalıştır
./git-dashboard --cli

# Doğrudan Rust motoru komutları
gitradar-engine --scan
gitradar-engine --status
gitradar-engine --json
```

---

## Kaldırma

1. `~/.config/omarchy/shell.json` dosyasından `ozdil.git-radar` girdisini kaldırın.
2. Eklentiyi kaldırın:
   ```bash
   omarchy plugin remove ozdil.git-radar
   ```
3. `omarchy-restart-shell` ile kabuğu yeniden başlatın.

---

## Güvenlik ve Mimari Standartları

- **Yol ve Depo Doğrulaması:** Boş yollar, `-` ile başlayan isim/argümanlar, kontrol/bidi karakterleri, sembolik bağlantı `.git` dizinleri ve depo dışını gösteren `gitdir:` dosyaları reddedilir.
- **Git Süreç İzolasyonu:** `--no-optional-locks`, `GIT_OPTIONAL_LOCKS=0`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CEILING_DIRECTORIES`, `core.fsmonitor=false`, `core.hooksPath=/dev/null`, `diff.external=`, `diff.guiExternal=`, `core.pager=cat`, `protocol.allow=never` ve `--` ayıracı ile izole süreç grubunda çalışır.
- **Pano ve Çıktı Güvenliği:** Pano verisi yalnızca `stdin` üzerinden iletilir; ANSI CSI/OSC kaçış dizileri, kontrol karakterleri ve bidi yön değiştiricileri temizlenir.
- **Başlatıcı Güvenliği:** Kabuk sarmalayıcıları loader/build kontrol değişkenlerini `/usr/bin/env -i` öncesinde reddeder, gerekli XDG/Wayland/Hyprland/Qt/yerel ayar değişkenlerini korur ve NUL ayraçlı SHA-256 kaynak doğrulaması ile atomik güncelleme yapar.
- **Düz Metin Arayüz:** Dinamik QML metinleri `textFormat: Text.PlainText` kullanır ve harici bağlantılar `https://` doğrulamasından geçer.

---

## Lisans

MIT Lisansı. Ayrıntılar için [LICENSE](LICENSE) dosyasına bakınız.

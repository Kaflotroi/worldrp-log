# World RolePlay Log Toplayıcı

Oyunun çöktüyse ya da sunucudan düştüysen, yetkililerin sebebi bulabilmesi için FiveM ve Windows kayıtlarını tek bir zip dosyasında toplar.

## Çalıştırma

**Win+R**'ye bas, şu satırı yapıştır, Enter'a bas:

```
powershell -ep bypass -c "irm https://raw.githubusercontent.com/Kaflotroi/worldrp-log/main/WorldRP-LogTopla.ps1|iex"
```

PowerShell ya da Terminal açıksa:

```
irm https://raw.githubusercontent.com/Kaflotroi/worldrp-log/main/WorldRP-LogTopla.ps1 | iex
```

1. Yönetici izni sorulursa **Evet** de. Daha fazla bilgi toplar; **Hayır** dersen de çalışır.
2. Oyunun ne yaparken çöktüğünü kısaca yaz.
3. Sonunda "gönderilsin mi" sorusuna **E** de ve Discord kullanıcı adını yaz. Zip yetkililere gider.
4. Göndermek istemezsen ya da gönderim olmazsa zip masaüstüne kaydedilir ve panoya kopyalanır. Destek kanalına **Ctrl+V** ile atabilirsin.

En iyisi oyun çöktükten hemen sonra çalıştırmak; FiveM eski oturumların loglarını siler.

## Ne toplar

- FiveM logları, son çökme dosyaları, launcher çökmeleri
- Windows kayıtları: oyun çökmeleri, mavi ekran, ekran kartı sürücüsünün durması, donanım hataları, ani kapanmalar
- Donanım ve sürücü bilgisi, disk durumu, sanal bellek, güç planı
- GTA V Enhanced grafik ayarları ve FiveM ayar dosyası
- Oyuna karışabilen programlar açık ya da kurulu mu (overlay'ler, ses yazılımları, DPI/VPN araçları)

## Ne yapmaz

- Şifre, tarayıcı, Discord ya da oyun hesabı bilgisi okumaz; kişisel dosyalarına bakmaz.
- Bilgisayarında hiçbir ayarı değiştirmez, bir şey kurmaz.
- Sen onay vermeden hiçbir yere göndermez.
- Dosya yollarındaki Windows kullanıcı adın gizlenir.

Çökme dosyalarında oyunun o anki belleğinden parçalar bulunur. Zip yalnızca yetkililerle paylaşılır.

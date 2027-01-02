# Bütçeler ve tekrarlayan giderler

Sunucu: `services/expense/budgets.go`, `services/expense/recurring.go`. Mobil: `fissio_mobile/lib/budgets.dart`, `fissio_mobile/lib/recurring.dart` (saf mantık), `lib/pages/budget_widgets.dart`, `budgets_page.dart`, `recurring_page.dart`.

## Bütçeler

- Bütçe profile ve kategoriye bağlıdır. `category_id` NULL ise profilin **toplam** bütçesidir (kısmi tekil indeks `uq_budgets_total`); mobilde `kTotalBudgetCategoryId = 0`, `Budget.isTotal`.
- Harcanan = ayın fiş tutarları, fiş kategorisine göre, kuruş üzerinden. Durum: ok / uyarı (≥ %80) / aşıldı (≥ %100).
- Otorite Dart'tır (`computeBudgetProgress`); sunucudaki `spent/status` kopyasını istemci kullanmaz.
- **"Toplam ≥ kategoriler toplamı" kuralı bilinçli olarak yalnızca istemcidedir** (`checkBudgetLimit`): sunucuda reddetmek çevrimdışı kuyruğu tıkar. Yalnızca durumu kötüleştiren değişiklik reddedilir; eski tutarsız veri düzeltilebilir kalır. Kategori aşımında diyalog "Toplamı yükselt" önerir (`AppState.setBudget(raiseTotal:)`); kategori yazımı düşerse toplam geri alınır.
- Bildirim (`evaluateBudgetAlerts`): her eşik ay + profil + kategori başına bir kez. Tek fiş iki eşiği birden geçerse yalnızca %100 gönderilir. Anahtarlar `budget_alerts:<uid>`.
- Yazmalar `_budgetLocked` kuyruğundadır ve **yeniden girişli değildir**: kilit içinden yalnızca `_setBudgetCore`, `_writeBudget`, `_removeBudgetCore` çağrılır.
- Üst sınır `kMaxBudgetLimit`. `BudgetsPage` kategorisi bilinmeyen limitleri de listeler.
- Bütçeler de fişler gibi kuyruğa girer; silinenler `pendingBudgetDeletes` içinde mezar taşı olarak durur.

## Tekrarlayan giderler

Otorite Go `recurring.go`, ikizi `recurring.dart`; ortak vektörler `recurring_due.json` ve `recurring_series.json`.

- Fişte `recurring_day` (1-31), `recurring_remind`, `recurring_kind` (`fixed|variable`), `recurring_estimate` bulunur. Bunlar POST/PUT, toplu yükleme, liste ve JSON yedeğinde taşınır.
- **Seri anahtarı** profil içinde kategori + katlanmış işletme adıdır. En yeni fiş kazanır; en yeni fiş işaretsizse seri biter. Bilinçli olarak değiştirilmez (boş işletmeyi fiş kimliğiyle anahtarlamak her ay yeni seri açardı).
- Seri 3 sessiz aydan sonra biter. Gelecek ayın fişleri hesaba katılmaz; pencere takvim ayıdır.
- Vade günü 31 ise ayın son gününe kırpılır; bu ayın fişi varsa sonraki aya geçer. Gecikmiş seride vade bu ayda kalır.
- Değişken gider: son 3 ayın ortalaması (en az-en çok), yoksa tahmin, yoksa son tutar.
- Ay toplamı = ödenenlerin gerçek tutarı + ödenmeyenlerin beklentisi. Son fişi 2 takvim ayından eski (`kRecurringSumMonths`) ödenmemiş seri gecikmiş olarak listelenir ama toplama girmez (`countsInTotal=false`).
- **Form ön doldurma** (`seriesMatchFor`, yalnızca Dart): bulanık işletme eşleşmesi aynı kategori, bu ay ödenmemiş seri ve ±%30 tutar ister; eşitlikte eşleşme yoktur. Bulanık eşleşmede form **serinin** işletme adını kaydeder; yoksa ikinci seri açılır ve gider iki kez sayılır.
- Hatırlatma (`planReminders`): 3 gün önce ve vade günü, yerel saat 09.00.

## Arayüz tuzağı

`BudgetsSection` ve `FixedExpensesSection` ana sayfaya `const` verilir; `const` çocuk üstteki `ListenableBuilder` ile yeniden çizilmez. Bu yüzden kendi `build`'lerini `ListenableBuilder` ile sararlar. `_LogoSection` ve `EmailImportCard` için de geçerlidir.

Renkler: uyarı `c.warn`, aşım ve gecikme `c.danger`. `GroupedCard` ve sabit gider kartı `Material` olmalıdır; süslenmiş `Container` içinde `InkWell` dalgası görünmez.

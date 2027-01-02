# Auth servisi ve servisler arası API

Kod: [`services/auth/`](../services/auth) (Go, gin). Uç noktaların sözleşmesi [openapi.yaml](openapi.yaml) içindedir; burada kod okunarak hemen görülmeyen kurallar durur. İlgili: [expense.md](expense.md), [deployment.md](deployment.md).

## Kayıt ve OTP

- Kayıt → 6 haneli e-posta kodu → `verify-email` ilk oturumu açar. Kod `auth.email_otps` içinde HMAC'li durur: 10 dk geçerli (`OTP_TTL_MINUTES`), en çok 5 deneme, 60 sn yeniden gönderme beklemesi, saatte en çok 5 kod.
- Doğrulanmamış hesap giriş yapamaz: `403 email_not_verified`; yeni kod yalnızca parola doğruysa gönderilir.
- `forgot-password` her zaman 202 döner (hesabın varlığını sızdırmaz); `reset-password` bütün oturumları iptal eder.
- `SMTP_HOST` boşsa kod günlüğe yazılır: `docker compose logs auth | grep DEV-OTP`. API kodu asla döndürmez.
- `migrate()` eski kullanıcıları doğrulanmış sayar; bu doldurma yalnızca `email_verified_at` kolonu ilk eklendiğinde çalışır.
- IP başına hız sınırı bellektedir; testler `handler.rateMax` ile yükseltir.

## Token ve oturum

- Access JWT 15 dakikalıktır (`sub`, `sid`, `typ=access`; `JWT_ACCESS_SECRET`, boşsa `JWT_SECRET`). expense token'ı kendisi doğrular; iki serviste sır aynı olmalıdır.
- Refresh token 30 günlük, opak ve tek kullanımlıktır; `auth.refresh_tokens` içinde HMAC'li durur (`JWT_REFRESH_SECRET`). Kullanılmış token 45 sn'lik toleranstan sonra gelirse hırsızlık sayılır, oturumun tamamı iptal edilir.
- İsteğe bağlı EdDSA: `auth genkey` çift üretir; özel anahtar (`JWT_ED25519_PRIVATE_KEY`) yalnızca auth'ta, genel anahtar (`JWT_ED25519_PUBLIC_KEY`) expense'te durur. Bu kipte HS256 token'lar reddedilir. Üretim (`deploy/`) HS256 kullanır, bu değişkenler orada bağlı değildir.
- `APP_ENV=production` iken iki servis de zayıf sırla başlamaz (`checkProductionSecrets`).

## İç API (auth ↔ expense)

İki servis de `INTERNAL_PORT` (varsayılan 9090) üzerinde ikinci bir dinleyici açar. Bu port hiçbir compose dosyasında dışarı verilmez ve `X-Internal-Token` = `INTERNAL_TOKEN` ister (sabit zamanlı karşılaştırma; token yoksa servis başlamaz).

| Sunan | Uç | Kullanım |
|---|---|---|
| auth | `GET /internal/sessions/:sid` → `{alive, user_id}` | expense her istekte oturumu sorar |
| auth | `POST /internal/users/:id/inbound-failure` | e-posta aktarım hatası bildirimi, bkz. [digital-receipts.md](digital-receipts.md#hata-bildirimi) |
| expense | `DELETE /internal/users/:id` | hesap silmede verinin temizlenmesi |

- **Hiçbir servis diğerinin şemasına SQL çalıştırmaz.** Testler de uyar: auth testleri `fakePurger`, expense testleri bellek içi `fakeAuth` sunucusu kullanır.
- expense oturum sonucunu 10 sn önbelleğe alır; çıkış, uzaktan çıkış ve hesap silme en geç bu sürede etkili olur. auth'a ulaşılamazsa 503 `auth_unavailable` döner ve bu sonuç önbelleğe alınmaz.

## Hesap silme

1. Parola doğrulanır; tek işlemde `auth.users.deleting_at` yazılır ve oturumlar iptal edilir. Bundan sonra giriş reddedilir.
2. `userPurger` expense'in iç ucunu çağırır. `auth.*` satırları **yalnızca 2xx yanıttan sonra** silinir.
3. expense'e ulaşılamazsa yanıt `202 {status: deletion_pending}` olur; `runDeletionSweeper` her dakika (30 sn'lik `deletionSweepGrace` ile) tamamlar.
4. Başarıdan 15 sn sonra ikinci bir temizlik yapılır: expense'in 10 sn'lik oturum önbelleğinden sızan yazmaları siler.

## Veritabanı rolleri

- Tablolar `migrate()` ile oluşur; `db/init.sql` yalnızca şemaları açar ve yalnızca ilk volume kurulumunda çalışır.
- Servis başına rol: yeni kurulumda `db/10-roles.sh`, var olan veritabanında `db/migrate-roles.sql`. Rollerin `CREATE ON DATABASE` yetkisi olmalıdır; `migrate()` her açılışta `CREATE SCHEMA IF NOT EXISTS` çalıştırır.
- Kökteki geliştirme compose'u varsayılan olarak süper kullanıcıyla bağlanır; üretim rolleri kullanır.

## Hata kodları

auth ve expense aynı hata `code` sözleşmesini paylaşır; kopyaları iki servisteki `contract_test.go` korur.

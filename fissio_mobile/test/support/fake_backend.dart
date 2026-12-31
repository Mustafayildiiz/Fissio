import 'dart:async';
import 'dart:convert';

import 'package:fissio_mobile/api.dart';
import 'package:fissio_mobile/app_state.dart';
import 'package:fissio_mobile/data/connectivity.dart';
import 'package:fissio_mobile/data/local_store.dart';
import 'package:fissio_mobile/device_info.dart';
import 'package:fissio_mobile/models.dart' show kMaxProfiles, profileNameKey;
import 'package:fissio_mobile/ocr/ocr_engine.dart';
import 'package:fissio_mobile/receipt_parser/digital_ids.dart';
import 'package:fissio_mobile/theme_controller.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

/// Bellek içi sahte sunucu (auth + expense): gerçek sunucunun JSON sözleşmesini taklit eder. İstekleri
/// kaydeder (`log`), bağlantıyı kesebilir (`offline`) ve belirli yolları geçici olarak reddedebilir.
class FakeBackend {
  bool offline = false;

  /// Sunucuda e-posta aktarımı yapılandırılmış mı (`GET /inbound-address` → enabled).
  bool inboundEnabled = true;

  /// `GET /inbound-address/confirmation` kaç kez yoklandı.
  int confirmationPolls = 0;
  int historyPolls = 0;

  /// Profil bazlı inbound istekleri: "METHOD /path profilClientUid".
  final List<String> inboundRequests = [];

  /// Her istekten sonra çağrılır (ağın ortada kesilmesini simüle etmek için).
  void Function(String method, String path)? afterRequest;

  /// "METHOD /path" → kapı: istek işlenir (yanıt O ANKİ durumu yansıtır) ama kapı açılana dek istemciye dönmez.
  /// Yavaş ağda geç dönen yanıtları (yarışları) taklit eder; tek seferliktir.
  final Map<String, Completer<void>> hold = {};

  final List<({String method, String path})> log = [];

  /// Tüm isteklerin tam adresleri (sorgu parametreleriyle; ör. `GET /expenses?since=`).
  final List<Uri> requests = [];

  /// `PUT /expenses/:id` gövdeleri (gönderildiği haliyle, `id` eklenmiş): `base_updated_at` denetimi için.
  final List<Map<String, dynamic>> putBodies = [];
  final Map<String, FakeUser> _users = {};

  /// Sunucu saati: her fiş yazımında (oluşturma, toplu oluşturma, PUT; fotoğraf DEĞİL) 10 dk ilerler. Adım
  /// istemcinin artımlı-yenileme payından (5 dk) büyük: `since` sorguları seçici kalır.
  int _ver = 0;
  String _stamp() => DateTime.utc(2026, 1, 1).add(Duration(minutes: 10 * ++_ver)).toIso8601String();

  /// Başka bir cihazın sunucudaki fişi değiştirmesi (updated_at ilerler).
  void serverEdit(String email, int id, Map<String, dynamic> changes) {
    final list = _users[email]!.expenses;
    final i = list.indexWhere((e) => e['id'] == id);
    list[i] = {...list[i], ...changes, 'updated_at': _stamp()};
  }

  /// Başka bir cihazın sunucudaki fişi silmesi.
  void serverDelete(String email, int id) => _users[email]!.expenses.removeWhere((e) => e['id'] == id);

  /// `GET /expenses` isteklerinden `since` taşıyanlar ve taşımayanlar (tam liste) sayısı; `/expenses/ids` sayısı.
  int get fullListCalls =>
      requests.where((u) => u.path == '/expenses' && !u.queryParameters.containsKey('since')).length;
  int get sinceCalls => requests.where((u) => u.path == '/expenses' && u.queryParameters.containsKey('since')).length;
  int get idsCalls => requests.where((u) => u.path == '/expenses/ids').length;
  final Map<String, int> _tokenUser = {}; // access -> userId
  final Map<String, String> _refresh = {}; // refresh -> access
  final Set<String> _revokedAccess = {};
  final Set<String> _expiredAccess = {};
  int _seq = 0;
  int refreshCalls = 0;
  int avatarUploads = 0;
  int scanCalls = 0;

  /// Doluysa `/receipts/parse` yanıtı olarak aynen döner (ör. sunucunun e-fatura ayrıştırması).
  Map<String, dynamic>? parseOverride;

  /// `/receipts/parse` ile sunucuya giden metinler (cihaz-OCR + senkron açık yolu).
  final List<String> parseTexts = [];

  /// Her `/receipts/scan` çağrısındaki sayfa (file parçası) sayısı; `scanScript` doluysa sıradaki yanıt aynen döner.
  final List<int> scanFileCounts = [];

  /// Her `/receipts/scan` isteğinin `engine` alanı.
  final List<String?> scanEngines = [];
  final List<Map<String, dynamic>> scanScript = [];
  String lastCode = '123456';
  final Set<String> failPaths = {}; // "METHOD /path" -> 500
  bool rejectRefresh = false;

  /// true: 2+ fişli `/expenses/bulk` partisi 500 döner (tek fişli partiler normal işlenir): sunucunun toplu isteği
  /// reddedip bozuk kaydı yalıtamadığı durumu taklit eder.
  bool failMultiBulk = false;

  final categories = [
    {'id': 1, 'name': 'Market / Gıda'},
    {'id': 2, 'name': 'Restoran / Kafe'},
    {'id': 11, 'name': 'Diğer'},
  ];

  late final MockClient client = MockClient.streaming((req, body) async {
    final text = await body.bytesToString();
    return _handle(req, text);
  });

  List<String> get writes =>
      [for (final l in log) if (l.method != 'GET') '${l.method} ${l.path}'];

  FakeUser user(String email) => _users[email]!;
  List<Map<String, dynamic>> expensesOf(String email) =>
      _users[email]!.expenses.map((e) => Map<String, dynamic>.of(e)).toList();
  int imageCount(String email, int expenseId) =>
      (_users[email]!.expenses.firstWhere((e) => e['id'] == expenseId)['image_ids'] as List).length;

  /// Access token'ı süresi dolmuş say (refresh ile yenilenebilir).
  void expireAccess(String access) => _expiredAccess.add(access);

  /// Oturum iptal edildi (uzaktan çıkış / hesap silme): refresh de işe yaramaz.
  void revokeSession(String access) => _revokedAccess.add(access);

  /// Doğrulanmış hesap oluşturur (kayıt+kod akışını atlayarak).
  void addUser(String email, String password, {String name = ''}) {
    _users[email] = FakeUser(++_seq, email, password, name);
  }

  http.StreamedResponse _json(int status, Object? body) => http.StreamedResponse(
    Stream.value(utf8.encode(body == null ? '' : jsonEncode(body))),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.StreamedResponse _err(int status, String code, String msg, [Map<String, dynamic>? extra]) =>
      _json(status, {'error': msg, 'code': code, ...?extra});

  Map<String, dynamic> _tokens(FakeUser u) {
    final access = 'acc-${u.id}-${++_seq}';
    final refresh = 'ref-${u.id}-${++_seq}';
    _tokenUser[access] = u.id;
    _refresh[refresh] = access;
    return {
      'access_token': access,
      'refresh_token': refresh,
      'expires_at': DateTime.now().add(const Duration(minutes: 15)).toUtc().toIso8601String(),
      'user': {'id': u.id, 'email': u.email, 'name': u.name},
    };
  }

  FakeUser? _auth(http.BaseRequest req) {
    final h = req.headers['Authorization'];
    if (h == null || !h.startsWith('Bearer ')) return null;
    final t = h.substring(7);
    if (_revokedAccess.contains(t) || _expiredAccess.contains(t)) return null;
    final id = _tokenUser[t];
    return _users.values.where((u) => u.id == id).firstOrNull;
  }

  Future<http.StreamedResponse> _handle(http.BaseRequest req, String body) async {
    final path = req.url.path;
    final m = req.method;
    log.add((method: m, path: path));
    requests.add(req.url);
    try {
      if (offline) throw http.ClientException('offline');
      if (failPaths.contains('$m $path')) return _err(500, 'internal', 'internal error');
      final res = await _route(req, m, path, body);
      final gate = hold.remove('$m $path');
      if (gate != null) await gate.future;
      return res;
    } finally {
      afterRequest?.call(m, path);
    }
  }

  Future<http.StreamedResponse> _route(http.BaseRequest req, String m, String path, String body) async {
    final j = body.isNotEmpty && body.trimLeft().startsWith('{') ? jsonDecode(body) as Map<String, dynamic> : <String, dynamic>{};
    // ---- auth (kimlik doğrulamasız) ----
    if (path == '/auth/register' && m == 'POST') {
      final email = (j['email'] as String).toLowerCase();
      final u = _users[email];
      if (u != null && u.verified) return _err(409, 'email_taken', 'email already registered');
      _users[email] = FakeUser(++_seq, email, j['password'] as String, (j['name'] as String?) ?? '', verified: false);
      return _json(201, {'email': email, 'verification_required': true, 'resend_after_seconds': 60});
    }
    if (path == '/auth/verify-email' && m == 'POST') {
      final u = _users[j['email']];
      if (u == null) return _err(400, 'invalid_code', 'invalid code');
      if (j['code'] == 'EXPIRED') return _err(400, 'code_expired', 'code expired');
      if (j['code'] != lastCode) return _err(400, 'invalid_code', 'invalid code');
      u.verified = true;
      u.sessions.add(j['device_name'] as String? ?? '');
      return _json(200, _tokens(u));
    }
    if (path == '/auth/resend-code' && m == 'POST') return _json(202, {'resend_after_seconds': 60});
    if (path == '/auth/login' && m == 'POST') {
      final u = _users[(j['email'] as String).toLowerCase()];
      if (u == null || u.password != j['password']) return _err(401, 'invalid_credentials', 'invalid email or password');
      if (!u.verified) return _err(403, 'email_not_verified', 'email not verified');
      u.sessions.add(j['device_name'] as String? ?? '');
      return _json(200, _tokens(u));
    }
    if (path == '/auth/refresh' && m == 'POST') {
      refreshCalls++;
      if (rejectRefresh) return _err(401, 'invalid_refresh', 'invalid refresh token');
      final old = _refresh.remove(j['refresh_token']);
      if (old == null || _revokedAccess.contains(old)) return _err(401, 'invalid_refresh', 'invalid refresh token');
      final id = _tokenUser[old]!;
      _tokenUser.remove(old);
      return _json(200, _tokens(_users.values.firstWhere((u) => u.id == id)));
    }
    if (path == '/auth/logout' && m == 'POST') {
      final old = _refresh.remove(j['refresh_token']);
      if (old != null) _revokedAccess.add(old);
      return _json(204, null);
    }
    if (path == '/auth/forgot-password' || path == '/auth/reset-password') {
      return path.endsWith('forgot-password') ? _json(202, {'resend_after_seconds': 60}) : _json(204, null);
    }

    // ---- kimlik doğrulamalı ----
    final u = _auth(req);
    if (u == null) {
      final t = (req.headers['Authorization'] ?? '').replaceFirst('Bearer ', '');
      if (_revokedAccess.contains(t)) return _err(401, 'session_revoked', 'session revoked');
      return _err(401, 'unauthorized', 'invalid or expired token');
    }

    if (path == '/auth/me') return _json(200, {'id': u.id, 'email': u.email, 'name': u.name, 'email_verified': true});
    if (path == '/auth/sessions') {
      return _json(200, [
        for (var i = 0; i < u.sessions.length; i++)
          {
            'id': 'sess-$i',
            'device_name': u.sessions[i],
            'platform': 'android',
            'ip': '1.1.1.1',
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'last_active_at': DateTime.now().toUtc().toIso8601String(),
            'current': i == u.sessions.length - 1,
          },
      ]);
    }
    if (path == '/auth/account' && m == 'DELETE') {
      if (j['password'] != u.password) return _err(403, 'invalid_credentials', 'invalid password');
      _users.remove(u.email);
      return _json(204, null);
    }
    if (path == '/categories') return _json(200, categories);

    // ---- profiller ----
    if (path == '/profiles' && m == 'GET') {
      _ensureDefaultProfile(u);
      return _json(200, u.profiles);
    }
    if (path == '/profiles' && m == 'POST') {
      final uid = (j['client_uid'] as String?) ?? 'srv-${++_seq}';
      final ex = u.profiles.where((p) => p['client_uid'] == uid).firstOrNull;
      if (ex != null) return _json(200, ex);
      // Sunucu kuralları (profiles.go): 8 profil, Türkçe katlamalı benzersiz ad.
      if (u.profiles.length >= kMaxProfiles) return _err(409, 'profile_limit', 'too many profiles');
      if (_nameTaken(u, j['name'] as String? ?? '', null)) {
        return _err(409, 'duplicate_profile_name', 'profile name already exists');
      }
      final p = {'id': ++_seq, 'name': j['name'], 'client_uid': uid};
      u.profiles.add(p);
      return _json(201, p);
    }
    if (path == '/receipts/parse' && m == 'POST') {
      parseTexts.add((j['text'] as String?) ?? '');
      if (parseOverride != null) return _json(200, parseOverride);
      return _json(200, {
        'merchant': 'SUNUCU PARSE',
        'amount': 17.5,
        'category_id': 1,
        'category_name': 'Market / Gıda',
        'needs_manual': false,
      });
    }
    if (path == '/receipts/scan' && m == 'POST') {
      scanCalls++;
      scanFileCounts.add(RegExp('name="file"').allMatches(body).length);
      scanEngines.add(RegExp(r'name="engine"\r\n\r\n([^\r\n]*)').firstMatch(body)?[1]);
      if (scanScript.isNotEmpty) return _json(200, scanScript.removeAt(0));
      return _json(200, {
        'ocr': {'raw_text': 'SUNUCU OCR', 'engine': 'paddleocr'},
        'parsed': {
          'merchant': 'SUNUCU MARKET',
          'amount': 10.0,
          'category_id': 1,
          'category_name': 'Market / Gıda',
          'needs_manual': false,
        },
      });
    }
    final am = RegExp(r'^/profiles/(\d+)/avatar$').firstMatch(path);
    if (am != null) {
      final id = int.parse(am[1]!);
      final p = u.profiles.where((p) => p['id'] == id).firstOrNull;
      if (p == null) return _err(404, 'not_found', 'profile not found');
      if (m == 'PUT') {
        avatarUploads++;
        p['avatar_version'] = ((p['avatar_version'] as int?) ?? 0) + 1;
        return _json(200, {'avatar_version': p['avatar_version']});
      }
      if (m == 'DELETE') {
        p['avatar_version'] = 0;
        return _json(200, {'avatar_version': 0});
      }
    }
    final pm = RegExp(r'^/profiles/(\d+)$').firstMatch(path);
    if (pm != null) {
      final id = int.parse(pm[1]!);
      if (m == 'PUT') {
        final p = u.profiles.where((p) => p['id'] == id).firstOrNull;
        if (p == null) return _err(404, 'profile_not_found', 'profile not found');
        if (_nameTaken(u, j['name'] as String? ?? '', id)) {
          return _err(409, 'duplicate_profile_name', 'profile name already exists');
        }
        p['name'] = j['name'];
        return _json(200, p);
      }
      if (m == 'DELETE') {
        final gone = u.profiles.where((p) => p['id'] == id).firstOrNull;
        if (gone != null) u.inboundByProfile.remove(gone['client_uid']);
        u.profiles.removeWhere((p) => p['id'] == id);
        u.expenses.removeWhere((e) => e['profile_id'] == id);
        return _json(204, null);
      }
    }

    // ---- bütçe limitleri ----
    if (path == '/budgets' && m == 'GET') {
      final pf = int.tryParse(req.url.queryParameters['profile_id'] ?? '');
      return _json(200, [for (final b in u.budgets) if (pf == null || b['profile_id'] == pf) b]);
    }
    if (path == '/budgets' && m == 'PUT') {
      final pid = j['profile_id'] as int;
      if (!u.profiles.any((p) => p['id'] == pid)) return _err(404, 'not_found', 'profile not found');
      final limit = (j['monthly_limit'] as num).toDouble();
      if (limit < 0.01) return _err(400, 'bad_request', 'monthly_limit must be a positive number');
      final ex = u.budgets.where((b) => b['profile_id'] == pid && b['category_id'] == j['category_id']).firstOrNull;
      if (ex != null) {
        ex['monthly_limit'] = limit;
        return _json(200, ex);
      }
      final b = {
        'id': ++_seq,
        'profile_id': pid,
        'category_id': j['category_id'],
        'category_name': j['category_id'] == null ? 'Toplam bütçe' : _catName(j['category_id']),
        'monthly_limit': limit,
        'spent': 0,
        'status': 'ok',
      };
      u.budgets.add(b);
      return _json(200, b);
    }
    final bm = RegExp(r'^/budgets/(\d+)$').firstMatch(path);
    if (bm != null && m == 'DELETE') {
      final n = u.budgets.length;
      u.budgets.removeWhere((b) => b['id'] == int.parse(bm[1]!));
      return u.budgets.length == n ? _err(404, 'not_found', 'budget not found') : _json(204, null);
    }

    // ---- fişler ----
    if (path == '/expenses' && m == 'GET') {
      final limit = int.tryParse(req.url.queryParameters['limit'] ?? '') ?? 50;
      final off = int.tryParse(req.url.queryParameters['offset'] ?? '') ?? 0;
      final sinceRaw = req.url.queryParameters['since'];
      final since = sinceRaw == null ? null : DateTime.tryParse(sinceRaw);
      if (sinceRaw != null && since == null) return _err(400, 'bad_request', 'since must be an RFC3339 timestamp');
      final list = u.expenses.reversed
          .where((e) => since == null || DateTime.parse(e['updated_at'] as String).isAfter(since))
          .skip(off)
          .take(limit)
          .toList();
      return _json(200, list);
    }
    if (path == '/expenses/ids' && m == 'GET') {
      return _json(200, {'ids': [for (final e in u.expenses) e['id']]});
    }
    if (path == '/expenses/bulk' && m == 'POST') {
      final results = <Map<String, dynamic>>[];
      var created = 0, skipped = 0, merged = 0, failed = 0;
      final list = (j['expenses'] as List).cast<Map<String, dynamic>>();
      if (failMultiBulk && list.length > 1) return _err(500, 'internal', 'internal error');
      for (var i = 0; i < list.length; i++) {
        final e = list[i];
        final uid = e['client_uid'] as String?;
        if (uid == null || e['merchant'] == 'BAD') {
          failed++;
          results.add({'index': i, 'client_uid': uid ?? '', 'status': 'error', 'error': 'invalid'});
          continue;
        }
        final ex = u.expenses.where((x) => x['client_uid'] == uid).firstOrNull;
        if (ex != null) {
          skipped++;
          results.add({'index': i, 'client_uid': uid, 'status': 'skipped', 'id': ex['id']});
          continue;
        }
        final dec = _decide(u, e, uid);
        if (dec.action == kMergeDuplicate) {
          failed++;
          results.add({'index': i, 'client_uid': uid, 'status': 'error', 'error': dec.code});
          continue;
        }
        if (dec.action == kMergeMerge) {
          final target = _applyMerge(u, dec.target!, e);
          merged++;
          results.add({'index': i, 'client_uid': uid, 'status': 'merged', 'id': target['id']});
          continue;
        }
        final saved = _newExpense(u, e, (e['profile_id'] ?? j['profile_id']) as int);
        created++;
        results.add({'index': i, 'client_uid': uid, 'status': 'created', 'id': saved['id']});
      }
      return _json(200, {'created': created, 'skipped': skipped, 'merged': merged, 'failed': failed, 'results': results});
    }
    if (path == '/expenses' && m == 'POST') {
      if (j['merchant'] == 'BAD') return _err(400, 'bad_request', 'amount must be a positive number');
      final uid = j['client_uid'] as String?;
      final ex = uid == null ? null : u.expenses.where((x) => x['client_uid'] == uid).firstOrNull;
      if (ex != null) return _json(200, ex);
      // Sunucu gibi: mükerrer belge/sipariş reddedilir, resmi fatura mevcut ön özete birleşir (Dart decideMerge = Go ikizi).
      final dec = _decide(u, j, uid);
      if (dec.action == kMergeDuplicate) {
        return _err(409, dec.code, dec.code == 'duplicate_document' ? 'this document was already added' : 'this order was already added');
      }
      if (dec.action == kMergeMerge) {
        return _json(200, {..._applyMerge(u, dec.target!, j), 'status': 'merged'});
      }
      return _json(201, _newExpense(u, j, j['profile_id'] as int));
    }
    final em = RegExp(r'^/expenses/(\d+)(/images(?:/(\d+))?)?$').firstMatch(path);
    if (em != null) {
      final id = int.parse(em[1]!);
      final idx = u.expenses.indexWhere((e) => e['id'] == id);
      if (idx < 0) return _err(404, 'not_found', 'expense not found');
      if (em[2] == null) {
        if (m == 'GET') return _json(200, u.expenses[idx]);
        if (m == 'PUT') {
          putBodies.add(Map<String, dynamic>.of(j)..['id'] = id);
          // Sunucu gibi: resmi kayıt (document_no dolu) FARKLI bir belge numarasıyla ezilemez.
          final curDoc = u.expenses[idx]['document_no'];
          if (j['document_no'] != null && curDoc != null && curDoc != j['document_no']) {
            return _err(409, 'document_locked', 'this record is already bound to an official invoice');
          }
          final base = j.remove('base_updated_at') as String?;
          if (base != null) {
            final baseAt = DateTime.tryParse(base);
            if (baseAt == null) return _err(400, 'bad_request', 'base_updated_at must be an RFC3339 timestamp');
            if (DateTime.parse(u.expenses[idx]['updated_at'] as String).isAfter(baseAt)) {
              return _err(409, 'conflict', 'expense was modified elsewhere', {'current': u.expenses[idx]});
            }
          }
          u.expenses[idx] = {
            ...u.expenses[idx],
            ...j,
            'id': id,
            'category_name': _catName(j['category_id']),
            'updated_at': _stamp(),
          };
          u.expenses[idx]['has_official_invoice'] = u.expenses[idx]['document_no'] != null;
          return _json(200, u.expenses[idx]);
        }
        if (m == 'DELETE') {
          u.expenses.removeAt(idx);
          return _json(204, null);
        }
      } else if (m == 'POST') {
        final n = RegExp('name="file"').allMatches(body).length;
        final ids = u.expenses[idx]['image_ids'] as List;
        final added = [for (var i = 0; i < n; i++) ++_seq];
        ids.addAll(added);
        return _json(201, {'image_ids': added});
      } else if (m == 'DELETE') {
        (u.expenses[idx]['image_ids'] as List).remove(int.parse(em[3]!));
        return _json(204, null);
      }
    }
    if (path == '/inbound-settings' && m == 'GET') return _json(200, {'notify_failures': u.notifyFailures});
    if (path == '/inbound-settings' && m == 'PUT') {
      final v = j['notify_failures'];
      if (v is! bool) return _err(400, 'bad_request', 'notify_failures is required');
      u.notifyFailures = v;
      return _json(200, {'notify_failures': v});
    }
    if (path.startsWith('/inbound-address')) {
      // Profil bazlı: ?profile_uid= (yoksa varsayılan/ilk profil). Başkasının/olmayan profil 404.
      final puid = req.url.queryParameters['profile_uid'];
      Map<String, dynamic>? prof;
      if (puid != null && puid.isNotEmpty) {
        prof = u.profiles.where((p) => p['client_uid'] == puid).firstOrNull;
        if (prof == null) return _err(404, 'profile_not_found', 'profile not found');
      } else {
        prof = _ensureDefaultProfile(u);
      }
      inboundRequests.add('$m $path ${prof['client_uid']}');
      final ib = u.inboundFor(prof['client_uid'] as String);
      if (path == '/inbound-address' && (m == 'GET' || m == 'PUT')) return _json(200, _inbound(ib, prof));
      if (path == '/inbound-address/rotate' && m == 'POST') {
        ib.alias = 'rotated${++_seq}x9k2m4q7p1w8';
        ib.lastReceivedAt = null;
        ib.paused = false;
        ib.confirmation = null;
        return _json(200, _inbound(ib, prof));
      }
      if ((path == '/inbound-address/pause' || path == '/inbound-address/resume') && m == 'POST') {
        ib.paused = path.endsWith('/pause');
        return _json(200, _inbound(ib, prof));
      }
      if (path == '/inbound-address/confirmation' && m == 'GET') {
        confirmationPolls++;
        return ib.confirmation == null ? _json(204, null) : _json(200, ib.confirmation);
      }
      if (path == '/inbound-address/history' && m == 'GET') {
        historyPolls++;
        return _json(200, {'enabled': inboundEnabled, 'items': inboundEnabled ? ib.history : <Map<String, dynamic>>[]});
      }
    }
    return _err(404, 'not_found', 'no route $m $path');
  }

  Map<String, dynamic> _inbound(FakeInbound ib, Map<String, dynamic> prof) => inboundEnabled
      ? {
          'enabled': true,
          'address': '${ib.alias}@fis.test',
          'profile_id': prof['id'],
          'profile_uid': prof['client_uid'],
          'profile_name': prof['name'],
          if (ib.lastReceivedAt != null) 'last_received_at': ib.lastReceivedAt,
          if (ib.lastStatus != null) 'last_status': ib.lastStatus,
          if (ib.paused) 'paused': true,
        }
      : {'enabled': false};

  Map<String, dynamic> _ensureDefaultProfile(FakeUser u) {
    if (u.profiles.isEmpty) u.profiles.add({'id': ++_seq, 'name': 'Kişisel', 'client_uid': 'srv-default-${u.id}'});
    return u.profiles.first;
  }

  bool _nameTaken(FakeUser u, String name, int? exceptId) {
    final key = profileNameKey(name);
    return u.profiles.any((p) => p['id'] != exceptId && profileNameKey(p['name'] as String? ?? '') == key);
  }

  String _catName(Object? id) =>
      categories.where((c) => c['id'] == id).map((c) => c['name'] as String).firstOrNull ?? 'Diğer';

  Map<String, dynamic> _newExpense(FakeUser u, Map<String, dynamic> j, int profileId) {
    final e = {
      'id': ++_seq,
      'merchant': j['merchant'],
      'amount': j['amount'],
      'date': j['date'],
      'category_id': j['category_id'],
      'category_name': _catName(j['category_id']),
      'note': j['note'] ?? '',
      'items': j['items'] ?? [],
      'image_ids': <int>[],
      'profile_id': profileId,
      'client_uid': j['client_uid'] ?? 'srv-${++_seq}',
      'recurring_day': j['recurring_day'] ?? 0,
      'recurring_remind': j['recurring_remind'] ?? true,
      'recurring_kind': j['recurring_kind'] ?? 'fixed',
      'recurring_estimate': j['recurring_estimate'] ?? 0,
      'ocr_engine': j['ocr_engine'],
      'document_no': j['document_no'],
      'order_id': j['order_id'],
      'has_official_invoice': j['document_no'] != null,
      'updated_at': _stamp(),
    };
    u.expenses.add(e);
    return e;
  }

  /// Sunucudaki akıllı birleştirme kararı: Dart `decideMerge` (Go `DecideMerge` ikizi) hesaptaki fişlere uygulanır.
  ({String action, Map<String, dynamic>? target, String code}) _decide(FakeUser u, Map<String, dynamic> j, String? uid) {
    if (j['document_no'] == null && j['order_id'] == null) return (action: kMergeCreate, target: null, code: '');
    final pool = [for (final x in u.expenses) if (uid == null || x['client_uid'] != uid) x];
    final dec = decideMerge(
      MergeDoc(
        merchant: '${j['merchant'] ?? ''}',
        amountCents: (((j['amount'] as num?) ?? 0) * 100).round(),
        date: '${j['date'] ?? ''}',
        documentNo: (j['document_no'] as String?) ?? '',
        orderId: (j['order_id'] as String?) ?? '',
        items: [for (final i in (j['items'] as List?) ?? const []) '${(i as Map)['name']}'],
      ),
      [
        for (final x in pool)
          MergeDoc(
            id: x['id'] as int,
            merchant: '${x['merchant']}',
            amountCents: (((x['amount'] as num)) * 100).round(),
            date: '${x['date']}',
            documentNo: (x['document_no'] as String?) ?? '',
            orderId: (x['order_id'] as String?) ?? '',
            items: [for (final i in (x['items'] as List?) ?? const []) '${(i as Map)['name']}'],
          ),
      ],
    );
    final target = dec.action == kMergeCreate ? null : pool.where((x) => x['id'] == dec.targetId).firstOrNull;
    if (target == null) return (action: kMergeCreate, target: null, code: '');
    final byDoc = j['document_no'] != null && target['document_no'] == j['document_no'];
    return (action: dec.action, target: target, code: byDoc ? 'duplicate_document' : 'duplicate_order');
  }

  Map<String, dynamic> _applyMerge(FakeUser u, Map<String, dynamic> target, Map<String, dynamic> j) {
    final idx = u.expenses.indexWhere((x) => x['id'] == target['id']);
    final t = u.expenses[idx];
    t['document_no'] = j['document_no'];
    t['order_id'] ??= j['order_id'];
    t['amount'] = j['amount'];
    t['ocr_engine'] ??= j['ocr_engine'];
    if ((t['items'] as List).isEmpty) t['items'] = j['items'] ?? [];
    t['has_official_invoice'] = true;
    t['updated_at'] = _stamp();
    return t;
  }
}

class FakeUser {
  FakeUser(this.id, this.email, this.password, this.name, {this.verified = true});
  final int id;
  final String email;
  final String password;
  final String name;
  bool verified;
  final List<String> sessions = [];
  final List<Map<String, dynamic>> profiles = [];
  final List<Map<String, dynamic>> expenses = [];
  final List<Map<String, dynamic>> budgets = [];

  /// E-posta aktarımı, PROFİL bazlı (sunucu `inbound_aliases` / `forwarding_confirmations` / `inbound_history`
  /// karşılığı; anahtar = profil client_uid). Aşağıdaki kısayollar VARSAYILAN (ilk) profilin durumudur.
  final Map<String, FakeInbound> inboundByProfile = {};

  /// Kullanıcı düzeyi `inbound_settings.notify_failures`.
  bool notifyFailures = true;

  String get _defaultUid => profiles.isEmpty ? 'srv-default-$id' : profiles.first['client_uid'] as String;

  FakeInbound inboundFor(String profileUid) => inboundByProfile.putIfAbsent(
    profileUid,
    () => FakeInbound(profileUid == _defaultUid ? 'k3j9x2m4q7p1w8zt' : 'p${inboundByProfile.length}q7m2k9x4w8zt'),
  );

  FakeInbound get _def => inboundFor(_defaultUid);
  String get alias => _def.alias;
  set alias(String v) => _def.alias = v;
  bool get inboundPaused => _def.paused;
  set inboundPaused(bool v) => _def.paused = v;
  String? get lastReceivedAt => _def.lastReceivedAt;
  set lastReceivedAt(String? v) => _def.lastReceivedAt = v;
  String? get lastStatus => _def.lastStatus;
  set lastStatus(String? v) => _def.lastStatus = v;
  Map<String, dynamic>? get confirmation => _def.confirmation;
  set confirmation(Map<String, dynamic>? v) => _def.confirmation = v;

  /// `GET /inbound-address/history` satırları (yeniden eskiye): {id, source, from, subject, received_at, status, reason, expense_id}.
  List<Map<String, dynamic>> get inboundHistory => _def.history;
  set inboundHistory(List<Map<String, dynamic>> v) => _def.history = v;
}

/// Bir profilin e-posta aktarım durumu.
class FakeInbound {
  FakeInbound(this.alias);
  String alias;
  bool paused = false;
  String? lastReceivedAt;
  String? lastStatus;
  Map<String, dynamic>? confirmation;
  List<Map<String, dynamic>> history = [];
}

class MemPrefs implements DeletablePrefsStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

class FakeConnectivity implements ConnectivityMonitor {
  final _ctrl = StreamController<bool>.broadcast();
  @override
  Stream<bool> get onChanged => _ctrl.stream;
  bool online = true;
  @override
  Future<bool> isOnline() async => online;
  void emit(bool online) => _ctrl.add(online);
}

class FakeDevice implements DeviceInfoProvider {
  @override
  Future<DeviceInfo> info() async => (name: 'Test Phone', platform: 'android');
}

class Harness {
  Harness._(this.backend, this.prefs, this.local, this.connectivity, this.app, this.notifier, this.widget);
  final FakeBackend backend;
  final MemPrefs prefs;
  final MemoryLocalStore local;
  final FakeConnectivity connectivity;
  final AppState app;
  final FakeNotifier notifier;
  final FakeWidgetSync widget;

  factory Harness({
    FakeBackend? backend,
    MemPrefs? prefs,
    MemoryLocalStore? local,
    OcrEngine? onDeviceOcr,
    OcrMode Function()? ocrMode,
    DateTime Function()? clock,
  }) {
    final notifier = FakeNotifier();
    final widget = FakeWidgetSync();
    final b = backend ?? FakeBackend();
    final p = prefs ?? MemPrefs();
    final l = local ?? MemoryLocalStore();
    final c = FakeConnectivity();
    final api = ApiClient(client: b.client, device: FakeDevice(), authBase: 'http://fake-auth', expenseBase: 'http://fake-expense');
    final app = AppState(
      api: api,
      store: p,
      local: l,
      connectivity: c,
      backgroundInterval: const Duration(hours: 1),
      onDeviceOcr: onDeviceOcr,
      ocrMode: ocrMode,
      clock: clock,
      notifier: notifier,
      widgetSync: widget,
    );
    return Harness._(b, p, l, c, app, notifier, widget);
  }

  /// Hesabı sunucuda hazırlar ve giriş yapar.
  Future<void> signIn(String email, {String password = 'Passw0rd1'}) async {
    if (!backend._users.containsKey(email)) backend.addUser(email, password);
    await app.login(email, password);
  }

  /// Ağdaki bekleyen mikro-görevlerin (zamanlayıcısız) bitmesi için.
  Future<void> settle([int times = 20]) async {
    for (var i = 0; i < times; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }
}

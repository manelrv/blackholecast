import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, visibleForTesting;

/// Asks Windows whether [der] (a server's leaf certificate) is valid for
/// [host] as a TLS server: 0 when it is, else the Windows error (never 0 for
/// a refusal). May throw; a throw is a refusal.
typedef CertificateVerifier = int Function(Uint8List der, String host);

/// Windows installs the roots it trusts lazily, when CryptoAPI builds a chain
/// (Windows Update "AuthRoot"); Dart's TLS only reads the stores and never
/// triggers that, so on a fresh Windows a server whose root is not installed
/// yet fails with `CERTIFICATE_VERIFY_FAILED`. The fallback: when Dart
/// rejects a certificate, ask Windows to build and verify the chain for that
/// exact host, which also lets it fetch the missing root and intermediates;
/// accept only if Windows says the chain is valid for the host as a TLS
/// server. There is no other way through: no bypass, no user override, no
/// other platform.
///
/// The check blocks the isolate that connects (the callback is synchronous),
/// so the decision for a host and certificate is remembered ([verdictCache])
/// and Windows is asked again only after it expires: one host blocks at most
/// once per window, not once per connection.
///
/// The callback [HttpClient.badCertificateCallback] expects. [windows],
/// [verify], [now] and [log] replace the platform, the Windows call, the
/// clock and the log in tests.
bool Function(X509Certificate, String, int) windowsTlsCallback({
  bool? windows,
  CertificateVerifier verify = windowsCertificateError,
  DateTime Function()? now,
  void Function(String message)? log,
}) {
  final isWindows = windows ?? defaultTargetPlatform == TargetPlatform.windows;
  final clock = now ?? DateTime.now;
  final write = log ?? debugPrint;
  final verdicts = _Verdicts(clock);
  return (cert, host, port) {
    if (!isWindows) return false;
    final Uint8List der;
    final String key;
    try {
      der = cert.der;
      key = '$host ${sha256.convert(der)}';
    } catch (_) {
      return false;
    }
    final known = verdicts.lookup(key);
    if (known != null) return known;
    var accepted = false;
    try {
      final error = verify(der, host);
      accepted = error == 0;
      if (!accepted) {
        write(
          'Windows TLS fallback refused $host (0x${error.toRadixString(16)})',
        );
      }
    } catch (e) {
      write('Windows TLS fallback failed for $host (${e.runtimeType})');
    }
    DateTime? end;
    try {
      end = cert.endValidity;
    } catch (_) {
      end = null; // unknown expiry: an acceptance is not remembered
    }
    verdicts.store(key, accepted, notAfter: end);
    return accepted;
  };
}

/// How many decisions are kept, and for how long: a refusal only a minute (a
/// download that failed because the network was down must not stay refused),
/// an acceptance an hour and never past the certificate's end of validity
/// (a certificate that expires or is replaced is asked about again; one whose
/// expiry is unknown or past is not remembered). The oldest go first.
const _verdictCapacity = 256;
const _acceptedFor = Duration(hours: 1);
const _refusedFor = Duration(minutes: 1);

class _Verdicts {
  _Verdicts(this._now);

  final DateTime Function() _now;
  final _entries = <String, (bool, DateTime)>{};

  bool? lookup(String key) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (!_now().isBefore(entry.$2)) {
      _entries.remove(key);
      return null;
    }
    return entry.$1;
  }

  void store(String key, bool accepted, {DateTime? notAfter}) {
    _entries.remove(key);
    final now = _now();
    var until = now.add(accepted ? _acceptedFor : _refusedFor);
    if (accepted) {
      if (notAfter == null || !notAfter.isAfter(now)) return;
      if (notAfter.isBefore(until)) until = notAfter;
    }
    _entries[key] = (accepted, until);
    while (_entries.length > _verdictCapacity) {
      _entries.remove(_entries.keys.first);
    }
  }
}

/// The number of decisions [windowsTlsCallback] keeps, for tests.
@visibleForTesting
const verdictCapacity = _verdictCapacity;

const _x509AsnEncoding = 0x1;
const _pkcs7AsnEncoding = 0x10000;
const _authTypeServer = 2;
const _urlRetrievalTimeoutMs = 5000;
// CERT_CHAIN_POLICY_SSL is the policy "OID" 4, passed as a pointer value.
const _policySsl = 4;
// szOID_PKIX_KP_SERVER_AUTH: a chain restricted to client auth is no TLS
// server chain.
const _serverAuthOid = '1.3.6.1.5.5.7.3.1';
// A refusal whose Windows error is unknown (the API failed without one).
const _unknownError = 0xFFFFFFFF;

// Struct sizes on 64-bit Windows (x64 and ARM64, the only targets).
const _chainParaSize = 96;
const _chainParaUsedSize = 80; // up to pftCacheResync
const _sslParaSize = 24;
const _policyParaSize = 16;
const _policyStatusSize = 24;

typedef _CreateContextC = Pointer<Void> Function(
  Uint32,
  Pointer<Uint8>,
  Uint32,
);
typedef _CreateContext = Pointer<Void> Function(int, Pointer<Uint8>, int);
typedef _GetChainC = Int32 Function(
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Uint8>,
  Uint32,
  Pointer<Void>,
  Pointer<Pointer<Void>>,
);
typedef _GetChain = int Function(
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Uint8>,
  int,
  Pointer<Void>,
  Pointer<Pointer<Void>>,
);
typedef _VerifyPolicyC = Int32 Function(
  IntPtr,
  Pointer<Void>,
  Pointer<Uint8>,
  Pointer<Uint8>,
);
typedef _VerifyPolicy = int Function(
  int,
  Pointer<Void>,
  Pointer<Uint8>,
  Pointer<Uint8>,
);
typedef _FreeContextC = Int32 Function(Pointer<Void>);
typedef _FreeContext = int Function(Pointer<Void>);
typedef _FreeChainC = Void Function(Pointer<Void>);
typedef _FreeChain = void Function(Pointer<Void>);
typedef _LastErrorC = Uint32 Function();
typedef _LastError = int Function();

/// The functions of crypt32 and kernel32 this needs, bound once per isolate
/// and kept for its life (the libraries stay loaded, as the process keeps them
/// anyway).
class _Native {
  _Native._(DynamicLibrary crypt32, DynamicLibrary kernel32)
    : create = crypt32.lookupFunction<_CreateContextC, _CreateContext>(
        'CertCreateCertificateContext',
      ),
      getChain = crypt32.lookupFunction<_GetChainC, _GetChain>(
        'CertGetCertificateChain',
      ),
      verify = crypt32.lookupFunction<_VerifyPolicyC, _VerifyPolicy>(
        'CertVerifyCertificateChainPolicy',
      ),
      freeContext = crypt32.lookupFunction<_FreeContextC, _FreeContext>(
        'CertFreeCertificateContext',
      ),
      freeChain = crypt32.lookupFunction<_FreeChainC, _FreeChain>(
        'CertFreeCertificateChain',
      ),
      lastError = kernel32.lookupFunction<_LastErrorC, _LastError>(
        'GetLastError',
      );

  static final _Native instance = _Native._(
    DynamicLibrary.open('crypt32.dll'),
    DynamicLibrary.open('kernel32.dll'),
  );

  final _CreateContext create;
  final _GetChain getChain;
  final _VerifyPolicy verify;
  final _FreeContext freeContext;
  final _FreeChain freeChain;
  final _LastError lastError;
}

/// Whether Windows accepts [der] for [host] as a TLS server; see
/// [windowsCertificateError].
bool windowsTrustsServerCertificate(Uint8List der, String host) =>
    windowsCertificateError(der, host) == 0;

/// The real [CertificateVerifier]: `CertGetCertificateChain` builds the chain
/// (fetching missing intermediates and roots) for the server-auth usage, and
/// `CertVerifyCertificateChainPolicy` with the SSL policy checks it for [host]
/// as a server. 0 is valid; anything else is the policy's error or, when an
/// API itself failed, `GetLastError` (0xFFFFFFFF when there was none).
///
/// Revocation is not checked (flags 0), like Dart's own verification: it
/// would send every host to a CRL or OCSP server and can stall on a slow one,
/// and this runs only for a certificate Dart has already refused. Fetching
/// is bounded to [_urlRetrievalTimeoutMs] per URL. Windows only (anywhere
/// else it refuses without loading anything); every native resource is freed.
int windowsCertificateError(Uint8List der, String host) {
  if (!Platform.isWindows || der.isEmpty || host.isEmpty) return _unknownError;
  final allocated = <Pointer>[];
  Pointer<Void> certContext = nullptr;
  Pointer<Void> chainContext = nullptr;
  _Native? native;
  try {
    native = _Native.instance;
    int apiError() {
      final e = native!.lastError();
      return e == 0 ? _unknownError : e;
    }

    final bytes = calloc<Uint8>(der.length);
    allocated.add(bytes);
    bytes.asTypedList(der.length).setAll(0, der);
    certContext = native.create(
      _x509AsnEncoding | _pkcs7AsnEncoding,
      bytes,
      der.length,
    );
    if (certContext == nullptr) return apiError();

    // CERT_CHAIN_PARA: cbSize at 0; RequestedUsage at 8 (dwType AND = 0,
    // then CERT_ENHKEY_USAGE: count at 16, OID array at 24) asks for
    // server auth only; dwUrlRetrievalTimeout at 56; the rest 0.
    final oid = _serverAuthOid.toNativeUtf8();
    allocated.add(oid);
    final oids = calloc<Pointer<Utf8>>();
    allocated.add(oids);
    oids.value = oid;
    final chainPara = calloc<Uint8>(_chainParaSize);
    allocated.add(chainPara);
    chainPara.cast<Uint32>().value = _chainParaUsedSize;
    (chainPara + 16).cast<Uint32>().value = 1;
    (chainPara + 24).cast<IntPtr>().value = oids.address;
    (chainPara + 56).cast<Uint32>().value = _urlRetrievalTimeoutMs;
    final chainOut = calloc<Pointer<Void>>();
    allocated.add(chainOut);
    final built = native.getChain(
      nullptr,
      certContext,
      nullptr,
      nullptr,
      chainPara,
      0,
      nullptr,
      chainOut,
    );
    if (built == 0) return apiError();
    chainContext = chainOut.value;
    if (chainContext == nullptr) return _unknownError;

    // SSL_EXTRA_CERT_CHAIN_POLICY_PARA: cbSize 0, dwAuthType 4, fdwChecks 8,
    // pwszServerName 16.
    final name = host.toNativeUtf16();
    allocated.add(name);
    final sslPara = calloc<Uint8>(_sslParaSize);
    allocated.add(sslPara);
    sslPara.cast<Uint32>().value = _sslParaSize;
    (sslPara + 4).cast<Uint32>().value = _authTypeServer;
    (sslPara + 16).cast<IntPtr>().value = name.address;
    // CERT_CHAIN_POLICY_PARA: cbSize 0, dwFlags 4, pvExtraPolicyPara 8.
    final policyPara = calloc<Uint8>(_policyParaSize);
    allocated.add(policyPara);
    policyPara.cast<Uint32>().value = _policyParaSize;
    (policyPara + 8).cast<IntPtr>().value = sslPara.address;
    // CERT_CHAIN_POLICY_STATUS: cbSize 0, dwError 4.
    final status = calloc<Uint8>(_policyStatusSize);
    allocated.add(status);
    status.cast<Uint32>().value = _policyStatusSize;

    final ok = native.verify(_policySsl, chainContext, policyPara, status);
    if (ok == 0) return apiError();
    return (status + 4).cast<Uint32>().value;
  } catch (_) {
    return _unknownError;
  } finally {
    if (chainContext != nullptr) native?.freeChain(chainContext);
    if (certContext != nullptr) native?.freeContext(certContext);
    for (final p in allocated) {
      calloc.free(p);
    }
  }
}

/// Makes every [HttpClient] created in this isolate ask [callback] about a
/// certificate Dart rejects, and keeps it there: a package that assigns
/// `badCertificateCallback` itself (background_downloader's desktop engine
/// sets it to null) cannot replace it, which is why the client is wrapped.
/// [HttpOverrides.global] belongs to one isolate, so every isolate that makes
/// HTTPS requests installs its own.
class WindowsTlsOverrides extends HttpOverrides {
  WindowsTlsOverrides(this._callback);

  final bool Function(X509Certificate, String, int) _callback;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final inner = super.createHttpClient(context);
    inner.badCertificateCallback = _callback;
    return _PinnedCallbackClient(inner);
  }
}

/// Installs [WindowsTlsOverrides] as [HttpOverrides.global] on Windows, once
/// per isolate; does nothing elsewhere. [callback] replaces the Windows
/// check in tests.
void installWindowsTlsFallback({
  bool? windows,
  bool Function(X509Certificate, String, int)? callback,
}) {
  final isWindows = windows ?? defaultTargetPlatform == TargetPlatform.windows;
  if (!isWindows || HttpOverrides.current is WindowsTlsOverrides) return;
  HttpOverrides.global = WindowsTlsOverrides(
    callback ?? windowsTlsCallback(windows: true),
  );
}

/// Forwards everything to [_inner] and ignores `badCertificateCallback`
/// assignments (the one installed by [WindowsTlsOverrides] stays).
class _PinnedCallbackClient implements HttpClient {
  _PinnedCallbackClient(this._inner);

  final HttpClient _inner;

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) {}

  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;
  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;
  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;
  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => _inner.maxConnectionsPerHost = value;
  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => _inner.authenticate = f;
  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => _inner.authenticateProxy = f;
  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => _inner.connectionFactory = f;
  @override
  set findProxy(String Function(Uri url)? f) => _inner.findProxy = f;
  @override
  set keyLog(Function(String line)? callback) => _inner.keyLog = callback;

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addCredentials(url, realm, credentials);
  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addProxyCredentials(host, port, realm, credentials);
  @override
  void close({bool force = false}) => _inner.close(force: force);

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => _inner.open(method, host, port, path);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _inner.openUrl(method, url);
  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _inner.get(host, port, path);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => _inner.getUrl(url);
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _inner.post(host, port, path);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => _inner.postUrl(url);
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _inner.put(host, port, path);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => _inner.putUrl(url);
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _inner.delete(host, port, path);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => _inner.deleteUrl(url);
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _inner.patch(host, port, path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => _inner.patchUrl(url);
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _inner.head(host, port, path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => _inner.headUrl(url);
}

/// Test hook: the wrapper installed by [WindowsTlsOverrides].
@visibleForTesting
bool isPinnedCallbackClient(HttpClient client) =>
    client is _PinnedCallbackClient;

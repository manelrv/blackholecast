import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;

/// Asks Windows whether [der] (a server's leaf certificate) is valid for
/// [host]. Never throws; false is the answer to anything unexpected.
typedef CertificateVerifier = bool Function(Uint8List der, String host);

/// Windows installs the roots it trusts lazily, when CryptoAPI builds a chain
/// (Windows Update "AuthRoot"); Dart's TLS only reads the store and never
/// triggers that, so on a fresh Windows a server whose root is not installed
/// yet fails with `CERTIFICATE_VERIFY_FAILED`. The fallback: when Dart
/// rejects a certificate, ask Windows to build and verify the chain for that
/// exact host, which also lets it fetch the missing root and intermediates;
/// accept only if Windows says the chain is valid for the host. There is no
/// other way through: no bypass, no user override, no other platform.
///
/// The callback [HttpClient.badCertificateCallback] expects. [windows] and
/// [verify] replace the platform and the Windows call in tests.
bool Function(X509Certificate, String, int) windowsTlsCallback({
  bool? windows,
  CertificateVerifier verify = windowsTrustsServerCertificate,
}) {
  final isWindows = windows ?? defaultTargetPlatform == TargetPlatform.windows;
  return (cert, host, port) {
    if (!isWindows) return false;
    try {
      return verify(cert.der, host);
    } catch (_) {
      return false;
    }
  };
}

const _x509AsnEncoding = 0x1;
const _pkcs7AsnEncoding = 0x10000;
const _authTypeServer = 2;
const _urlRetrievalTimeoutMs = 5000;
// CERT_CHAIN_POLICY_SSL is the policy "OID" 4, passed as a pointer value.
const _policySsl = 4;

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
typedef _FreeC = Void Function(Pointer<Void>);
typedef _Free = void Function(Pointer<Void>);

/// The real [CertificateVerifier]: `CertGetCertificateChain` builds the chain
/// (fetching missing intermediates and roots), `CertVerifyCertificateChainPolicy`
/// with the SSL policy checks it for [host] as a server.
///
/// Revocation is not checked (flags 0), like Dart's own verification: it
/// would send every host to a CRL or OCSP server and can stall on a slow one,
/// and this runs only for a certificate Dart has already refused. Fetching
/// is bounded to [_urlRetrievalTimeoutMs] per URL. Windows only; any failure
/// is false.
bool windowsTrustsServerCertificate(Uint8List der, String host) {
  if (der.isEmpty || host.isEmpty) return false;
  final allocated = <Pointer>[];
  Pointer<Void> certContext = nullptr;
  Pointer<Void> chainContext = nullptr;
  _Free? freeContext;
  _Free? freeChain;
  try {
    final lib = DynamicLibrary.open('crypt32.dll');
    final create = lib.lookupFunction<_CreateContextC, _CreateContext>(
      'CertCreateCertificateContext',
    );
    final getChain = lib.lookupFunction<_GetChainC, _GetChain>(
      'CertGetCertificateChain',
    );
    final verify = lib.lookupFunction<_VerifyPolicyC, _VerifyPolicy>(
      'CertVerifyCertificateChainPolicy',
    );
    freeContext = lib.lookupFunction<_FreeC, _Free>(
      'CertFreeCertificateContext',
    );
    freeChain = lib.lookupFunction<_FreeC, _Free>('CertFreeCertificateChain');

    final bytes = calloc<Uint8>(der.length);
    allocated.add(bytes);
    bytes.asTypedList(der.length).setAll(0, der);
    certContext = create(
      _x509AsnEncoding | _pkcs7AsnEncoding,
      bytes,
      der.length,
    );
    if (certContext == nullptr) return false;

    // CERT_CHAIN_PARA: cbSize at 0, dwUrlRetrievalTimeout at 56; the rest 0
    // (no usage or issuance policy restriction: the SSL policy checks those).
    final chainPara = calloc<Uint8>(_chainParaSize);
    allocated.add(chainPara);
    chainPara.cast<Uint32>().value = _chainParaUsedSize;
    (chainPara + 56).cast<Uint32>().value = _urlRetrievalTimeoutMs;
    final chainOut = calloc<Pointer<Void>>();
    allocated.add(chainOut);
    final built = getChain(
      nullptr,
      certContext,
      nullptr,
      nullptr,
      chainPara,
      0,
      nullptr,
      chainOut,
    );
    if (built == 0) return false;
    chainContext = chainOut.value;
    if (chainContext == nullptr) return false;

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

    final ok = verify(_policySsl, chainContext, policyPara, status);
    return ok != 0 && (status + 4).cast<Uint32>().value == 0;
  } catch (_) {
    return false;
  } finally {
    if (chainContext != nullptr) freeChain?.call(chainContext);
    if (certContext != nullptr) freeContext?.call(certContext);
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

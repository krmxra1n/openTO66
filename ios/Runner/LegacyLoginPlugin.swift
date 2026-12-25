import Flutter
import UIKit
import WebKit

/// `dev.opento66/legacy_login`: iOS 15.4 öncesi cihazlar için giriş penceresi.
///
/// iOS 15.4 ile gelen `structuredClone`, `at`, `randomUUID` ve CSS `@layer`
/// özelliklerini kullanan giriş sayfaları eski sürümde bomboş kalır.
/// ASWebAuthenticationSession'a kod eklenemediğinden sayfa burada, eksikleri
/// tamamlayan [patch] ile açılır. Yeni sürümlerde bu yol hiç kullanılmaz.
///
/// Şifre yalnızca giriş sayfasının kendisine yazılır: form içeriği okunmaz, URL ve
/// yetkilendirme kodu loglanmaz, çerezler pencere kapanınca silinir.
final class LegacyLoginPlugin: NSObject {
  private static var active: LegacyLoginViewController?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "dev.opento66/legacy_login", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isNeeded":
        if #available(iOS 15.4, *) { result(false) } else { result(true) }
      case "authorize":
        guard let args = call.arguments as? [String: Any],
          let url = (args["url"] as? String).flatMap(URL.init(string:)), url.scheme == "https",
          let scheme = args["callbackScheme"] as? String, !scheme.isEmpty
        else {
          result(FlutterError(code: "BAD_ARGS", message: "Giriş adresi geçersiz.", details: nil))
          return
        }
        authorize(url, callbackScheme: scheme, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func authorize(_ url: URL, callbackScheme: String, result: @escaping FlutterResult) {
    guard active == nil, let presenter = topViewController() else {
      result(FlutterError(code: "UNAVAILABLE", message: "Giriş penceresi açılamadı.", details: nil))
      return
    }
    let login = LegacyLoginViewController(url: url, callbackScheme: callbackScheme) { callback in
      active = nil
      if let callback {
        result(callback.absoluteString)
      } else {
        result(FlutterError(code: "CANCELED", message: "Giriş iptal edildi.", details: nil))
      }
    }
    active = login
    let navigation = UINavigationController(rootViewController: login)
    // Yanlışlıkla kaydırınca yazılanlar kaybolmasın; kapatma düğmesi vardır.
    navigation.isModalInPresentation = true
    presenter.present(navigation, animated: true)
  }

  private static func topViewController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
    var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }
}

private final class LegacyLoginViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
  private let startURL: URL
  private let callbackScheme: String
  private var completion: ((URL?) -> Void)?
  private var webView: WKWebView!
  private let spinner = UIActivityIndicatorView(style: .large)

  init(url: URL, callbackScheme: String, completion: @escaping (URL?) -> Void) {
    startURL = url
    self.callbackScheme = callbackScheme.lowercased()
    self.completion = completion
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmaz") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    title = startURL.host
    navigationItem.leftBarButtonItem = UIBarButtonItem(
      title: "Vazgeç", style: .plain, target: self, action: #selector(cancel))

    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.userContentController.addUserScript(
      WKUserScript(source: Self.patch, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    webView = WKWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.allowsBackForwardNavigationGestures = true

    for subview in [webView!, spinner] as [UIView] {
      subview.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(subview)
    }
    let safe = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      webView.topAnchor.constraint(equalTo: safe.topAnchor),
      webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      webView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
      spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])
    spinner.startAnimating()
    webView.load(URLRequest(url: startURL))
  }

  @objc private func cancel() { finish(nil) }

  private func finish(_ callback: URL?) {
    guard let completion else { return }
    self.completion = nil
    webView.stopLoading()
    dismiss(animated: true) { completion(callback) }
  }

  private func isCallback(_ url: URL?) -> Bool { url?.scheme?.lowercased() == callbackScheme }

  // MARK: - WKNavigationDelegate

  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    let url = navigationAction.request.url
    if isCallback(url) {
      decisionHandler(.cancel)
      finish(url)
      return
    }
    let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
    // Ana sayfa yalnızca şifreli bağlantıyla açılır.
    decisionHandler(!isMainFrame || url?.scheme?.lowercased() == "https" ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    // Kullanıcı şifresini hangi siteye yazdığını görsün.
    title = webView.url?.host
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { spinner.stopAnimating() }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    showFailure(error)
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
  ) {
    // Sunucu yönlendirmesi özel şemaya gittiğinde bazı sürümler hata olarak bildirir.
    let failing = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL
    if isCallback(failing) { finish(failing) } else { showFailure(error) }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

  private func showFailure(_ error: Error) {
    let error = error as NSError
    let isCancelled = error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
    let isPolicyInterruption = error.domain == "WebKitErrorDomain" && error.code == 102
    guard completion != nil, !isCancelled, !isPolicyInterruption, presentedViewController == nil else { return }
    spinner.stopAnimating()
    let alert = UIAlertController(
      title: "Giriş sayfası açılamadı", message: "İnternet bağlantınızı kontrol edip yeniden deneyin.",
      preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { [weak self] _ in self?.finish(nil) })
    alert.addAction(UIAlertAction(title: "Yeniden dene", style: .default) { [weak self] _ in
      guard let self else { return }
      self.spinner.startAnimating()
      self.webView.load(URLRequest(url: self.startURL))
    })
    present(alert, animated: true)
  }

  // MARK: - WKUIDelegate

  /// Yeni pencerede açılmak istenen bağlantı aynı pencerede açılır.
  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
    return nil
  }

  /// Sayfa betiklerinden önce çalışır; var olan bir özelliğin üzerine yazmaz.
  private static let patch = #"""
(function () {
  'use strict';
  function define(target, name, value) {
    if (!(name in target)) {
      Object.defineProperty(target, name, { value: value, writable: true, configurable: true });
    }
  }

  function at(index) {
    var i = Math.trunc(index) || 0;
    return this[i < 0 ? this.length + i : i];
  }
  define(Array.prototype, 'at', at);
  define(String.prototype, 'at', function (index) {
    var i = Math.trunc(index) || 0;
    return this.charAt(i < 0 ? this.length + i : i) || undefined;
  });
  define(Object, 'hasOwn', function (o, key) { return Object.prototype.hasOwnProperty.call(o, key); });

  define(window, 'structuredClone', function (value) {
    var seen = new Map();
    function copy(v) {
      if (typeof v === 'function' || typeof v === 'symbol') {
        throw new DOMException('Kopyalanamaz', 'DataCloneError');
      }
      if (v === null || typeof v !== 'object') return v;
      if (seen.has(v)) return seen.get(v);
      if (v instanceof Date) return new Date(v.getTime());
      if (v instanceof RegExp) return new RegExp(v.source, v.flags);
      var out = Array.isArray(v) ? [] : v instanceof Map ? new Map() : v instanceof Set ? new Set() : {};
      seen.set(v, out);
      if (v instanceof Map) v.forEach(function (x, k) { out.set(copy(k), copy(x)); });
      else if (v instanceof Set) v.forEach(function (x) { out.add(copy(x)); });
      else Object.keys(v).forEach(function (k) { out[k] = copy(v[k]); });
      return out;
    }
    return copy(value);
  });

  if (window.crypto && window.Crypto) {
    define(Crypto.prototype, 'randomUUID', function () {
      var b = this.getRandomValues(new Uint8Array(16));
      b[6] = (b[6] & 0x0f) | 0x40;
      b[8] = (b[8] & 0x3f) | 0x80;
      var hex = Array.from(b, function (x) { return ('0' + x.toString(16)).slice(-2); }).join('');
      return hex.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, '$1-$2-$3-$4-$5');
    });
  }

  // CSS @layer: sayfa bütün stillerini insertRule ile katmanlara yazar; eski
  // WebKit bu kuralları reddeder ve sayfa stilsiz kalır. Her katmanın içeriği,
  // katman sırasını koruyan ayrı bir <style> öğesine düz kural olarak yazılır.
  if (typeof window.CSSLayerBlockRule === 'undefined') {
    var insertRule = CSSStyleSheet.prototype.insertRule;
    var layers = {};
    var order = [];

    var layerSheet = function (name) {
      if (!layers[name]) {
        var style = document.createElement('style');
        style.setAttribute('data-katman', name);
        layers[name] = style;
        order.push(name);
        var next = document.head.querySelector('style[data-emotion]');
        document.head.insertBefore(style, next);
      }
      return layers[name].sheet;
    };

    // Üst düzey kurallara ayırır; tırnak ve yorum içindeki ayraçlar sayılmaz.
    var split = function (css) {
      var rules = [], depth = 0, start = 0, quote = '';
      for (var i = 0; i < css.length; i++) {
        var c = css[i];
        if (quote) {
          if (c === '\\') i++;
          else if (c === quote) quote = '';
        } else if (c === '"' || c === "'") quote = c;
        else if (c === '/' && css[i + 1] === '*') {
          var end = css.indexOf('*/', i + 2);
          i = end < 0 ? css.length : end + 1;
        } else if (c === '{') depth++;
        else if (c === '}' && --depth === 0) {
          rules.push(css.slice(start, i + 1));
          start = i + 1;
        } else if (c === ';' && depth === 0) start = i + 1;
      }
      return rules;
    };

    CSSStyleSheet.prototype.insertRule = function (rule, index) {
      var match = /^\s*@layer\s+([^{;]+)([{;])/.exec(rule);
      if (!match) return insertRule.call(this, rule, index);
      var names = match[1].split(',').map(function (n) { return n.trim(); });
      if (match[2] === ';') {
        names.forEach(layerSheet);
        return 0;
      }
      var target = layerSheet(names[0]);
      split(rule.slice(rule.indexOf('{') + 1, rule.lastIndexOf('}'))).forEach(function (inner) {
        try { insertRule.call(target, inner, target.cssRules.length); } catch (e) { /* tanınmayan seçici */ }
      });
      return 0;
    };
  }
})();
"""#
}

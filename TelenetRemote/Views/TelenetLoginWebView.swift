import SwiftUI
import WebKit

/// Toont de officiële Telenet TV-website. Je meldt je daar aan met je Telenet-login;
/// zodra de site een `refreshToken` van het Telenet-platform ontvangt, pikt de app dat op.
/// Je wachtwoord passeert nooit langs de app zelf.
struct TelenetLoginWebView: UIViewRepresentable {
    static let startURL = URL(string: "https://www.telenet.tv/")!

    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken) }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "token")
        controller.addUserScript(WKUserScript(source: Self.hookScript,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        // De Telenet TV-site verwijst mobiele browsers door naar de App Store;
        // met een desktop-user-agent krijg je de gewone loginpagina.
        webView.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
        webView.load(URLRequest(url: Self.startURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "token")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onToken: (String) -> Void
        private var delivered = false

        init(onToken: @escaping (String) -> Void) { self.onToken = onToken }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard !delivered, let token = message.body as? String, token.count > 20 else { return }
            delivered = true
            onToken(token)
        }
    }

    /// Luistert mee met fetch/XHR-verkeer en localStorage op zoek naar een refreshToken.
    /// De telenet.tv-site is een Flutter-webapp: die haalt antwoorden binnen als
    /// `arraybuffer`, dus we decoderen ook binaire antwoorden en kijken naar wat de site
    /// zelf verstuurt (het refresh-verzoek bevat het token in de body). Flutter bewaart
    /// instellingen als JSON-strings in localStorage, dus ook ge-escapete varianten tellen.
    private static let hookScript = #"""
    (function () {
      var sent = false;
      var re = /\\?"refreshToken\\?"\s*:\s*\\?"([^"\\]{20,})/;
      function post(t) {
        if (sent) return;
        sent = true;
        try { window.webkit.messageHandlers.token.postMessage(t); } catch (e) {}
      }
      function check(text) {
        try {
          if (!text || typeof text !== 'string') return;
          var m = text.match(re);
          if (m) post(m[1]);
        } catch (e) {}
      }
      var dec = (typeof TextDecoder !== 'undefined') ? new TextDecoder() : null;
      function checkAny(v) {
        try {
          if (v == null) return;
          if (typeof v === 'string') return check(v);
          if (v instanceof ArrayBuffer) { if (dec) check(dec.decode(new Uint8Array(v))); return; }
          if (ArrayBuffer.isView(v)) { if (dec) check(dec.decode(v)); return; }
          if (typeof Blob !== 'undefined' && v instanceof Blob) { v.text().then(check); return; }
          if (typeof v === 'object') check(JSON.stringify(v));
        } catch (e) {}
      }
      // Laat vervangen functies er als native uitzien, zodat de site ze niet weigert.
      function disguise(fn, orig) {
        try {
          var s = Function.prototype.toString.call(orig);
          Object.defineProperty(fn, 'toString', { value: function () { return s; } });
        } catch (e) {}
        return fn;
      }
      var origFetch = window.fetch;
      if (origFetch) {
        window.fetch = disguise(function (input, init) {
          try { if (init && init.body) checkAny(init.body); } catch (e) {}
          return origFetch.apply(this, arguments).then(function (resp) {
            try { resp.clone().arrayBuffer().then(checkAny); } catch (e) {}
            return resp;
          });
        }, origFetch);
      }
      var origSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = disguise(function (body) {
        checkAny(body);
        this.addEventListener('load', function () {
          try {
            if (this.responseType === '' || this.responseType === 'text') check(this.responseText);
            else checkAny(this.response);
          } catch (e) {}
        });
        return origSend.apply(this, arguments);
      }, origSend);
      function scan(store) {
        for (var i = 0; i < store.length; i++) {
          var k = store.key(i), v = store.getItem(k);
          if (/refreshtoken/i.test(k) && !/expir/i.test(k) && v) {
            var t = v.replace(/^"+|"+$/g, '');
            if (/^[^\s"{}\[\]]{20,}$/.test(t)) { post(t); return; }
          }
          check(v);
        }
      }
      setInterval(function () {
        try { scan(localStorage); scan(sessionStorage); } catch (e) {}
      }, 1500);
    })();
    """#
}

import UIKit
import WebKit
import MobileVLCKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = LibraryController()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

final class LibraryController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    private let home = URL(string: "https://ludevelopp.github.io/Lumio/")!
    private var web: WKWebView!
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.035, green: 0.055, blue: 0.086, alpha: 1)
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .default()
        config.userContentController.add(self, name: "lumioPlayer")
        let importer = NativePlaylistImport { [weak self] completion in
            guard let self = self, self.presentedViewController == nil else { completion(false); return }
            let alert = UIAlertController(title: "Import HTTP", message: "Ton fournisseur utilise une connexion non chiffrée. Les identifiants peuvent être interceptés sur le réseau. Continuer uniquement si tu acceptes ce risque.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completion(false) })
            alert.addAction(UIAlertAction(title: "Importer", style: .default) { _ in
                UserDefaults.standard.set(true, forKey: "lumioHTTPImportConsent")
                completion(true)
            })
            self.present(alert, animated: true)
        }
        config.userContentController.addScriptMessageHandler(importer, contentWorld: .page, name: "lumioImport")
        config.userContentController.addScriptMessageHandler(NativeArtwork(), contentWorld: .page, name: "lumioArtwork")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = view.backgroundColor
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        web.load(URLRequest(url: home, cachePolicy: .reloadIgnoringLocalCacheData))
    }
    private func trusted(_ url: URL?) -> Bool {
        guard let u = url else { return false }
        return u.scheme == "https" && u.host == home.host && (u.path == "/Lumio" || u.path.hasPrefix("/Lumio/"))
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        if trusted(navigationAction.request.url) { decisionHandler(.allow); return }
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url, url.scheme == "https" {
            UIApplication.shared.open(url)
        }
        decisionHandler(.cancel)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "lumioPlayer", message.frameInfo.isMainFrame,
              trusted(message.frameInfo.request.url), trusted(web.url),
              let body = message.body as? [String: Any], body["action"] as? String == "play",
              let raw = body["url"] as? String, raw.count < 8192,
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), url.host != nil,
              presentedViewController == nil else { return }
        let title = String((body["title"] as? String ?? "Lumio").prefix(180))
        let openPlayer = { [weak self] in
            guard let self = self, self.presentedViewController == nil else { return }
            let player = NativePlayerController(url: url, title: title)
            player.modalPresentationStyle = .fullScreen
            self.present(player, animated: true)
        }
        if scheme == "http" {
            let warning = UIAlertController(title: "Source HTTP non chiffrée", message: "La connexion et les éventuels identifiants ne seront pas protégés par HTTPS. Utilise de préférence une adresse sécurisée fournie par ton service.", preferredStyle: .alert)
            warning.addAction(UIAlertAction(title: "Annuler", style: .cancel))
            warning.addAction(UIAlertAction(title: "Lire", style: .default) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { openPlayer() }
            })
            present(warning, animated: true)
        } else { openPlayer() }
    }
}

final class NativePlayerController: UIViewController {
    private let source: URL
    private let mediaTitle: String
    private let player = VLCMediaPlayer()
    private let surface = UIView()
    private let status = UILabel()
    private let toggle = UIButton(type: .system)
    private let slider = UISlider()
    private var timer: Timer?
    private var started = Date()
    private var manuallyPaused = false
    private var hasPlayed = false
    private var timedOut = false
    init(url: URL, title: String) {
        source = url
        mediaTitle = title
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let close = UIButton(type: .system)
        close.setTitle("‹ Bibliothèque", for: .normal)
        close.addTarget(self, action: #selector(closePlayer), for: .touchUpInside)
        let title = UILabel()
        title.text = mediaTitle
        title.textColor = .white
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.numberOfLines = 2
        status.text = "Connexion · VLC natif"
        status.textColor = .lightGray
        status.font = .systemFont(ofSize: 13)
        status.numberOfLines = 2
        toggle.setTitle("Pause", for: .normal)
        toggle.addTarget(self, action: #selector(togglePlayback), for: .touchUpInside)
        let retry = UIButton(type: .system)
        retry.setTitle("Réessayer", for: .normal)
        retry.addTarget(self, action: #selector(restart), for: .touchUpInside)
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.addTarget(self, action: #selector(seek), for: .valueChanged)
        let controls = UIStackView(arrangedSubviews: [toggle, retry])
        controls.axis = .horizontal
        controls.distribution = .fillEqually
        let stack = UIStackView(arrangedSubviews: [close, title, surface, status, slider, controls])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.backgroundColor = .black
        surface.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            surface.heightAnchor.constraint(greaterThanOrEqualToConstant: 80)
        ])
        player.drawable = surface
        restart()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
    }
    @objc private func restart() {
        player.stop()
        player.media = VLCMedia(url: source)
        started = Date()
        manuallyPaused = false
        hasPlayed = false
        timedOut = false
        status.text = "Connexion · VLC natif"
        player.play()
    }
    @objc private func closePlayer() {
        player.stop()
        dismiss(animated: true)
    }
    @objc private func togglePlayback() {
        if timedOut { restart(); return }
        if player.isPlaying { manuallyPaused = true; player.pause() }
        else { manuallyPaused = false; started = Date(); player.play() }
        refresh()
    }
    @objc private func seek() { if player.isSeekable { player.position = slider.value } }
    private func refresh() {
        if timedOut {
            status.text = "Connexion interrompue. Appuie sur Réessayer."
        } else if player.isPlaying {
            hasPlayed = true
            status.text = "Lecture active · VLC natif"
        } else if manuallyPaused {
            status.text = "En pause"
        } else if !hasPlayed && Date().timeIntervalSince(started) > 30 {
            timedOut = true
            player.stop()
            status.text = "Connexion interrompue. Appuie sur Réessayer."
        } else if hasPlayed {
            status.text = "Lecture interrompue ou mise en mémoire tampon."
        }
        toggle.setTitle(player.isPlaying ? "Pause" : "Lecture", for: .normal)
        slider.isEnabled = player.isSeekable
        if !slider.isTracking && player.isSeekable { slider.value = player.position }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { timer?.invalidate(); timer = nil; player.stop(); player.drawable = nil }
    }
    deinit { timer?.invalidate(); player.stop() }
}

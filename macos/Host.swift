import Cocoa
import WebKit
import CryptoKit
import UniformTypeIdentifiers

final class Host: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    private var window: NSWindow!
    private var web: WKWebView!
    private let fm = FileManager.default
    private var root: URL!
    private var ui: URL { root.appendingPathComponent("index.html") }
    private var previous: URL { root.appendingPathComponent("previous.html") }
    private var workspace: URL { root.appendingPathComponent("workspace.json") }
    private var updating = false
    private var pending = false
    private var timer: DispatchWorkItem?
    private let endpoint = URL(string: "https://api.github.com/repos/statego2/Information-Strategy-Center/contents/index.html?ref=main")!
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            root = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("InformationStrategyCenter", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            if fm.fileExists(atPath: previous.path) {
                try Data(contentsOf: previous).write(to: ui, options: .atomic)
                try fm.removeItem(at: previous)
            }
            if !fm.fileExists(atPath: ui.path) {
                guard let bundled = Bundle.main.url(forResource: "index", withExtension: "html") else { throw NSError(domain:"ISC",code:1) }
                try fm.copyItem(at: bundled, to: ui)
            }
        } catch { alert("Αδυναμία εκκίνησης", error.localizedDescription); NSApp.terminate(nil); return }
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "workspace")
        web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        web.navigationDelegate = self
        window = NSWindow(contentRect: NSRect(x:0,y:0,width:1250,height:840), styleMask:[.titled,.closable,.miniaturizable,.resizable], backing:.buffered,defer:false)
        window.title = "Κέντρο Πληροφοριών & Στρατηγικής"
        window.minSize = NSSize(width:650,height:500)
        window.contentView = web
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        load()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    private func load() { web.loadFileURL(ui, allowingReadAccessTo: ui) }
    private func alert(_ title: String, _ detail: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = detail; a.addButton(withTitle:"Εντάξει"); a.runModal()
    }
    private func literal(_ value: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject:value, options:[.fragmentsAllowed]), let s = String(data:d,encoding:.utf8) else { return "null" }; return s
    }
    private func call(_ method: String, _ args: [Any]) { web.evaluateJavaScript("window."+method+"("+args.map(literal).joined(separator:",")+")", completionHandler:nil) }
    private func status(_ text: String, _ busy: Bool = false) { call("iscUpdateStatus",[text,busy]) }
    private func validWorkspace(_ d: Data) -> Bool {
        guard d.count <= 20_000_000, let obj = (try? JSONSerialization.jsonObject(with:d)) as? [String:Any], obj["version"] as? Int == 1, obj["columns"] is [String:Any], obj["cards"] is [Any] else { return false }; return true
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let payload = message.body as? [String:Any], let action = payload["action"] as? String else { return }
        switch action {
        case "load":
            do {
                let raw = fm.fileExists(atPath:workspace.path) ? try String(contentsOf:workspace,encoding:.utf8) : ""
                call("iscNativeLoaded",[raw])
            } catch { alert("Αδυναμία ανάγνωσης δεδομένων",error.localizedDescription) }
        case "ready":
            if pending {
                timer?.cancel()
                do { try fm.removeItem(at:previous); pending = false; updating = false; status("Η ενημέρωση ολοκληρώθηκε.") }
                catch { rollback("Δεν ήταν δυνατή η ολοκλήρωση της ενημέρωσης.") }
            }
        case "save":
            guard let raw = payload["data"] as? String, let data = raw.data(using:.utf8), validWorkspace(data) else { call("iscNativeSaved",[false]); return }
            do { try data.write(to:workspace,options:.atomic); call("iscNativeSaved",[true]) } catch { call("iscNativeSaved",[false]) }
        case "export":
            guard let raw = payload["data"] as? String, let data = raw.data(using:.utf8), validWorkspace(data) else { return }
            let p = NSSavePanel(); p.allowedContentTypes = [.json]; p.nameFieldStringValue = "workspace.json"
            if p.runModal() == .OK, let url = p.url { do { try data.write(to:url,options:.atomic) } catch { alert("Αποτυχία εξαγωγής",error.localizedDescription) } }
        case "import":
            let p = NSOpenPanel(); p.allowedContentTypes = [.json]; p.allowsMultipleSelection = false
            if p.runModal() == .OK, let url = p.url {
                do { let d = try Data(contentsOf:url); guard validWorkspace(d), let raw = String(data:d,encoding:.utf8) else { alert("Μη έγκυρο αρχείο","Τα δεδομένα δεν άλλαξαν."); return }; call("iscNativeImport",[raw]) }
                catch { alert("Αποτυχία εισαγωγής",error.localizedDescription) }
            }
        case "update": update()
        default: break
        }
    }
    private func digest(_ data: Data) -> String {
        var blob = Data("blob \(data.count)\u{0}".utf8); blob.append(data)
        return Insecure.SHA1.hash(data:blob).map { String(format:"%02x",$0) }.joined()
    }
    private func update() {
        guard !updating else { return }; updating = true; status("Έλεγχος ενημερώσεων…",true)
        var req = URLRequest(url:endpoint); req.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept"); req.setValue("InformationStrategyCenter",forHTTPHeaderField:"User-Agent"); req.timeoutInterval = 30; req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with:req) { [weak self] data,response,error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                do {
                    guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200, let data = data, data.count < 3_000_000,
                          let obj = try JSONSerialization.jsonObject(with:data) as? [String:Any],
                          obj["path"] as? String == "index.html", obj["encoding"] as? String == "base64",
                          let sha = obj["sha"] as? String, let encoded = obj["content"] as? String,
                          let next = Data(base64Encoded:encoded,options:.ignoreUnknownCharacters),
                          next.count < 1_500_000, self.digest(next) == sha,
                          let html = String(data:next,encoding:.utf8), html.contains("iscNativeLoaded"), html.contains("iscUpdateStatus"), html.contains("board-information"), html.contains("board-strategy") else { throw NSError(domain:"ISCUpdate",code:1) }
                    let old = try Data(contentsOf:self.ui)
                    if old == next { self.updating = false; self.status("Έχεις την τελευταία έκδοση."); return }
                    try old.write(to:self.previous,options:.atomic)
                    self.pending = true
                    try next.write(to:self.ui,options:.atomic)
                    let task = DispatchWorkItem { [weak self] in self?.rollback("Η νέα έκδοση δεν εκκίνησε. Επαναφέρθηκε η προηγούμενη.") }
                    self.timer = task; DispatchQueue.main.asyncAfter(deadline:.now()+12,execute:task)
                    self.load()
                } catch {
                    if self.pending { self.rollback("Αποτυχία ενημέρωσης. Επαναφορά προηγούμενης έκδοσης.") }
                    else { self.updating = false; self.status("Δεν έγινε ενημέρωση. Δοκίμασε ξανά.") }
                }
            }
        }.resume()
    }
    private func rollback(_ reason: String) {
        timer?.cancel(); pending = false; updating = false
        do { let old = try Data(contentsOf:previous); try old.write(to:ui,options:.atomic); try fm.removeItem(at:previous); load(); alert("Ενημέρωση",reason) }
        catch { alert("Αποτυχία επαναφοράς","Τα δεδομένα του χώρου εργασίας παραμένουν ξεχωριστά. "+error.localizedDescription) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
        let url = navigationAction.request.url
        decisionHandler(url?.isFileURL == true && url?.standardizedFileURL.path == ui.standardizedFileURL.path ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool)->Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle:"Εντάξει"); a.addButton(withTitle:"Ακύρωση"); completionHandler(a.runModal() == .alertFirstButtonReturn)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if pending { rollback("Αποτυχία φόρτωσης.") } }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if pending { rollback("Αποτυχία φόρτωσης.") } }
}
let app = NSApplication.shared
let host = Host()
app.delegate = host
app.setActivationPolicy(.regular)
app.run()

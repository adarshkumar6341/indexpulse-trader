import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let yahooClient = MarketDataClient()
    private let dhanClient = DhanClient()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let popoverVC = DashboardViewController()
    private var floatingPanel: NSPanel?
    private var floatingVC: DashboardViewController?
    private var dhanSettingsWindow: DhanSettingsWindow?
    private var refreshTimer: Timer?

    private var analyses: [IndexSymbol: IndexAnalysis] = [:]
    private var lastVerdicts: [IndexSymbol: SignalVerdict] = [:]
    private var lastError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStandardEditMenu()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover)
            button.toolTip = "IndexPulse — SENSEX / NIFTY / BANK NIFTY Signals"
            updateMenuBar()
        }

        configureVC(popoverVC, isFloating: false)
        popover.contentViewController = popoverVC
        popover.behavior = .transient
        popover.animates = true

        scheduleTimer()
        fetchNow()
    }

    private func configureVC(_ vc: DashboardViewController, isFloating: Bool) {
        vc.isFloatingMode = isFloating
        vc.onSelectSymbol = { [weak self] sym in
            AppSettings.shared.selectedSymbol = sym
            self?.syncAllViews()
        }
        vc.onTimeframeChanged = { [weak self] tf in
            AppSettings.shared.timeframe = tf
            self?.lastVerdicts.removeAll()
            self?.fetchNow()
        }
        vc.onRefreshIntervalChanged = { [weak self] itv in
            AppSettings.shared.refreshInterval = itv
            self?.scheduleTimer()
        }
        vc.onRefreshNow = { [weak self] in self?.fetchNow() }
        vc.onToggleAlerts = { [weak self] in
            AppSettings.shared.alertsEnabled.toggle()
            self?.syncAllViews()
        }
        vc.onOpenDhanSettings = { [weak self] in self?.openDhanSettings() }
        vc.onToggleFloat = { [weak self] in self?.toggleFloatingPanel() }
        vc.onQuit = { NSApp.terminate(nil) }
    }

    private func scheduleTimer() {
        refreshTimer?.invalidate()
        let secs = AppSettings.shared.refreshInterval.seconds
        refreshTimer = Timer.scheduledTimer(withTimeInterval: secs, repeats: true) { [weak self] _ in
            self?.fetchNow()
        }
        refreshTimer?.tolerance = secs * 0.1
    }

    private func fetchNow() {
        let tf = AppSettings.shared.timeframe
        let selected = AppSettings.shared.selectedSymbol
        let handler: ([IndexSymbol: IndexAnalysis], String?) -> Void = { [weak self] results, error in
            guard let self = self else { return }
            self.lastError = error
            for (sym, analysis) in results {
                let prev = self.lastVerdicts[sym]
                self.analyses[sym] = analysis
                self.lastVerdicts[sym] = analysis.verdict
                if let p = prev, p != analysis.verdict, (analysis.verdict.isBullish || analysis.verdict.isBearish) {
                    self.fireSignalAlert(analysis)
                }
            }
            self.syncAllViews()
        }

        if AppSettings.shared.hasDhanCredentials {
            dhanClient.fetchAll(timeframe: tf, selectedSymbol: selected, completion: handler)
        } else {
            yahooClient.fetchAll(timeframe: tf, completion: handler)
        }

        // Always fetch real-time Gold (XAU/USD) independently in parallel!
        yahooClient.fetchGoldLive(timeframe: tf) { [weak self] res in
            guard let self = self else { return }
            if case .success(let analysis) = res {
                let prev = self.lastVerdicts[.gold]
                self.analyses[.gold] = analysis
                self.lastVerdicts[.gold] = analysis.verdict
                if let p = prev, p != analysis.verdict, (analysis.verdict.isBullish || analysis.verdict.isBearish) {
                    self.fireSignalAlert(analysis)
                }
                self.syncAllViews()
            }
        }
    }

    private func openDhanSettings() {
        if dhanSettingsWindow == nil {
            let sw = DhanSettingsWindow()
            sw.onTest = { [weak self] cid, tok, cb in
                self?.dhanClient.testConnection(clientId: cid, accessToken: tok, completion: cb)
            }
            sw.onSaveAndReconnect = { [weak self] in
                self?.dhanClient.clearCaches()
                self?.lastVerdicts.removeAll()
                self?.fetchNow()
            }
            dhanSettingsWindow = sw
        }
        dhanSettingsWindow?.loadValues()
        NSApp.activate(ignoringOtherApps: true)
        dhanSettingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func fireSignalAlert(_ analysis: IndexAnalysis) {
        guard AppSettings.shared.alertsEnabled else { return }
        let soundName = analysis.verdict.isBullish ? "Glass" : "Basso"
        NSSound(named: NSSound.Name(soundName))?.play()

        let content = UNMutableNotificationContent()
        content.title = "\(analysis.symbol.shortName): \(analysis.verdict.shortLabel)"
        content.body = "\(analysis.timeframe.label) chart · Spot \(PriceFormatter.format(analysis.price, isUSD: analysis.symbol.isUSD)) (\(analysis.bullishCount) Bull / \(analysis.bearishCount) Bear)"
        content.sound = .default
        let req = UNNotificationRequest(identifier: "ip-\(analysis.symbol.rawValue)-\(Int(Date().timeIntervalSince1970))", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    private func syncAllViews() {
        let sym = AppSettings.shared.selectedSymbol
        popoverVC.update(analyses: analyses, selected: sym, error: lastError)
        floatingVC?.update(analyses: analyses, selected: sym, error: lastError)
        updateMenuBar()
    }

    private func updateMenuBar() {
        guard let button = statusItem.button else { return }
        let sym = AppSettings.shared.selectedSymbol
        guard let a = analyses[sym] else {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            button.attributedTitle = NSAttributedString(string: "\(sym.menuBarName) • …", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            return
        }

        let arrow: String
        let color: NSColor
        switch a.verdict {
        case .strongBuy, .buy:
            arrow = "▲"; color = .systemGreen
        case .strongSell, .sell:
            arrow = "▼"; color = .systemRed
        case .neutral:
            arrow = "•"; color = .systemOrange
        }

        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .right
        pStyle.maximumLineHeight = 9.5
        pStyle.minimumLineHeight = 9.5

        let topFont = NSFont.monospacedDigitSystemFont(ofSize: 8.8, weight: .bold)
        let botFont = NSFont.monospacedDigitSystemFont(ofSize: 8.8, weight: .semibold)

        let attr = NSMutableAttributedString(
            string: "\(sym.menuBarName) \(arrow) \(a.verdict.rawValue)\n",
            attributes: [.font: topFont, .paragraphStyle: pStyle, .foregroundColor: color, .baselineOffset: -1.5]
        )
        attr.append(NSAttributedString(
            string: "\(PriceFormatter.formatCompact(a.price, isUSD: a.symbol.isUSD)) (\(PriceFormatter.formatSignedPercent(a.changePercent)))",
            attributes: [.font: botFont, .paragraphStyle: pStyle, .foregroundColor: NSColor.labelColor, .baselineOffset: -1.5]
        ))
        button.attributedTitle = attr
        statusItem.length = NSStatusItem.variableLength
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            syncAllViews()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func toggleFloatingPanel() {
        if let panel = floatingPanel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        popover.performClose(nil)
        if floatingPanel == nil {
            let vc = DashboardViewController()
            configureVC(vc, isFloating: true)
            floatingVC = vc

            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 456, height: 632),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.title = "IndexPulse"
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.contentViewController = vc
            panel.center()
            floatingPanel = panel
        }
        syncAllViews()
        floatingPanel?.orderFrontRegardless()
    }

    // Enables Cmd+V / Cmd+C / Cmd+X / Cmd+A inside text fields for LSUIElement menu bar apps
    private func installStandardEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }
}

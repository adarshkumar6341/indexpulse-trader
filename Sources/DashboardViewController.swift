import AppKit

final class GlassCardView: NSView {
    var borderTint: NSColor? { didSet { refreshAppearance() } }
    var fillTint: NSColor? { didSet { refreshAppearance() } }

    init(cornerRadius: CGFloat = 12) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = (fillTint ?? (isDark
                ? NSColor.white.withAlphaComponent(0.055)
                : NSColor.black.withAlphaComponent(0.025))).cgColor
            layer?.borderColor = (borderTint ?? NSColor.separatorColor.withAlphaComponent(isDark ? 0.30 : 0.18)).cgColor
        }
    }
}

final class IndexCardButton: NSControl {
    let symbol: IndexSymbol
    private let nameLabel = NSTextField(labelWithString: "")
    private let priceLabel = NSTextField(labelWithString: "—")
    private let chgLabel = NSTextField(labelWithString: "—")
    private let verdictLabel = NSTextField(labelWithString: "WAIT")
    private let verdictPill = NSView()
    private var isSelectedCard = false
    var onClick: ((IndexSymbol) -> Void)?

    init(symbol: IndexSymbol) {
        self.symbol = symbol
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        nameLabel.stringValue = symbol.shortName
        nameLabel.font = .systemFont(ofSize: 9.5, weight: .bold)
        nameLabel.textColor = .secondaryLabelColor

        priceLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        priceLabel.textColor = .labelColor

        chgLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        chgLabel.textColor = .secondaryLabelColor

        verdictPill.wantsLayer = true
        verdictPill.layer?.cornerRadius = 6
        verdictPill.translatesAutoresizingMaskIntoConstraints = false
        verdictLabel.font = .systemFont(ofSize: 9, weight: .bold)
        verdictLabel.alignment = .center
        verdictLabel.translatesAutoresizingMaskIntoConstraints = false
        verdictPill.addSubview(verdictLabel)

        let stack = NSStackView(views: [nameLabel, priceLabel, chgLabel, verdictPill])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2.5
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 9, bottom: 8, right: 9)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            verdictLabel.topAnchor.constraint(equalTo: verdictPill.topAnchor, constant: 2),
            verdictLabel.bottomAnchor.constraint(equalTo: verdictPill.bottomAnchor, constant: -2),
            verdictLabel.leadingAnchor.constraint(equalTo: verdictPill.leadingAnchor, constant: 5),
            verdictLabel.trailingAnchor.constraint(equalTo: verdictPill.trailingAnchor, constant: -5),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        refreshStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseUp(with event: NSEvent) {
        onClick?(symbol)
    }

    func update(analysis: IndexAnalysis?, selected: Bool) {
        isSelectedCard = selected
        if let a = analysis {
            priceLabel.stringValue = PriceFormatter.formatCompact(a.price, isUSD: symbol.isUSD)
            chgLabel.stringValue = PriceFormatter.formatSignedPercent(a.changePercent)
            chgLabel.textColor = a.change >= 0 ? .systemGreen : .systemRed

            let vc = colorFor(verdict: a.verdict)
            verdictLabel.stringValue = a.verdict.shortLabel
            verdictLabel.textColor = vc
            verdictPill.layer?.backgroundColor = vc.withAlphaComponent(0.16).cgColor
        } else {
            priceLabel.stringValue = "—"
            chgLabel.stringValue = "Loading…"
            verdictLabel.stringValue = "WAIT"
            verdictLabel.textColor = .secondaryLabelColor
            verdictPill.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.12).cgColor
        }
        refreshStyle()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshStyle()
    }

    private func refreshStyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isSelectedCard {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.14 : 0.08).cgColor
                layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
                layer?.borderWidth = 1.4
            } else {
                layer?.backgroundColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.05)
                    : NSColor.black.withAlphaComponent(0.025)).cgColor
                layer?.borderColor = NSColor.separatorColor.withAlphaComponent(isDark ? 0.28 : 0.18).cgColor
                layer?.borderWidth = 1.0
            }
        }
    }

    private func colorFor(verdict: SignalVerdict) -> NSColor {
        switch verdict {
        case .strongBuy, .buy: return .systemGreen
        case .strongSell, .sell: return .systemRed
        case .neutral: return .systemOrange
        }
    }
}

final class DashboardViewController: NSViewController {
    private let marketDot = NSView()
    private let marketLabel = NSTextField(labelWithString: "NSE/BSE")
    private let dhanBtn = NSButton()
    private let alertBtn = NSButton()
    private let popOutBtn = NSButton()
    private let refreshBtn = NSButton()

    private var indexCards: [IndexSymbol: IndexCardButton] = [:]
    private let tfControl = NSSegmentedControl(labels: Timeframe.allCases.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
    private let refreshPopup = NSPopUpButton()

    private let signalBanner = GlassCardView()
    private let verdictLabel = NSTextField(labelWithString: "WAITING")
    private let actionPill = NSTextField(labelWithString: "WAIT")
    private let actionGuidanceLabel = NSTextField(wrappingLabelWithString: "")
    private let entryTileVal = NSTextField(labelWithString: "—")
    private let entryTileSub = NSTextField(labelWithString: "Spot")
    private let slTileVal = NSTextField(labelWithString: "—")
    private let slTileSub = NSTextField(labelWithString: "Risk")
    private let t1TileVal = NSTextField(labelWithString: "—")
    private let t1TileSub = NSTextField(labelWithString: "T1")
    private let t2TileVal = NSTextField(labelWithString: "—")
    private let t2TileSub = NSTextField(labelWithString: "T2")
    private let scoreLabel = NSTextField(labelWithString: "Loading technical signals…")
    private let levelsLabel = NSTextField(labelWithString: "")

    private let chartCard = GlassCardView()
    private let chartView = ChartView()

    private let indicatorsCard = GlassCardView()
    private let indicatorsStack = NSStackView()
    private let footerLabel = NSTextField(labelWithString: "Technical indicators only · Not financial advice")
    private let updatedLabel = NSTextField(labelWithString: "")

    private var currentAnalyses: [IndexSymbol: IndexAnalysis] = [:]
    var isFloatingMode = false {
        didSet {
            popOutBtn.image = NSImage(
                systemSymbolName: isFloatingMode ? "pin.slash.fill" : "macwindow.on.rectangle",
                accessibilityDescription: isFloatingMode ? "Close floating window" : "Pop out floating window"
            )
            popOutBtn.toolTip = isFloatingMode ? "Close Floating Window" : "Pop Out Floating Window (always on top while trading)"
        }
    }

    var onSelectSymbol: ((IndexSymbol) -> Void)?
    var onTimeframeChanged: ((Timeframe) -> Void)?
    var onRefreshIntervalChanged: ((RefreshInterval) -> Void)?
    var onRefreshNow: (() -> Void)?
    var onToggleAlerts: (() -> Void)?
    var onOpenDhanSettings: (() -> Void)?
    var onToggleFloat: (() -> Void)?
    var onQuit: (() -> Void)?

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 456, height: 632))
        view = root

        let contentW: CGFloat = 428
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        ])

        // Header
        let icon = NSImageView(image: NSImage(systemSymbolName: "chart.xyaxis.line", accessibilityDescription: "IndexPulse") ?? NSImage())
        icon.contentTintColor = .systemGreen
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .bold)
        let title = NSTextField(labelWithString: "IndexPulse")
        title.font = .systemFont(ofSize: 15, weight: .semibold)

        marketDot.wantsLayer = true
        marketDot.layer?.cornerRadius = 3.5
        marketDot.translatesAutoresizingMaskIntoConstraints = false
        marketLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        marketLabel.textColor = .secondaryLabelColor
        let mktRow = NSStackView(views: [marketDot, marketLabel])
        mktRow.spacing = 4
        mktRow.alignment = .centerY

        styleIconBtn(dhanBtn, symbol: "key.fill", tip: "Connect Dhan HQ API for real-time feed & OI Profile 20", action: #selector(dhanClicked))
        styleIconBtn(alertBtn, symbol: AppSettings.shared.alertsEnabled ? "bell.fill" : "bell.slash", tip: "Toggle signal flip alerts & chime", action: #selector(alertClicked))
        styleIconBtn(popOutBtn, symbol: "macwindow.on.rectangle", tip: "Pop Out Floating Window (always on top while trading)", action: #selector(floatClicked))
        styleIconBtn(refreshBtn, symbol: "arrow.clockwise", tip: "Refresh quotes now", action: #selector(refreshClicked))

        let hdrSpacer = NSView()
        hdrSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let hdrLeft = NSStackView(views: [icon, title, mktRow])
        hdrLeft.spacing = 7
        hdrLeft.alignment = .centerY
        let hdrRow = NSStackView(views: [hdrLeft, hdrSpacer, dhanBtn, alertBtn, popOutBtn, refreshBtn])
        hdrRow.spacing = 5
        hdrRow.alignment = .centerY
        hdrRow.widthAnchor.constraint(equalToConstant: contentW).isActive = true
        marketDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        marketDot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        stack.addArrangedSubview(hdrRow)

        // 3 Index Cards
        let cardRow = NSStackView()
        cardRow.distribution = .fillEqually
        cardRow.spacing = 7
        for sym in IndexSymbol.allCases {
            let card = IndexCardButton(symbol: sym)
            card.onClick = { [weak self] s in self?.onSelectSymbol?(s) }
            indexCards[sym] = card
            cardRow.addArrangedSubview(card)
        }
        cardRow.widthAnchor.constraint(equalToConstant: contentW).isActive = true
        stack.addArrangedSubview(cardRow)

        // Timeframe + Refresh row
        tfControl.controlSize = .small
        if let idx = Timeframe.allCases.firstIndex(of: AppSettings.shared.timeframe) {
            tfControl.selectedSegment = idx
        }
        tfControl.target = self
        tfControl.action = #selector(tfChanged)

        let autoLbl = NSTextField(labelWithString: "Every")
        autoLbl.font = .systemFont(ofSize: 10.5)
        autoLbl.textColor = .secondaryLabelColor
        refreshPopup.controlSize = .small
        for item in RefreshInterval.allCases {
            refreshPopup.addItem(withTitle: item.label)
            refreshPopup.lastItem?.tag = item.rawValue
        }
        refreshPopup.selectItem(withTag: AppSettings.shared.refreshInterval.rawValue)
        refreshPopup.target = self
        refreshPopup.action = #selector(intervalChanged)

        let tfSpacer = NSView()
        tfSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let tfRow = NSStackView(views: [tfControl, tfSpacer, autoLbl, refreshPopup])
        tfRow.alignment = .centerY
        tfRow.spacing = 6
        tfRow.widthAnchor.constraint(equalToConstant: contentW).isActive = true
        stack.addArrangedSubview(tfRow)

        // Hero Signal Action Zone (BUY / SELL / WAIT + guidance + Entry/SL/T1/T2 grid)
        verdictLabel.font = .systemFont(ofSize: 16.5, weight: .bold)
        verdictLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionPill.font = .systemFont(ofSize: 9.5, weight: .bold)
        actionPill.wantsLayer = true
        actionPill.layer?.cornerRadius = 6
        actionPill.setContentHuggingPriority(.required, for: .horizontal)

        let verdictSpacer = NSView()
        verdictSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let verdictTopRow = NSStackView(views: [verdictLabel, verdictSpacer, actionPill])
        verdictTopRow.alignment = .centerY

        actionGuidanceLabel.font = .systemFont(ofSize: 11, weight: .medium)
        actionGuidanceLabel.textColor = .labelColor
        actionGuidanceLabel.preferredMaxLayoutWidth = contentW - 24

        let entryTile = makeLevelTile(title: "ENTRY", val: entryTileVal, sub: entryTileSub, color: .labelColor)
        let slTile = makeLevelTile(title: "STOP LOSS", val: slTileVal, sub: slTileSub, color: .systemRed)
        let t1Tile = makeLevelTile(title: "TARGET 1", val: t1TileVal, sub: t1TileSub, color: .systemGreen)
        let t2Tile = makeLevelTile(title: "TARGET 2", val: t2TileVal, sub: t2TileSub, color: .systemGreen)
        let tilesRow = NSStackView(views: [entryTile, slTile, t1Tile, t2Tile])
        tilesRow.distribution = .fillEqually
        tilesRow.spacing = 6

        scoreLabel.font = .systemFont(ofSize: 10.2, weight: .medium)
        scoreLabel.textColor = .secondaryLabelColor
        levelsLabel.font = .monospacedDigitSystemFont(ofSize: 10.2, weight: .semibold)
        levelsLabel.textColor = .secondaryLabelColor

        let bannerStack = NSStackView(views: [verdictTopRow, actionGuidanceLabel, tilesRow, scoreLabel, levelsLabel])
        bannerStack.orientation = .vertical
        bannerStack.alignment = .leading
        bannerStack.spacing = 6
        bannerStack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        bannerStack.translatesAutoresizingMaskIntoConstraints = false
        signalBanner.addSubview(bannerStack)
        signalBanner.setContentHuggingPriority(.required, for: .vertical)
        NSLayoutConstraint.activate([
            signalBanner.widthAnchor.constraint(equalToConstant: contentW),
            bannerStack.topAnchor.constraint(equalTo: signalBanner.topAnchor),
            bannerStack.bottomAnchor.constraint(equalTo: signalBanner.bottomAnchor),
            bannerStack.leadingAnchor.constraint(equalTo: signalBanner.leadingAnchor),
            bannerStack.trailingAnchor.constraint(equalTo: signalBanner.trailingAnchor),
            verdictTopRow.widthAnchor.constraint(equalToConstant: contentW - 24),
            tilesRow.widthAnchor.constraint(equalToConstant: contentW - 24)
        ])
        stack.addArrangedSubview(signalBanner)

        // Candlestick Chart Card
        chartView.translatesAutoresizingMaskIntoConstraints = false
        chartCard.addSubview(chartView)
        NSLayoutConstraint.activate([
            chartCard.widthAnchor.constraint(equalToConstant: contentW),
            chartCard.heightAnchor.constraint(equalToConstant: 158),
            chartView.topAnchor.constraint(equalTo: chartCard.topAnchor, constant: 4),
            chartView.bottomAnchor.constraint(equalTo: chartCard.bottomAnchor, constant: -4),
            chartView.leadingAnchor.constraint(equalTo: chartCard.leadingAnchor, constant: 4),
            chartView.trailingAnchor.constraint(equalTo: chartCard.trailingAnchor, constant: -4)
        ])
        stack.addArrangedSubview(chartCard)

        // 5-Indicator Breakdown Card
        indicatorsStack.orientation = .vertical
        indicatorsStack.alignment = .leading
        indicatorsStack.spacing = 6
        indicatorsStack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        indicatorsStack.translatesAutoresizingMaskIntoConstraints = false
        indicatorsCard.addSubview(indicatorsStack)
        NSLayoutConstraint.activate([
            indicatorsCard.widthAnchor.constraint(equalToConstant: contentW),
            indicatorsStack.topAnchor.constraint(equalTo: indicatorsCard.topAnchor),
            indicatorsStack.bottomAnchor.constraint(equalTo: indicatorsCard.bottomAnchor),
            indicatorsStack.leadingAnchor.constraint(equalTo: indicatorsCard.leadingAnchor),
            indicatorsStack.trailingAnchor.constraint(equalTo: indicatorsCard.trailingAnchor)
        ])
        stack.addArrangedSubview(indicatorsCard)

        // Footer
        footerLabel.font = .systemFont(ofSize: 9.5)
        footerLabel.textColor = .tertiaryLabelColor
        updatedLabel.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        updatedLabel.textColor = .tertiaryLabelColor
        let quitBtn = NSButton(title: "Quit", target: self, action: #selector(quitClicked))
        quitBtn.isBordered = false
        quitBtn.font = .systemFont(ofSize: 10, weight: .semibold)
        quitBtn.contentTintColor = .secondaryLabelColor
        let fSpacer = NSView()
        fSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footerRow = NSStackView(views: [footerLabel, fSpacer, updatedLabel, quitBtn])
        footerRow.spacing = 8
        footerRow.alignment = .centerY
        footerRow.widthAnchor.constraint(equalToConstant: contentW).isActive = true
        stack.addArrangedSubview(footerRow)

        refreshMarketBadge()
    }

    private func makeLevelTile(title: String, val: NSTextField, sub: NSTextField, color: NSColor) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.045).cgColor
        box.translatesAutoresizingMaskIntoConstraints = false

        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 8.5, weight: .bold)
        t.textColor = .tertiaryLabelColor

        val.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        val.textColor = color

        sub.font = .monospacedDigitSystemFont(ofSize: 9.0, weight: .medium)
        sub.textColor = .secondaryLabelColor

        let st = NSStackView(views: [t, val, sub])
        st.orientation = .vertical
        st.alignment = .leading
        st.spacing = 1
        st.edgeInsets = NSEdgeInsets(top: 5, left: 7, bottom: 5, right: 7)
        st.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(st)
        NSLayoutConstraint.activate([
            st.topAnchor.constraint(equalTo: box.topAnchor),
            st.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            st.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            st.trailingAnchor.constraint(equalTo: box.trailingAnchor)
        ])
        return box
    }

    private func styleIconBtn(_ btn: NSButton, symbol: String, tip: String, action: Selector) {
        btn.isBordered = false
        btn.title = ""
        btn.target = self
        btn.action = action
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        btn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        btn.contentTintColor = .secondaryLabelColor
        btn.toolTip = tip
        btn.widthAnchor.constraint(equalToConstant: 24).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    func update(analyses: [IndexSymbol: IndexAnalysis], selected: IndexSymbol, error: String?) {
        currentAnalyses = analyses
        refreshMarketBadge()

        for sym in IndexSymbol.allCases {
            indexCards[sym]?.update(analysis: analyses[sym], selected: sym == selected)
        }

        dhanBtn.contentTintColor = AppSettings.shared.hasDhanCredentials ? .systemGreen : .systemOrange
        alertBtn.image = NSImage(
            systemSymbolName: AppSettings.shared.alertsEnabled ? "bell.fill" : "bell.slash",
            accessibilityDescription: "Alerts"
        )
        alertBtn.contentTintColor = AppSettings.shared.alertsEnabled ? .controlAccentColor : .secondaryLabelColor

        guard let a = analyses[selected] else {
            verdictLabel.stringValue = error == nil ? "LOADING…" : "OFFLINE"
            verdictLabel.textColor = error == nil ? .secondaryLabelColor : .systemOrange
            scoreLabel.stringValue = error ?? "Fetching live NSE / BSE quotes…"
            levelsLabel.stringValue = ""
            chartView.update(analysis: nil)
            return
        }

        let vc = colorFor(verdict: a.verdict)
        let arrow = a.verdict.isBullish ? "▲ " : (a.verdict.isBearish ? "▼ " : "• ")
        verdictLabel.stringValue = "\(arrow)\(a.symbol.shortName): \(a.verdict.shortLabel)"
        verdictLabel.textColor = vc
        signalBanner.borderTint = vc.withAlphaComponent(0.45)
        signalBanner.fillTint = vc.withAlphaComponent(0.09)

        let shortAction: String
        switch a.verdict {
        case .strongBuy: shortAction = "BUY / CE"
        case .buy: shortAction = "BUY DIP"
        case .strongSell: shortAction = "SELL / PE"
        case .sell: shortAction = "SELL RALLY"
        case .neutral: shortAction = "WAIT"
        }
        actionPill.stringValue = "  \(shortAction)  "
        actionPill.textColor = vc
        actionPill.layer?.backgroundColor = vc.withAlphaComponent(0.18).cgColor
        actionGuidanceLabel.stringValue = "\(a.actionHeadline) — \(a.actionGuidance)"

        let isUSD = a.symbol.isUSD
        let fmtVal: (Double) -> String = { PriceFormatter.formatCompact($0, isUSD: isUSD) }
        let fmtPts: (Double) -> String = { isUSD ? String(format: "$%.1f", $0) : String(format: "%.0f pts", $0) }

        if let lv = a.levels {
            entryTileVal.stringValue = fmtVal(lv.entry)
            entryTileSub.stringValue = "Spot (\(PriceFormatter.formatSignedPercent(a.changePercent)))"
            slTileVal.stringValue = fmtVal(lv.stopLoss)
            slTileSub.stringValue = "-\(fmtPts(lv.riskPoints))"
            t1TileVal.stringValue = fmtVal(lv.target1)
            t1TileSub.stringValue = "+\(fmtPts(lv.reward1Points)) · 1:\(String(format: "%.1f", lv.rr1))"
            t2TileVal.stringValue = fmtVal(lv.target2)
            t2TileSub.stringValue = "+\(fmtPts(lv.reward2Points)) · 1:\(String(format: "%.1f", lv.rr2))"
        } else {
            entryTileVal.stringValue = fmtVal(a.price)
            entryTileSub.stringValue = "Spot"
            slTileVal.stringValue = "—"
            slTileSub.stringValue = "—"
            t1TileVal.stringValue = "—"
            t1TileSub.stringValue = "—"
            t2TileVal.stringValue = "—"
            t2TileSub.stringValue = "—"
        }

        let bannerCross = a.freshCrossBull.map { $0 ? "  ·  ★ Fresh EMA Cross ↑" : "  ·  ★ Fresh EMA Cross ↓" } ?? ""
        scoreLabel.stringValue = "\(a.timeframe.label) chart  ·  \(a.bullishCount) Bull / \(a.bearishCount) Bear  ·  ATR \(a.levels.map { fmtPts($0.atr) } ?? "—")\(bannerCross)"

        if let pv = a.pivots {
            levelsLabel.stringValue = "Pivots:  S1 \(fmtVal(pv.s1))  ·  P \(fmtVal(pv.p))  ·  R1 \(fmtVal(pv.r1))  ·  R2 \(fmtVal(pv.r2))"
        } else {
            levelsLabel.stringValue = ""
        }

        chartView.update(analysis: a)
        rebuildIndicators(a.votes, vwapUsesVolume: a.vwapUsesVolume, oiProfile: a.oiProfile, symbol: a.symbol)

        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        if a.isLiveFeed {
            if let qt = a.quoteTimestamp {
                let lagSec = Int(max(0, Date().timeIntervalSince(qt)))
                if lagSec >= 120 {
                    updatedLabel.stringValue = "\(a.feedLabel) · \(lagSec / 60)m lag"
                    updatedLabel.textColor = .systemOrange
                } else {
                    updatedLabel.stringValue = "\(a.feedLabel) · \(df.string(from: qt))"
                    updatedLabel.textColor = .systemGreen
                }
            } else {
                updatedLabel.stringValue = "\(a.feedLabel) · \(df.string(from: a.updatedAt))"
                updatedLabel.textColor = .systemGreen
            }
        } else if let qt = a.quoteTimestamp {
            let lagSec = Int(max(0, Date().timeIntervalSince(qt)))
            if lagSec >= 120 {
                updatedLabel.stringValue = "YAHOO \(lagSec / 60)m delay · \(df.string(from: qt))"
                updatedLabel.textColor = .systemOrange
            } else {
                updatedLabel.stringValue = "YAHOO · \(df.string(from: qt))"
                updatedLabel.textColor = .systemOrange
            }
        } else {
            updatedLabel.stringValue = df.string(from: a.updatedAt)
            updatedLabel.textColor = .tertiaryLabelColor
        }
    }

    private func rebuildIndicators(_ votes: [IndicatorVote], vwapUsesVolume: Bool, oiProfile: OIProfileSummary?, symbol: IndexSymbol) {
        indicatorsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let hdr = NSTextField(labelWithString: symbol.isGold ? "GOLD XAU/USD  ·  EMA 9/15 + PIVOTS + VWAP" : "YOUR SETUP  ·  EMA 9/15 + PIVOTS + VWAP + OI 20")
        hdr.font = .systemFont(ofSize: 9.0, weight: .bold)
        hdr.textColor = .tertiaryLabelColor
        indicatorsStack.addArrangedSubview(hdr)

        for v in votes {
            let name = NSTextField(labelWithString: v.name)
            name.font = .systemFont(ofSize: 11.2, weight: .medium)
            name.widthAnchor.constraint(equalToConstant: 108).isActive = true

            let val = NSTextField(labelWithString: v.valueText)
            val.font = .monospacedDigitSystemFont(ofSize: 10.6, weight: .semibold)
            val.textColor = .secondaryLabelColor
            val.widthAnchor.constraint(equalToConstant: 74).isActive = true

            let det = NSTextField(labelWithString: v.detail)
            det.font = .systemFont(ofSize: 10.2)
            det.textColor = .tertiaryLabelColor

            let badge = NSTextField(labelWithString: v.vote.badgeText)
            badge.font = .systemFont(ofSize: 9, weight: .bold)
            badge.alignment = .center
            let bc: NSColor = v.vote == .bull ? .systemGreen : (v.vote == .bear ? .systemRed : .systemOrange)
            badge.textColor = bc
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 5
            badge.layer?.backgroundColor = bc.withAlphaComponent(0.15).cgColor
            badge.widthAnchor.constraint(equalToConstant: 44).isActive = true

            let sp = NSView()
            sp.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let row = NSStackView(views: [name, val, det, sp, badge])
            row.alignment = .centerY
            row.spacing = 6
            row.widthAnchor.constraint(equalToConstant: 404).isActive = true
            indicatorsStack.addArrangedSubview(row)
        }

        let noteText: String
        if symbol.isGold {
            noteText = "Live XAU/USD spot via gold-api.com · Candles basis-aligned from COMEX GC=F"
        } else if let oi = oiProfile {
            noteText = "OI Wall (\(oi.expiry)): Put Sup \(PriceFormatter.formatCompact(oi.maxPutStrike)) · Call Res \(PriceFormatter.formatCompact(oi.maxCallStrike))"
        } else if !AppSettings.shared.hasDhanCredentials {
            noteText = "Click the orange key icon above to connect Dhan HQ for LIVE feed & OI Profile 20"
        } else {
            noteText = "OI Profile 20: loading option chain from Dhan…"
        }
        let oiNote = NSTextField(labelWithString: noteText)
        oiNote.font = .systemFont(ofSize: 9.0)
        oiNote.textColor = (symbol.isGold || oiProfile != nil) ? .secondaryLabelColor : .systemOrange
        indicatorsStack.addArrangedSubview(oiNote)
    }

    private func refreshMarketBadge() {
        let sel = AppSettings.shared.selectedSymbol
        if sel.isGold {
            let open = MarketHoursHelper.isGoldMarketOpen()
            marketDot.layer?.backgroundColor = (open ? NSColor.systemGreen : NSColor.systemGray).cgColor
            marketLabel.stringValue = (open ? "24×5 OPEN · " : "WEEKEND · ") + MarketHoursHelper.istClockString()
        } else {
            let open = MarketHoursHelper.isIndianMarketOpen()
            marketDot.layer?.backgroundColor = (open ? NSColor.systemGreen : NSColor.systemGray).cgColor
            marketLabel.stringValue = (open ? "OPEN · " : "CLOSED · ") + MarketHoursHelper.istClockString()
        }
    }

    private func colorFor(verdict: SignalVerdict) -> NSColor {
        switch verdict {
        case .strongBuy, .buy: return .systemGreen
        case .strongSell, .sell: return .systemRed
        case .neutral: return .systemOrange
        }
    }

    @objc private func tfChanged() {
        let idx = tfControl.selectedSegment
        guard idx >= 0 && idx < Timeframe.allCases.count else { return }
        onTimeframeChanged?(Timeframe.allCases[idx])
    }

    @objc private func intervalChanged() {
        if let tag = refreshPopup.selectedItem?.tag, let itv = RefreshInterval(rawValue: tag) {
            onRefreshIntervalChanged?(itv)
        }
    }

    @objc private func refreshClicked() { onRefreshNow?() }
    @objc private func alertClicked() { onToggleAlerts?() }
    @objc private func dhanClicked() { onOpenDhanSettings?() }
    @objc private func floatClicked() { onToggleFloat?() }
    @objc private func quitClicked() { onQuit?() }
}

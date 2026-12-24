import AppKit

final class DhanSettingsWindow: NSWindow {
    private let clientIdField = NSTextField()
    private let tokenField = NSSecureTextField()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let testBtn = NSButton(title: "Save & Test Live Feed", target: nil, action: nil)
    private let clearBtn = NSButton(title: "Clear (Use Yahoo Fallback)", target: nil, action: nil)

    var onSaveAndReconnect: (() -> Void)?
    var onTest: ((String, String, @escaping (Result<String, Error>) -> Void) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 350),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "IndexPulse — Dhan HQ Live Feed"
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        center()
        buildUI()
        loadValues()
    }

    private func buildUI() {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 32, left: 22, bottom: 20, right: 22)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView = NSView(frame: contentRect(forFrameRect: frame))
        contentView!.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView!.topAnchor),
            root.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            root.bottomAnchor.constraint(lessThanOrEqualTo: contentView!.bottomAnchor)
        ])

        let heading = NSTextField(labelWithString: "Connect Dhan HQ API (Real-Time + OI Profile 20)")
        heading.font = .systemFont(ofSize: 14.5, weight: .semibold)
        let steps = NSTextField(wrappingLabelWithString: """
        1. Log in to web.dhan.co → My Profile → DhanHQ Trading APIs
        2. Copy your Client ID and generate an Access Token
        3. Paste below (stored locally on your Mac only — never shared)
        """)
        steps.font = .systemFont(ofSize: 11.5)
        steps.textColor = .secondaryLabelColor
        steps.preferredMaxLayoutWidth = 426

        clientIdField.placeholderString = "e.g. 1100123456"
        clientIdField.widthAnchor.constraint(equalToConstant: 348).isActive = true
        let pasteIdBtn = NSButton(title: "Paste", target: self, action: #selector(pasteClientId))
        pasteIdBtn.bezelStyle = .rounded
        pasteIdBtn.widthAnchor.constraint(equalToConstant: 68).isActive = true
        let idRow = NSStackView(views: [clientIdField, pasteIdBtn])
        idRow.spacing = 8

        tokenField.placeholderString = "Paste your Dhan JWT Access Token"
        tokenField.widthAnchor.constraint(equalToConstant: 348).isActive = true
        let pasteTokBtn = NSButton(title: "Paste", target: self, action: #selector(pasteToken))
        pasteTokBtn.bezelStyle = .rounded
        pasteTokBtn.widthAnchor.constraint(equalToConstant: 68).isActive = true
        let tokRow = NSStackView(views: [tokenField, pasteTokBtn])
        tokRow.spacing = 8

        let idLbl = NSTextField(labelWithString: "Dhan Client ID")
        idLbl.font = .systemFont(ofSize: 11.5, weight: .semibold)
        let tokLbl = NSTextField(labelWithString: "Access Token")
        tokLbl.font = .systemFont(ofSize: 11.5, weight: .semibold)

        testBtn.target = self
        testBtn.action = #selector(saveAndTestClicked)
        testBtn.bezelStyle = .rounded
        testBtn.keyEquivalent = "\r"

        clearBtn.target = self
        clearBtn.action = #selector(clearClicked)
        clearBtn.bezelStyle = .rounded

        let openDhanBtn = NSButton(title: "Open Dhan ↗", target: self, action: #selector(openDhanClicked))
        openDhanBtn.isBordered = false
        openDhanBtn.font = .systemFont(ofSize: 11.5, weight: .medium)
        openDhanBtn.contentTintColor = .systemBlue

        let btnRow = NSStackView(views: [testBtn, clearBtn, openDhanBtn])
        btnRow.spacing = 10

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.preferredMaxLayoutWidth = 426

        root.addArrangedSubview(heading)
        root.addArrangedSubview(steps)
        root.addArrangedSubview(idLbl)
        root.addArrangedSubview(idRow)
        root.addArrangedSubview(tokLbl)
        root.addArrangedSubview(tokRow)
        root.addArrangedSubview(btnRow)
        root.addArrangedSubview(statusLabel)
    }

    func loadValues() {
        clientIdField.stringValue = AppSettings.shared.dhanClientId
        tokenField.stringValue = AppSettings.shared.dhanAccessToken
        if AppSettings.shared.hasDhanCredentials {
            statusLabel.stringValue = "Dhan credentials saved locally."
            statusLabel.textColor = .systemGreen
        } else {
            statusLabel.stringValue = "Using delayed Yahoo fallback until Dhan API is connected."
            statusLabel.textColor = .systemOrange
        }
    }

    @objc private func saveAndTestClicked() {
        let cid = clientIdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let tok = tokenField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cid.isEmpty, !tok.isEmpty else {
            statusLabel.stringValue = "Please enter both Client ID and Access Token."
            statusLabel.textColor = .systemRed
            return
        }
        statusLabel.stringValue = "Testing Dhan live feed…"
        statusLabel.textColor = .secondaryLabelColor
        testBtn.isEnabled = false

        onTest?(cid, tok) { [weak self] res in
            guard let self = self else { return }
            self.testBtn.isEnabled = true
            switch res {
            case .success(let msg):
                AppSettings.shared.dhanClientId = cid
                AppSettings.shared.dhanAccessToken = tok
                self.statusLabel.stringValue = "✓ \(msg)"
                self.statusLabel.textColor = .systemGreen
                self.onSaveAndReconnect?()
            case .failure(let err):
                self.statusLabel.stringValue = "✕ \(err.localizedDescription)"
                self.statusLabel.textColor = .systemRed
            }
        }
    }

    @objc private func clearClicked() {
        AppSettings.shared.dhanClientId = ""
        AppSettings.shared.dhanAccessToken = ""
        clientIdField.stringValue = ""
        tokenField.stringValue = ""
        statusLabel.stringValue = "Cleared — switched back to Yahoo fallback (15m delayed)."
        statusLabel.textColor = .systemOrange
        onSaveAndReconnect?()
    }

    @objc private func pasteClientId() {
        if let str = NSPasteboard.general.string(forType: .string) {
            clientIdField.stringValue = str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @objc private func pasteToken() {
        if let str = NSPasteboard.general.string(forType: .string) {
            tokenField.stringValue = str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @objc private func openDhanClicked() {
        if let url = URL(string: "https://web.dhan.co") {
            NSWorkspace.shared.open(url)
        }
    }
}

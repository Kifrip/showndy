import AppKit

/// Loads the official logo from the app bundle so the credit travels with the app.
final class ShowndyBrandFooter: NSView {
    private let gold = NSColor(red: 0.96, green: 0.77, blue: 0.32, alpha: 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.035, green: 0.075, blue: 0.16, alpha: 1).cgColor

        let image = NSImageView()
        if let url = Bundle.main.url(forResource: "devops-wizards", withExtension: "svg"),
           let logo = NSImage(contentsOf: url) {
            logo.isTemplate = true
            image.image = logo
            image.contentTintColor = .white
        }
        image.imageScaling = .scaleProportionallyUpOrDown
        image.setAccessibilityLabel("DevOps Wizards official logo")
        image.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: 43),
            image.heightAnchor.constraint(equalToConstant: 58)
        ])

        // The narrow menu stacks the credit and invitation to keep every link readable.
        let details = NSStackView(views: [
            label("Made by DevOps Wizards", size: 12),
            link("DevOps Wizards ↗", url: "https://devops-wizards.eu/"),
            label("Want a tool like this?", size: 11),
            link("contact@devops-wizards.eu", url: "mailto:contact@devops-wizards.eu", underline: true),
            label("devops-wizards.eu", size: 10)
        ])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 3
        let layout = NSStackView(views: [image, details])
        layout.orientation = .horizontal
        layout.alignment = .centerY
        layout.spacing = 12
        layout.translatesAutoresizingMaskIntoConstraints = false
        addSubview(layout)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            layout.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            layout.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func label(_ text: String, size: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size)
        label.textColor = .white
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    private func link(_ text: String, url: String, underline: Bool = false) -> NSButton {
        let button = NSButton(title: text, target: self, action: #selector(openLink(_:)))
        button.isBordered = false
        button.alignment = .left
        var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: gold, .font: NSFont.systemFont(ofSize: 12, weight: .medium)]
        if underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        button.attributedTitle = NSAttributedString(string: text, attributes: attributes)
        button.identifier = NSUserInterfaceItemIdentifier(url)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    @objc private func openLink(_ sender: NSButton) {
        if let identifier = sender.identifier, let url = URL(string: identifier.rawValue) { NSWorkspace.shared.open(url) }
    }
}

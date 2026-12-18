import MapKit
import UIKit

// Matches the web cluster bubble: logo-red bold count on white (black in dark mode),
// sized by how many places it holds.
final class ClusterView: MKAnnotationView {
    private let label = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        collisionMode = .circle
        displayPriority = .required
        canShowCallout = false
        layer.borderWidth = 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        label.textAlignment = .center
        label.textColor = TypeColor.logoRed
        addSubview(label)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ClusterView, _) in
            view.applyColors()
        }
        installTap()
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    // MapKit waits ~0.3s to rule out a double-tap zoom before selecting; our own tap
    // recogniser on the view fires straight away.
    var onTap: (() -> Void)?

    @objc private func handleTap() { onTap?() }

    private func installTap() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MapKit fades pins and clusters in and out as they group/split. Blocking the
    // opacity animation makes them just appear and disappear.
    override func action(for layer: CALayer, forKey event: String) -> CAAction? {
        event == "opacity" ? NSNull() : super.action(for: layer, forKey: event)
    }

    override var annotation: MKAnnotation? {
        didSet { configure() }
    }

    private func configure() {
        guard let cluster = annotation as? MKClusterAnnotation else { return }
        let count = cluster.memberAnnotations.count
        let (size, fontSize) = Self.metrics(for: count)
        frame = CGRect(x: 0, y: 0, width: size, height: size)
        layer.cornerRadius = size / 2
        label.frame = bounds
        label.font = .systemFont(ofSize: fontSize, weight: .bold)
        label.text = "\(count)"
        accessibilityLabel = "\(count) places"
        accessibilityHint = "Zooms in to show them"
        // Bigger clusters draw on top of smaller ones and of single pins.
        zPriority = MKAnnotationViewZPriority(rawValue: 500 + Float(count))
        applyColors()
    }

    private func applyColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        backgroundColor = dark ? .black : .white
        layer.borderColor = (dark ? UIColor.black : UIColor.white).cgColor
    }

    static func metrics(for count: Int) -> (CGFloat, CGFloat) {
        switch count {
        case ..<5: (36, 16)
        case ..<10: (42, 17)
        case ..<25: (48, 18)
        case ..<50: (54, 19)
        default: (60, 20)
        }
    }
}

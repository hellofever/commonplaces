import MapKit
import UIKit

// The web's map pin: a 32pt circle in the primary Type's colour, 2pt white ring,
// white bold Phosphor icon. Selected pins grow 10% and get a pulsing halo.
final class RestaurantPinView: MKAnnotationView {
    static let reuseID = "restaurantPin"
    private static let size: CGFloat = 32

    private let circle = UIView()
    private let iconView = UIImageView()
    private let halo = CALayer()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        let size = Self.size
        frame = CGRect(x: 0, y: 0, width: size, height: size)
        canShowCallout = false
        collisionMode = .circle
        // Centre of the circle sits on the coordinate (MapKit's default anchor is the centre).
        centerOffset = .zero

        halo.frame = bounds.insetBy(dx: -8, dy: -8)
        halo.cornerRadius = halo.frame.width / 2
        halo.opacity = 0
        layer.addSublayer(halo)

        circle.frame = bounds
        circle.layer.cornerRadius = size / 2
        circle.layer.borderWidth = 2
        circle.layer.borderColor = UIColor.white.cgColor
        circle.layer.shadowColor = UIColor.black.cgColor
        circle.layer.shadowOpacity = 0.25
        circle.layer.shadowRadius = 2
        circle.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(circle)

        iconView.frame = CGRect(x: (size - 16) / 2, y: (size - 16) / 2, width: 16, height: 16)
        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit
        circle.addSubview(iconView)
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
        guard let pin = annotation as? RestaurantAnnotation else { return }
        let color = TypeColor.pin(pin.hue)
        circle.backgroundColor = color
        halo.backgroundColor = color.withAlphaComponent(0.4).cgColor
        iconView.image = Self.icon(named: pin.icon)
        accessibilityLabel = pin.title
    }

    static func icon(named name: String?) -> UIImage? {
        UIImage(named: "ph-\(name ?? "ForkKnife")") ?? UIImage(named: "ph-ForkKnife")
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        UIView.animate(withDuration: animated ? 0.15 : 0) {
            self.transform = selected ? CGAffineTransform(scaleX: 1.1, y: 1.1) : .identity
        }
        selected && !UIAccessibility.isReduceMotionEnabled ? startPulse() : stopPulse()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        transform = .identity
        stopPulse()
    }

    private func startPulse() {
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.8
        scale.toValue = 1.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 2
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        halo.add(group, forKey: "pulse")
    }

    private func stopPulse() {
        halo.removeAnimation(forKey: "pulse")
    }
}

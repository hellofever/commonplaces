import MapKit
import UIKit

// The web's map pin: a 32pt circle in the primary Type's colour, 2pt white ring,
// white bold Phosphor icon. Selected pins grow 2.25×; in focus mode
// the other pins shrink to small dots.
final class RestaurantPinView: MKAnnotationView {
    static let reuseID = "restaurantPin"
    private static let size: CGFloat = 32

    private let circle = UIView()
    private let iconView = UIImageView()
    private let halo = CALayer()
    private let nameLabel = OutlinedLabel()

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

        // Name beside the pin; shown/hidden by the map's label placement.
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isHidden = true
        nameLabel.isAccessibilityElement = false
        addSubview(nameLabel)
        installTap()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RestaurantPinView, _) in
            view.setLabelText(view.baseTitle + view.labelSuffix)
        }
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
        labelColor = TypeColor.label(pin.hue)
        baseTitle = pin.title ?? ""
        labelSuffix = ""
        setLabelText(baseTitle)
    }

    static func icon(named name: String?) -> UIImage? {
        UIImage(named: "ph-\(name ?? "ForkKnife")") ?? UIImage(named: "ph-ForkKnife")
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        // A selected pin is never a focus-mode dot.
        if selected { isDot = false }
        applyAppearance(animated: animated)
    }

    /// Focus mode (a place selected and centred): every other pin shrinks to a small
    /// dot in its Type colour, with no icon and no name. Still tappable (48pt).
    private(set) var isDot = false
    static let dotSize: CGFloat = 12

    func setDot(_ dot: Bool, animated: Bool) {
        guard dot != isDot else { return }
        isDot = dot
        if dot { setLabelVisible(false) }
        applyAppearance(animated: animated)
    }

    // Apple Maps style: the circle grows when selected (cubic ease-in-out, 0.25s) and
    // the name moves underneath it; in focus mode it shrinks to a dot instead. Only the
    // circle scales, so the text stays crisp. Reduce Motion: a crossfade, no scaling.
    private func applyAppearance(animated: Bool) {
        let scale = isDot ? Self.dotSize / Self.size : (isSelected ? Self.selectedScale : 1)
        let changes = {
            self.circle.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.iconView.alpha = self.isDot ? 0 : 1
            self.placeLabel()
        }
        guard animated else { return changes() }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: changes)
            return
        }
        let animator = UIViewPropertyAnimator(
            duration: 0.25,
            controlPoint1: CGPoint(x: 0.65, y: 0),
            controlPoint2: CGPoint(x: 0.35, y: 1),
            animations: changes
        )
        animator.isUserInteractionEnabled = true
        animator.startAnimation()
    }

    // 48pt-tall hit area centred on the 32pt circle (dots too), widened to cover the
    // name when it shows.
    static let hitSize: CGFloat = 48
    /// Selected pins grow to 2.25× (72pt), with the name underneath.
    static let selectedScale: CGFloat = 2.25
    /// The selected circle's diameter, and how far it reaches past the 32pt view.
    static var selectedDiameter: CGFloat { size * selectedScale }
    static var selectedGrowth: CGFloat { (selectedDiameter - size) / 2 }
    static let labelMaxWidth: CGFloat = 110

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The enlarged selected circle is tappable all over.
        let hit = isSelected && !isDot ? max(Self.hitSize, Self.selectedDiameter) : Self.hitSize
        let pad = (hit - Self.size) / 2
        var area = bounds.insetBy(dx: -pad, dy: -pad)
        if labelShown {
            area = area.union(nameLabel.frame.insetBy(dx: -4, dy: 0))
            if !labelBelow {
                area.size.height = Self.hitSize
                area.origin.y = -pad
            }
        }
        return area.contains(point)
    }

    var labelSize: CGSize { nameLabel.bounds.size }

    private var baseTitle = ""
    /// " +2" on the top pin of a stack.
    var labelSuffix = "" {
        didSet {
            guard labelSuffix != oldValue else { return }
            setLabelText(baseTitle + labelSuffix)
        }
    }

    private var labelColor: UIColor = .label

    private func setLabelText(_ text: String) {
        // Type-coloured text with a 0.5pt outside outline: white in light mode,
        // black in dark.
        let dark = traitCollection.userInterfaceStyle == .dark
        nameLabel.text = text
        nameLabel.textColor = labelColor.resolvedColor(with: traitCollection)
        nameLabel.outlineColor = dark ? .black : .white
        // Apple Maps style: wrap onto at most 2 lines within ~110pt (about 16–18
        // characters a line at 12pt), then truncate.
        let fit = nameLabel.sizeThatFits(CGSize(width: Self.labelMaxWidth, height: .greatestFiniteMagnitude))
        // +2pt so the outside outline isn't clipped at the label's edges.
        let pad = OutlinedLabel.padding * 2
        let size = CGSize(width: min(ceil(fit.width), Self.labelMaxWidth) + pad, height: ceil(fit.height) + pad)
        labelWidth = size.width
        labelHeight = size.height
        placeLabel()
    }

    private var labelWidth: CGFloat = 0
    private var labelHeight: CGFloat = 0

    /// Name to the left of the pin, right-aligned, when the right side is taken.
    var labelOnLeft = false {
        didSet { if labelOnLeft != oldValue { placeLabel() } }
    }

    /// Selected: name centred under the enlarged pin.
    var labelBelow: Bool { isSelected }

    /// Where the name sits now, in this view's coordinates.
    var currentLabelFrame: CGRect { labelFrame(onLeft: labelOnLeft) }

    /// Where the name would sit on a given side, in this view's coordinates.
    func labelFrame(onLeft: Bool) -> CGRect {
        if labelBelow {
            let y = Self.size / 2 + Self.size * Self.selectedScale / 2 + 2 - OutlinedLabel.padding
            return CGRect(x: (Self.size - labelWidth) / 2, y: y, width: labelWidth, height: labelHeight)
        }
        let x = onLeft ? -4 - labelWidth + OutlinedLabel.padding : Self.size + 4 - OutlinedLabel.padding
        return CGRect(x: x, y: (Self.size - labelHeight) / 2, width: labelWidth, height: labelHeight)
    }

    private func placeLabel() {
        nameLabel.textAlignment = labelBelow ? .center : (labelOnLeft ? .right : .left)
        nameLabel.frame = labelFrame(onLeft: labelOnLeft)
    }

    private var labelShown = false

    // Names fade in and out (0.2s) instead of popping.
    func setLabelVisible(_ visible: Bool) {
        guard labelShown != visible else { return }
        labelShown = visible
        if visible {
            if nameLabel.isHidden { nameLabel.alpha = 0 }
            nameLabel.isHidden = false
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.nameLabel.alpha = visible ? 1 : 0
        } completion: { _ in
            if !self.labelShown { self.nameLabel.isHidden = true }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        labelShown = false
        labelOnLeft = false
        isDot = false
        iconView.alpha = 1
        circle.transform = .identity
        nameLabel.layer.removeAllAnimations()
        nameLabel.alpha = 0
        nameLabel.isHidden = true
        centerOffset = .zero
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

// A label whose outline sits outside the glyphs. NSAttributedString's strokeWidth is
// centred on the glyph edge, so this draws a stroke-only copy at twice the outline
// width underneath, and the normal fill on top covers its inner half.
final class OutlinedLabel: UILabel {
    static let padding: CGFloat = 1
    var outlineColor: UIColor = .white { didSet { syncOutline() } }
    var outlineWidth: CGFloat = 0.5 { didSet { syncOutline() } }
    private let outline = InsetLabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        outline.isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var text: String? { didSet { syncOutline() } }
    override var font: UIFont! { didSet { syncOutline() } }
    override var numberOfLines: Int { didSet { outline.numberOfLines = numberOfLines } }
    override var lineBreakMode: NSLineBreakMode { didSet { outline.lineBreakMode = lineBreakMode } }
    override var isHidden: Bool { didSet { outline.isHidden = isHidden } }
    override var alpha: CGFloat { didSet { outline.alpha = alpha } }
    override var textAlignment: NSTextAlignment { didSet { outline.textAlignment = textAlignment } }
    override var frame: CGRect { didSet { outline.frame = frame } }

    // The outline copy lives in the same superview, just below this label.
    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        outline.removeFromSuperview()
        superview?.insertSubview(outline, belowSubview: self)
        outline.frame = frame
    }

    private func syncOutline() {
        let font = self.font ?? .systemFont(ofSize: 12)
        outline.attributedText = NSAttributedString(string: text ?? "", attributes: [
            .font: font,
            .foregroundColor: UIColor.clear,
            .strokeColor: outlineColor,
            // Positive = stroke only; % of the font size.
            .strokeWidth: outlineWidth * 2 / font.pointSize * 100,
        ])
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: Self.padding, dy: Self.padding))
    }
}

final class InsetLabel: UILabel {
    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: OutlinedLabel.padding, dy: OutlinedLabel.padding))
    }
}

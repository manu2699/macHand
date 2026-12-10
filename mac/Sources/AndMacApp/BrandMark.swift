import AppKit

/// The macHand mark (a winking window with antennae), for places where the app shows who it is. Embedded rather
/// than shipped as a resource, so the bare binary inside the .app needs no resource bundle beside it.
/// Same artwork as brand/mark.svg: keep the two in step.
enum BrandMark {
    static let image: NSImage = {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="4 4 92 92">
          <g transform="rotate(-8 50 56)">
            <path d="M33 33L23 18M67 33L79 21" stroke="#3DDC84" stroke-width="5" stroke-linecap="round"/>
            <circle cx="23" cy="18" r="4.5" fill="#3DDC84"/>
            <circle cx="79" cy="21" r="4.5" fill="#3DDC84"/>
            <rect x="19" y="35" width="72" height="54" rx="12" fill="#0B1B3A"/>
            <rect x="14" y="30" width="72" height="54" rx="12" fill="#FFFFFF" stroke="#0B1B3A" stroke-opacity=".35" stroke-width="1.5"/>
            <path d="M27 53q6-7 12 0" fill="none" stroke="#FF5F57" stroke-width="5" stroke-linecap="round"/>
            <circle cx="67" cy="51" r="6.5" fill="#28C840"/>
            <circle cx="50" cy="64" r="5.5" fill="#FEBC2E"/>
          </g>
        </svg>
        """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.accessibilityDescription = "macHand"
        return image
    }()
}

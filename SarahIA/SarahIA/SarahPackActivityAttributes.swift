import ActivityKit
import SwiftUI
import UIKit

@available(iOS 16.1, *)
struct SarahPackActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let percent: Int
        let phase: String
    }
}

enum SarahPackMark {
    // Small local copy of Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png.
    // The app icon catalog is not addressable by name from the widget bundle.
    static let image: UIImage? = Data(base64Encoded: """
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
""", options: .ignoreUnknownCharacters).flatMap { UIImage(data: $0) }
}

/// The downloaded fraction reveals the same fraction of the sharp icon.
/// The remaining area is still visibly blurred, not merely dimmed.
@available(iOS 15.0, *)
struct SarahPackProgressMark: View {
    let percent: Int
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: CGFloat { CGFloat(min(100, max(0, percent))) / 100 }
    private var markSide: CGFloat { side * 0.76 }
    private var ringWidth: CGFloat { max(1, side * 0.044) }
    private var rim: Color { Color(red: 0.91, green: 0.65, blue: 0.86) }

    var body: some View {
        ZStack {
            Circle().strokeBorder(rim.opacity(0.25), lineWidth: ringWidth)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(rim, lineWidth: ringWidth)
                .padding(ringWidth / 2)
                .rotationEffect(.degrees(-90))

            ZStack {
                mark.blur(radius: markSide * 0.18)
                mark.mask(alignment: .bottom) {
                    Rectangle().frame(width: markSide, height: markSide * fraction)
                }
            }
            .frame(width: markSide, height: markSide)
            .background(Color(red: 0.26, green: 0.20, blue: 0.45))
            .clipShape(RoundedRectangle(cornerRadius: markSide * 0.22))
        }
        .frame(width: side, height: side)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: percent)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var mark: some View {
        if let image = SarahPackMark.image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: markSide, height: markSide)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: markSide * 0.47))
                .foregroundStyle(.white)
                .frame(width: markSide, height: markSide)
        }
    }
}

import SwiftUI

/// Per-client background hero art (only one flavor compiles in per IPA).
enum FlavorHeroLayers {
    @ViewBuilder
    static var layers: some View {
#if I3U_FLAVOR
        i3uFolderLayers
#elseif IKEYPRO_FLAVOR
        iKeyproShieldLayers
#elseif IACTIVATOR_FLAVOR
        iActivatorDiscLayers
#elseif EHIDDEN_FLAVOR
        eHiddenGoldLayers
#else
        ZStack {
            glassSquircle(size: 380, corner: 72, rotation: 14, offset: CGSize(width: 95, height: -220))
            glassSquircle(size: 320, corner: 64, rotation: -11, offset: CGSize(width: -115, height: 240))
            glassSquircle(size: 260, corner: 58, rotation: 8, offset: CGSize(width: 130, height: 80), inner: true)
        }
#endif
    }

#if !I3U_FLAVOR && !IKEYPRO_FLAVOR && !IACTIVATOR_FLAVOR && !EHIDDEN_FLAVOR
    private static func glassSquircle(
        size: CGFloat,
        corner: CGFloat,
        rotation: Double,
        offset: CGSize,
        inner: Bool = false
    ) -> some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .stroke(Theme.logoGlassStroke, lineWidth: inner ? 1.2 : 2)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Theme.electricViolet.opacity(inner ? 0.10 : 0.14),
                                Theme.electricSky.opacity(0.06),
                                Theme.royal.opacity(0.20)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .frame(width: size, height: size)
            .rotationEffect(.degrees(rotation))
            .offset(x: offset.width, y: offset.height)
            .blur(radius: inner ? 0 : 0.5)
            .opacity(inner ? 0.85 : 0.95)
    }
#endif

#if I3U_FLAVOR
    private static var i3uFolderLayers: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.gradientMid.opacity(0.35), Theme.royal.opacity(0.50)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(Theme.iceWhite.opacity(0.22), lineWidth: 1.5)
                )
                .frame(width: 300, height: 220)
                .rotationEffect(.degrees(-8))
                .offset(x: 100, y: -200)

            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.zipSilver.opacity(0.45))
                .frame(width: 44, height: 100)
                .overlay(
                    Text("ZIP")
                        .font(.system(size: 11, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.royal.opacity(0.85))
                        .rotationEffect(.degrees(-90))
                )
                .offset(x: 155, y: -60)
                .rotationEffect(.degrees(-8))
        }
    }
#endif

#if IKEYPRO_FLAVOR
    private static var iKeyproShieldLayers: some View {
        ZStack {
            Circle()
                .stroke(Theme.electricSky.opacity(0.35), lineWidth: 3)
                .frame(width: 280, height: 280)
                .offset(x: -90, y: -210)

            Image(systemName: "shield.fill")
                .font(.system(size: 200, weight: .bold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Theme.iceWhite.opacity(0.35), Theme.electricViolet.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .offset(x: 110, y: -180)
                .blur(radius: 0.5)

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.gradientMid.opacity(0.50))
                .frame(width: 56, height: 56)
                .overlay(
                    Image(systemName: "lock.fill")
                        .font(.title)
                        .foregroundStyle(Theme.iceWhite)
                )
                .offset(x: 110, y: -250)

            Circle()
                .fill(Theme.neonMagenta.opacity(0.28))
                .frame(width: 120, height: 120)
                .offset(x: -130, y: 220)
                .blur(radius: 2)
        }
    }
#endif

#if IACTIVATOR_FLAVOR
    private static var iActivatorDiscLayers: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Theme.softLavenderLight.opacity(0.40),
                            Theme.periwinkle.opacity(0.25),
                            Theme.royal.opacity(0.15),
                            .clear
                        ],
                        center: .center,
                        startRadius: 20,
                        endRadius: 200
                    )
                )
                .frame(width: 380, height: 380)
                .offset(x: 0, y: -120)

            Circle()
                .stroke(
                    LinearGradient(
                        colors: [Theme.iceWhite.opacity(0.50), Theme.electricSky.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2
                )
                .frame(width: 320, height: 320)
                .offset(x: 20, y: -100)

            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .trim(from: 0.08, to: 0.35)
                    .stroke(Theme.electricSky.opacity(0.55 - Double(i) * 0.12), lineWidth: 2.5)
                    .frame(width: 200 + CGFloat(i) * 40, height: 200 + CGFloat(i) * 40)
                    .rotationEffect(.degrees(Double(i) * 40 - 20))
                    .offset(x: 140, y: 40 + CGFloat(i) * 10)
            }

            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .trim(from: 0.55, to: 0.82)
                    .stroke(Theme.electricViolet.opacity(0.45), lineWidth: 2)
                    .frame(width: 160 + CGFloat(i) * 35, height: 160 + CGFloat(i) * 35)
                    .rotationEffect(.degrees(180 + Double(i) * 35))
                    .offset(x: -150, y: 200)
            }
        }
    }
#endif

#if EHIDDEN_FLAVOR
    private static var eHiddenGoldLayers: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 40, style: .continuous)
                .stroke(Theme.electricViolet.opacity(0.55), lineWidth: 2.5)
                .background(
                    RoundedRectangle(cornerRadius: 40, style: .continuous)
                        .fill(Theme.royal.opacity(0.35))
                )
                .frame(width: 120, height: 320)
                .offset(x: 95, y: -180)
                .rotationEffect(.degrees(-6))

            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Theme.neonMagenta.opacity(0.40), lineWidth: 2)
                .frame(width: 280, height: 64)
                .offset(x: -80, y: 60)

            Circle()
                .fill(Theme.electricViolet.opacity(0.22))
                .frame(width: 200, height: 200)
                .blur(radius: 8)
                .offset(x: -120, y: 240)
        }
    }
#endif

}
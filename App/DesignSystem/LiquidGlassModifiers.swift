import SwiftUI

/// Applies native iOS 26 Liquid Glass when available and accessibility permits,
/// falling back cleanly to system Material with a subtle hairline stroke on iOS 18.
public struct WeShirtGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    public init(shape: S, interactive: Bool = false) {
        self.shape = shape
        self.interactive = interactive
    }

    public func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(WeShirtTheme.cardBackground(for: colorScheme), in: shape)
                .overlay(shape.strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1.0))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                if interactive {
                    content.glassEffect(.regular.interactive(), in: shape)
                } else {
                    content.glassEffect(.regular, in: shape)
                }
            } else {
                fallbackMaterialSurface(content)
            }
            #else
            fallbackMaterialSurface(content)
            #endif
        }
    }

    @ViewBuilder
    private func fallbackMaterialSurface(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75))
    }
}

/// Groups sibling Liquid Glass surfaces on iOS 26+ while remaining a transparent
/// pass-through container on iOS 18 or when Reduce Transparency is enabled.
public struct WeShirtGlassContainer<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *), !reduceTransparency {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

public struct WeShirtMotionAwareAnimationModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

public extension View {
    func weShirtGlassSurface<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(WeShirtGlassSurfaceModifier(shape: shape, interactive: interactive))
    }

    func weShirtGlassCapsule(interactive: Bool = false) -> some View {
        modifier(WeShirtGlassSurfaceModifier(shape: Capsule(), interactive: interactive))
    }

    func weShirtGlassRoundedCard(cornerRadius: CGFloat = 18, interactive: Bool = false) -> some View {
        modifier(WeShirtGlassSurfaceModifier(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), interactive: interactive))
    }

    func weShirtMotionAnimation<V: Equatable>(_ animation: Animation = .easeInOut(duration: 0.22), value: V) -> some View {
        modifier(WeShirtMotionAwareAnimationModifier(animation: animation, value: value))
    }
}

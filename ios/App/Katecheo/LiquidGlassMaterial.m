#import "LiquidGlassMaterial.h"

@implementation KCGlassMaterial

+ (BOOL)sdkHasLiquidGlass {
#if defined(__IPHONE_26_0)
    if (@available(iOS 26.0, *)) {
        return YES;
    }
#endif
    return NO;
}

+ (UIVisualEffect *)effectWithInteractive:(BOOL)interactive {
#if defined(__IPHONE_26_0)
    if (@available(iOS 26.0, *)) {
        UIGlassEffect *glass = nil;
        SEL effectSelector = NSSelectorFromString(@"effectWithStyle:");
        if ([[UIGlassEffect class] respondsToSelector:effectSelector]) {
            glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        } else {
            glass = [UIGlassEffect new];
        }
        glass.interactive = interactive;
        return glass;
    }
#endif
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
}

+ (void)prepareWebScrollView:(UIScrollView *)scrollView {
#if defined(__IPHONE_26_0)
    if (@available(iOS 26.0, *)) {
        scrollView.topEdgeEffect.hidden = YES;
        scrollView.bottomEdgeEffect.hidden = YES;
        scrollView.leftEdgeEffect.hidden = YES;
        scrollView.rightEdgeEffect.hidden = YES;
    }
#else
    (void)scrollView;
#endif
}

+ (void)applyFabStyleToButton:(UIButton *)button {
    UIImageSymbolConfiguration *icon = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold];
    UIImage *plus = [UIImage systemImageNamed:@"plus" withConfiguration:icon];
    UIButtonConfiguration *configuration = nil;
#if defined(__IPHONE_26_0)
    if (@available(iOS 26.0, *)) {
        // Prominent glass uses the window tint; glyphs come from the glass system
        // (do not force white / solid brown fills).
        configuration = [UIButtonConfiguration prominentGlassButtonConfiguration];
    }
#endif
    if (configuration == nil) {
        configuration = [UIButtonConfiguration borderedProminentButtonConfiguration];
        configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    }
    configuration.image = plus;
    configuration.contentInsets = NSDirectionalEdgeInsetsZero;
    button.configuration = configuration;
}

+ (void)applyCircularChromeStyleToButton:(UIButton *)button
                                   image:(UIImage *)image
                                    tint:(UIColor *)tint {
    UIButtonConfiguration *configuration = nil;
#if defined(__IPHONE_26_0)
    if (@available(iOS 26.0, *)) {
        // Same glass family as the system circular back chevron.
        configuration = [UIButtonConfiguration glassButtonConfiguration];
    }
#endif
    if (configuration == nil) {
        configuration = [UIButtonConfiguration grayButtonConfiguration];
        configuration.baseBackgroundColor = [UIColor secondarySystemFillColor];
        configuration.background.strokeColor = [[UIColor separatorColor] colorWithAlphaComponent:0.55];
        configuration.background.strokeWidth = 1.0 / UIScreen.mainScreen.scale;
    }
    configuration.image = image;
#if defined(__IPHONE_26_0)
    if (@available(iOS 26.0, *)) {
        // Glass supplies glyph color — ignore forced brand/white tints.
        (void)tint;
    } else {
        configuration.baseForegroundColor = tint;
    }
#else
    configuration.baseForegroundColor = tint;
#endif
    configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(8, 8, 8, 8);
    button.configuration = configuration;
}

@end
